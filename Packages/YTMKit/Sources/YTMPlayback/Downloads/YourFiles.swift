import CoreAudioTypes
import Foundation
import Observation
import YTMAudio
import YTMCore

/// A file picked in the Files app, its tags read, and the song the user confirmed it matched
public struct PickedAudio: Sendable {
    public let url: URL
    public let tags: FileTags
    public let song: Track
    /// A `.lrc` picked beside the file, same name, kept as its lyrics
    public let lrc: String?

    public init(url: URL, tags: FileTags, song: Track, lrc: String? = nil) {
        self.url = url
        self.tags = tags
        self.song = song
        self.lrc = lrc
    }
}

/// One of the user's files as the edit screen shows it, its own title and jacket over the song's
public struct YourFileEntry: Sendable, Identifiable {
    public let id: String
    public let track: Track
    public let hasLyrics: Bool
}

/// What a backup carries of a file: its song and the user's own title, jacket and lyrics, never the
/// audio itself, which stays in the Files app and is picked again on the other phone.
public struct FileBackupEntry: Codable, Sendable {
    public var id: String
    public var track: Track
    public var customTitle: String?
    public var customArtist: String?
    public var lrc: String?
    public var artworkData: Data?
}

/// One of the user's files, saved in `files.json`
struct YourFile: Codable, Sendable {
    var track: Track
    var bytes: Int64
    var seconds: Double
    /// In YouTube's sense, nil plays as it is
    var loudness: Double?
    var added: Date
    /// Nil from versions that took FLAC alone
    var codec: AudioCodec?
    /// The user's own title and artist over the song's, nil keeps the song's
    var customTitle: String?
    var customArtist: String?
    /// The user's own jacket, a file name under Artwork beside the audio copies
    var artwork: String?
    /// A `.lrc` file's words, timed as written
    var lrc: String?
}

/// The user's own FLAC, ALAC, AAC and MP3 files, each playing in place of its song's stream wherever the song comes up, per phone
/// whoever signs in, and saved at once as changes are rare
@MainActor @Observable public final class YourFiles {
    /// By video ID
    @ObservationIgnored private var filesStorage: [String: YourFile] = [:]
    /// Failed to play this session, so their songs play as if without them
    @ObservationIgnored private var failingStorage: Set<String> = []
    @ObservationIgnored private let fileSlots = StripedObservation()
    var files: [String: YourFile] {
        get { filesStorage }
        set {
            // Only set by the first read, with none held before it
            filesStorage = newValue
            revision += 1
            fileSlots.notify(newValue.keys)
        }
    }
    /// Read by the page even when it is kept, so its views see each change
    private var revision = 0
    @ObservationIgnored private var builtPage: (revision: Int, page: Page?)?
    @ObservationIgnored private let loader = LockedFileLoader()
    /// False until the list is read, so a save never writes over it
    var loaded: Bool { loader.loaded }
    /// Read with no entry lost nor a copy set aside, so what the list doesn't name may be swept
    @ObservationIgnored private(set) var whole = false
    /// Songs whose artwork is still to keep, once songs may download
    @ObservationIgnored var artworkDue: Set<String> = []
    /// Files already checked for embedded art so offline returns skip re-parsing tags
    @ObservationIgnored var embeddedChecked: Set<String> = []
    /// Songs whose new copies are under way, once per add as adds may overlap, which a removal meanwhile leaves
    @ObservationIgnored private var copying: [String] = []
    /// Chained, and waited on by each copy, so none deletes a newer one
    @ObservationIgnored private var removing: Task<Void, Never>?

    @ObservationIgnored private let music: any MusicService
    @ObservationIgnored private let store: FileStore
    @ObservationIgnored private let audio: AudioDownloader
    @ObservationIgnored private let toasts: AsyncStream<String>.Continuation
    /// Counts a file's song as had, and fetches it again once the file goes or fails
    @ObservationIgnored private weak var downloads: Downloads?

    private static let loudnessAtOnce = 3

    init(music: any MusicService, store: FileStore, toasts: AsyncStream<String>.Continuation, downloads: Downloads) {
        self.music = music
        self.store = store
        self.toasts = toasts
        self.downloads = downloads
        // Never downloads, only names, copies and sweeps the files
        audio = AudioDownloader(directory: store.files.appending(path: "Audio", directoryHint: .isDirectory)) { _ in }
    }

    /// Plays from its file, not one failing this session
    public func holds(_ videoId: String) -> Bool {
        fileSlots.observe(videoId)
        return filesStorage[videoId] != nil && !failingStorage.contains(videoId)
    }

    /// Failing or not, so it can be removed
    public func has(_ videoId: String) -> Bool {
        fileSlots.observe(videoId)
        return filesStorage[videoId] != nil
    }

    /// The same file added before, as far as its length tells, not one failing so it can be added again
    public func holds(bytes: Int64, seconds: Double?) -> Bool {
        filesStorage.contains { !failingStorage.contains($0.key) && $0.value.bytes == bytes && $0.value.seconds == seconds }
    }

    /// Newest first, nil without any, kept until the list changes as it sorts every song
    public var page: Page? {
        if let builtPage, builtPage.revision == revision { return builtPage.page }
        let page = buildPage()
        builtPage = (revision, page)
        return page
    }

    private func buildPage() -> Page? {
        guard !files.isEmpty else { return nil }
        let songs = files.values.sorted { $0.added > $1.added }.map { displayTrack($0) }
        let bytes = files.values.reduce(Int64(0)) { $0 + $1.bytes }
        let meta = "\(Formatting.songs(songs.count)) • \(Formatting.fileSize(bytes))"
        let section = TrackSection(title: String(localized: "Songs"), tracks: songs, mode: .section)
        return Page(header: PageHeader(title: String(localized: "Your files"), meta: meta), sections: [.tracks(section)])
    }

    /// One file at a time, a second for a song replacing the first only once copied whole, each saved as it lands
    public func add(_ picked: [PickedAudio]) async {
        await load()
        guard loaded else {
            toasts.yield(String(localized: "Couldn't add files. Try again."))
            return
        }
        if !picked.isEmpty { store.files.keepOutOfBackups() }
        var added: [String] = []
        var unknown: [String] = []
        var full = false
        for file in picked {
            guard let seconds = file.tags.seconds else { continue }
            let id = file.song.id
            copying.append(id)
            defer { if let at = copying.firstIndex(of: id) { copying.remove(at: at) } }
            await removing?.value
            do {
                try await audio.keep(file.url, as: id)
            } catch .storage {
                toasts.yield(String(localized: "There's no room to add more files. Free some space and try again."))
                full = true
                break
            } catch {
                continue
            }
            let loudness = file.tags.gain.map(Self.loudness(replayGain:))
            let codec: AudioCodec = switch file.tags.format {
            case kAudioFormatFLAC: .flac
            case kAudioFormatAppleLossless: .alac
            case kAudioFormatMPEGLayer3: .mp3
            default: .aac
            }
            let previous = filesStorage[id]
            let pending = Self.pendingEdits()[id]
            filesStorage[id] = YourFile(
                track: file.song.unrated, bytes: file.tags.bytes, seconds: seconds, loudness: loudness, added: .now, codec: codec,
                customTitle: previous?.customTitle ?? pending?.customTitle,
                customArtist: previous?.customArtist ?? pending?.customArtist,
                artwork: previous?.artwork,
                lrc: file.lrc ?? previous?.lrc ?? pending?.lrc
            )
            if let pending, previous?.artwork == nil, let data = pending.artworkData {
                writeArtwork(data, for: id)
            }
            if pending != nil { Self.dropPendingEdit(id) }
            failingStorage.remove(id)
            revision += 1
            fileSlots.notify(id)
            embeddedChecked.remove(id)
            if loudness == nil { unknown.append(id) }
            added.append(id)
            changed()
        }
        // Else the count would replace why the rest weren't added
        if !full {
            let count = added.count
            toasts.yield(count == picked.count ? String(localized: "Added \(count) songs") : String(localized: "Added \(count) of \(picked.count) songs"))
        }
        await fillLoudness(of: unknown)
        artworkDue.formUnion(added)
        // Not waited on, so the picked files' access ends with the copies
        Task { await keepArtwork() }
    }

    public func remove(_ videoId: String) {
        guard filesStorage[videoId] != nil else { return }
        drop([videoId])
    }

    public func removeAll() {
        // Never a list that won't read written over with nothing
        guard !filesStorage.isEmpty else { return }
        drop(Array(filesStorage.keys))
    }

    private func drop(_ ids: [String]) {
        for id in ids { filesStorage[id] = nil }
        failingStorage.subtract(ids)
        revision += 1
        fileSlots.notify(ids)
        artworkDue.subtract(ids)
        embeddedChecked.subtract(ids)
        changed()
        downloads?.letGo(ids)
        removeCopies(ids)
    }

    /// A copy under way replaces its song's old one, left a stray till the next sweep should the copy fail
    private func removeCopies(_ ids: [String]) {
        let ids = ids.filter { !copying.contains($0) }
        guard !ids.isEmpty else { return }
        removing = Task { [audio, removing] in
            await removing?.value
            await audio.remove(ids)
        }
    }

    /// Keeps embedded file artwork locally first at zero wire cost, falling back to YouTube only when missing and allowed
    func keepArtwork() async {
        guard !artworkDue.isEmpty else { return }
        let canFetch = downloads?.canDownload == true
        // Offline or cellular, skip files already known to have no embedded artwork
        let due = canFetch ? Array(artworkDue) : artworkDue.filter { !embeddedChecked.contains($0) }
        guard !due.isEmpty else { return }
        let checked = embeddedChecked
        let songs = due.compactMap { id in
            files[id]?.track.thumbnail.map { (id: id, art: $0, file: audio.file(for: id), checkEmbedded: !checked.contains(id)) }
        }
        artworkDue.subtract(due)
        let result = await Self.keepArtwork(songs, in: store.downloads, fetching: canFetch)
        if !result.checked.isEmpty {
            embeddedChecked.formUnion(result.checked.filter { files[$0] != nil })
        }
        if !result.remaining.isEmpty {
            artworkDue.formUnion(result.remaining.filter { files[$0] != nil })
        }
    }

    @concurrent
    private static func keepArtwork(
        _ songs: [(id: String, art: String, file: URL, checkEmbedded: Bool)], in downloads: URL, fetching: Bool
    ) async -> (remaining: [String], checked: [String]) {
        var remaining: [String] = []
        var checked: [String] = []
        for song in songs {
            if ImagePipeline.shared.hasKept(song.art, in: downloads) { continue }
            if song.checkEmbedded {
                checked.append(song.id)
                if let picture = FileTags.picture(reading: song.file),
                   ImagePipeline.shared.keepEmbedded(picture, for: song.art, in: downloads) != nil {
                    continue
                }
            }
            if fetching {
                await ImagePipeline.shared.keep(song.art, in: downloads)
            } else {
                remaining.append(song.id)
            }
        }
        return (remaining, checked)
    }

    /// The lyrics tagged in the file, read off the main actor
    @concurrent
    static func lyrics(in file: URL) async -> Lyrics? {
        Lyrics(embedded: FileTags.lyrics(reading: file))
    }

    /// A `.lrc` the user attached wins over the file's own tags, as they picked it for this song
    func lyrics(for videoId: String, in file: URL) async -> Lyrics? {
        if let lrc = filesStorage[videoId]?.lrc, let lyrics = Lyrics(embedded: [lrc]) {
            return lyrics
        }
        return await Self.lyrics(in: file)
    }

    // MARK: - The user's own title, jacket and lyrics

    /// Newest first, as the page lists them
    public var entries: [YourFileEntry] {
        _ = revision
        return filesStorage.sorted { $0.value.added > $1.value.added }.map { id, file in
            YourFileEntry(id: id, track: displayTrack(file), hasLyrics: file.lrc != nil)
        }
    }

    private func displayTrack(_ file: YourFile) -> Track {
        var track = file.track
        if let customTitle = file.customTitle, !customTitle.isEmpty { track.title = customTitle }
        if let customArtist = file.customArtist, !customArtist.isEmpty {
            track.artists = [ArtistRef(id: track.artists.first?.id, name: customArtist)]
        }
        if let artwork = file.artwork {
            track.thumbnail = artworkURL(artwork).absoluteString
        }
        return track
    }

    private func artworkURL(_ name: String) -> URL {
        store.files.appending(path: "Artwork", directoryHint: .isDirectory).appending(path: name, directoryHint: .notDirectory)
    }

    public func update(_ videoId: String, title: String?, artist: String?) {
        guard var file = filesStorage[videoId] else { return }
        file.customTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        file.customArtist = artist?.trimmingCharacters(in: .whitespacesAndNewlines)
        if file.customTitle?.isEmpty == true { file.customTitle = nil }
        if file.customArtist?.isEmpty == true { file.customArtist = nil }
        filesStorage[videoId] = file
        revision += 1
        fileSlots.notify(videoId)
        changed()
    }

    /// Nil takes the user's jacket off, the song's own showing again
    public func setArtwork(_ videoId: String, data: Data?) {
        guard filesStorage[videoId] != nil else { return }
        if let data {
            writeArtwork(data, for: videoId)
        } else if var file = filesStorage[videoId] {
            if let old = file.artwork { try? FileManager.default.removeItem(at: artworkURL(old)) }
            file.artwork = nil
            filesStorage[videoId] = file
            revision += 1
            fileSlots.notify(videoId)
            changed()
        }
    }

    private func writeArtwork(_ data: Data, for videoId: String) {
        guard var file = filesStorage[videoId] else { return }
        let name = "\(videoId)-\(Int(Date.now.timeIntervalSince1970)).jpg"
        let url = artworkURL(name)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            toasts.yield(String(localized: "Couldn't save the artwork."))
            return
        }
        if let old = file.artwork, old != name { try? FileManager.default.removeItem(at: artworkURL(old)) }
        file.artwork = name
        filesStorage[videoId] = file
        revision += 1
        fileSlots.notify(videoId)
        changed()
    }

    public func lyricsText(_ videoId: String) -> String? {
        filesStorage[videoId]?.lrc
    }

    public func setLyrics(_ videoId: String, text: String?) {
        guard var file = filesStorage[videoId] else { return }
        file.lrc = text
        filesStorage[videoId] = file
        revision += 1
        fileSlots.notify(videoId)
        changed()
    }

    // MARK: - Backup

    /// Every file's song and edits, the audio itself left out
    public func backupEntries() -> [FileBackupEntry] {
        filesStorage.map { id, file in
            FileBackupEntry(
                id: id, track: file.track, customTitle: file.customTitle, customArtist: file.customArtist,
                lrc: file.lrc,
                artworkData: file.artwork.flatMap { try? Data(contentsOf: artworkURL($0)) }
            )
        }
    }

    /// Edits land on files this phone has; the rest wait as pending and land when their file is picked
    /// again, so restoring before re-adding the audio loses nothing.
    public func restoreBackup(_ entries: [FileBackupEntry]) {
        var pending = Self.pendingEdits()
        for entry in entries {
            if var file = filesStorage[entry.id] {
                file.customTitle = entry.customTitle
                file.customArtist = entry.customArtist
                file.lrc = entry.lrc
                filesStorage[entry.id] = file
                if let data = entry.artworkData { writeArtwork(data, for: entry.id) }
            } else {
                pending[entry.id] = entry
            }
        }
        Self.savePendingEdits(pending)
        revision += 1
        changed()
    }

    private static let pendingKey = "hibikiPendingFileEdits"

    private static func pendingEdits() -> [String: FileBackupEntry] {
        guard let data = UserDefaults.standard.data(forKey: pendingKey) else { return [:] }
        return (try? JSONDecoder().decode([String: FileBackupEntry].self, from: data)) ?? [:]
    }

    private static func savePendingEdits(_ pending: [String: FileBackupEntry]) {
        if pending.isEmpty {
            UserDefaults.standard.removeObject(forKey: pendingKey)
        } else if let data = try? JSONEncoder().encode(pending) {
            UserDefaults.standard.set(data, forKey: pendingKey)
        }
    }

    private static func dropPendingEdit(_ videoId: String) {
        var pending = pendingEdits()
        pending[videoId] = nil
        savePendingEdits(pending)
    }

    /// YouTube's for the songs, kept only for files still without any
    private func fillLoudness(of ids: [String]) async {
        guard !ids.isEmpty, downloads?.online != false else { return }
        var filled = false
        for (id, loudness) in await Self.loudness(of: ids, music: music) {
            guard var file = filesStorage[id], file.loudness == nil else { continue }
            file.loudness = loudness
            filesStorage[id] = file
            filled = true
        }
        // After an add, whose own save this may overtake
        if filled { store.save(filesStorage, to: .files, droppingSetAside: !whole) }
    }

    /// A few at a time, fetching only loudness metadata without stream format lists
    @concurrent
    private static func loudness(of ids: [String], music: any MusicService) async -> [String: Double] {
        var found: [String: Double] = [:]
        await ids.concurrently(loudnessAtOnce) { id in
            // Shortcut, no loudness plays as it is, measure the file if users find theirs too loud
            (id: id, loudness: try? await music.loudness(videoId: id))
        } take: { answer in
            found[answer.id] = answer.loudness
            return true
        }
        return found
    }

    /// How far over YouTube's reference the file is, ReplayGain's sitting 4 dB under it
    nonisolated static func loudness(replayGain gain: Double) -> Double {
        -(gain + 4)
    }

    /// The user's own change, which alone lets the next launch sweep
    private func changed() {
        store.save(filesStorage, to: .files, droppingSetAside: !whole)
        downloads?.filesChanged()
    }

    /// Its file, itag 0 so its key is no download's
    func stream(for videoId: String) -> ResolvedStream? {
        guard !failingStorage.contains(videoId), let file = filesStorage[videoId] else { return nil }
        return ResolvedStream(
            url: audio.file(for: videoId), headers: [:], itag: 0, codec: file.codec ?? .flac, contentLength: file.bytes,
            bitrate: Int(Double(file.bytes) * 8 / max(file.seconds, 1)), duration: file.seconds, loudnessDb: file.loudness
        )
    }

    func holds(_ url: URL) -> Bool {
        audio.holds(url)
    }

    /// True when the song's file was playing, so the song plays on without it
    func failed(_ videoId: String, at url: URL) -> Bool {
        guard stream(for: videoId)?.url == url else { return false }
        failingStorage.insert(videoId)
        fileSlots.notify(videoId)
        downloads?.filesChanged()
        return true
    }

    /// Before the player restores its song, which may be one of these, and as the app comes back should the list have
    /// been locked
    public func load() async {
        let (store, audio) = (store, audio)
        await loader.load {
            await Self.read(store, audio)
        } apply: { [weak self] read in
            guard let self else { return }
            whole = read.whole
            files = read.files
            // Files added before their artwork was kept, or while it couldn't be fetched, checked once a launch
            artworkDue = Set(read.files.keys)
            downloads?.filesChanged()
        }
    }

    /// Nil while locked, a list that won't read whole left as it is, as a newer version may have written it
    @concurrent
    private static func read(_ store: FileStore, _ audio: AudioDownloader) async -> (files: [String: YourFile], whole: Bool)? {
        guard let status = store.readStatus([String: Readable<YourFile>].self, from: .files) else { return nil }
        if status.exists { store.files.keepOutOfBackups() }
        guard let saved = status.value else {
            // None yet is whole, unless an older build set one aside
            return ([:], !status.exists && !status.setAside)
        }
        let files = saved.compactMapValues(\.value)
        let whole = files.count == saved.count && !status.setAside
        if whole { await audio.removeAll(except: Set(files.keys)) }
        let names = audio.directory.fileNames()
        return (files.filter { names.contains($0.key) || audio.file(for: $0.key).exists }, whole)
    }
}

extension PlayerController {
    public var files: YourFiles { downloads.files }

    /// The user's file steps aside for a download or the stream, each still with its own retry
    func fileStepsAside() -> Bool {
        guard let id = queue.current?.id, let url = stream?.url, files.failed(id, at: url) else { return false }
        prefetcher.remove(id)
        say(String(localized: "Your file of “\(current?.title ?? "")” couldn't play"))
        restartCurrent()
        return true
    }
}

extension Downloads {
    /// What is worked out from the songs had is redone
    func filesChanged() {
        revision += 1
        nextWantedIndex = 0
        reconcile()
    }
}
