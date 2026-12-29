import SwiftUI
import UniformTypeIdentifiers
import YTMAudio
import YTMCore

/// Built from what the phone holds, so it opens offline, signed in or out
struct YourFilesScreen: View {
    @Environment(AppModel.self) private var app
    @State private var picking = false
    @State private var pickingFolder = false
    @State private var editing = false
    @State private var confirming = false

    /// Each pick's files are all searched for at once
    private static let maxFiles = 100
    private static let flac = UTType(filenameExtension: "flac") ?? .audio
    private static let lrc = UTType(filenameExtension: "lrc") ?? .plainText

    private func picked(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls) where !urls.isEmpty:
            app.openingFiles?.cancel()
            app.openingFiles = Task { [app] in await Self.open(urls, in: app) }
        case .success: break
        case .failure(let error): app.showToast("\(sentence(for: error))")
        }
    }

    var body: some View {
        let files = app.player.files
        let page = files.page
        Group {
            if let page {
                LocalSortedPage(page: page, route: .yourFiles, usesDefaultLabel: false)
            } else {
                PageStatus(phase: .empty("Add MP3, FLAC or M4A files from the Files app, and each plays in place of its song wherever it comes up."), tint: Theme.routeTint(.yourFiles))
                    .navigationTitle("Your files")
            }
        }
        .toolbar {
            if let opening = app.openingFiles {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 8) {
                        Spinner(size: 20)
                        Button("Cancel") {
                            opening.cancel()
                            app.openingFiles = nil
                        }
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Add files") { picking = true }
                    Button("Add folder") { pickingFolder = true }
                    if page != nil {
                        Button("Edit files") { editing = true }
                        Button("Remove all files", role: .destructive) { confirming = true }
                    }
                } label: {
                    Image(icon: .add)
                }
                .accessibilityLabel("Add files")
            }
        }
        .confirmationDialog("Remove all files?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Remove all files", role: .destructive) { files.removeAll() }
        } message: {
            Text("Their songs stream again. The files stay in the Files app.")
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [Self.flac, .mpeg4Audio, .mp3, Self.lrc], allowsMultipleSelection: true) { result in
            picked(result)
        }
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
            picked(result.map { [$0] })
        }
        .sheet(isPresented: $editing) { YourFileEditSheet() }
    }

    /// Given the model, as it may outlast the screen
    private static func open(_ urls: [URL], in app: AppModel) async {
        // A folder brings every song under it, up to the limit in Settings; loose files keep the old cap
        let limit = urls.contains(where: Self.isFolder) ? app.settings.value.folderImportLimit : maxFiles
        let (access, read, dropped) = await Self.read(urls, limit: limit)
        if dropped > 0 { app.showToast("Only the first \(limit) files are added at once") }
        // Never over a sheet opened meanwhile, as Now Playing
        for await open in Observations({ app.sheet != nil }) where !open { break }
        // By Cancel or a new pick
        guard !Task.isCancelled else { return }
        app.openingFiles = nil
        guard !read.isEmpty else { return }
        let files = app.player.files
        let songs = read.map { url, tags, fetched, lrc in
            PickedSong(url: url, tags: tags, fetched: fetched, held: tags.map { files.holds(bytes: $0.bytes, seconds: $0.seconds) } ?? false, lrc: lrc)
        }
        app.sheet = .addFiles(PickedFiles(songs: songs, access: access))
    }

    nonisolated private static func isFolder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    /// Folders open up recursively under their own security scope, which the access keeps held until the
    /// copies are made. A `.lrc` beside a song, same name, rides along as its lyrics.
    @concurrent
    private static func read(_ urls: [URL], limit: Int) async -> (FileAccess, [(URL, FileTags?, fetched: Bool, lrc: String?)], dropped: Int) {
        let access = FileAccess(urls)
        var songs: [URL] = []
        var lyrics: [String: URL] = [:]
        for url in urls {
            if isFolder(url) {
                let walker = FileManager.default.enumerator(
                    at: url, includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                )
                while let found = walker?.nextObject() as? URL {
                    switch found.pathExtension.lowercased() {
                    case "mp3", "flac", "m4a": songs.append(found)
                    case "lrc": lyrics[Self.lyricsKey(found)] = found
                    default: break
                    }
                }
            } else if url.pathExtension.lowercased() == "lrc" {
                lyrics[Self.lyricsKey(url)] = url
            } else {
                songs.append(url)
            }
        }
        songs.sort { $0.path < $1.path }
        let dropped = max(0, songs.count - limit)
        let picked = Array(songs.prefix(limit))
        let lyricsByKey = lyrics
        let read = await FileAccess.read(picked) { url, current, fetched in
            let lrc = lyricsByKey[Self.lyricsKey(url)].flatMap { Self.lyricsText(at: $0) }
            return (url, fetched ? try? FileTags(reading: current) : nil, fetched, lrc)
        }
        return (access, read, dropped)
    }

    nonisolated private static func lyricsKey(_ url: URL) -> String {
        url.deletingPathExtension().path.lowercased()
    }

    nonisolated private static func lyricsText(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 1_000_000) else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .shiftJIS)
    }
}

/// Picked files' security scopes, let go once nothing holds them, the sheet, its copying or an upload
nonisolated final class FileAccess: Sendable {
    private let urls: [URL]

    init(_ urls: [URL]) {
        self.urls = urls.filter { $0.startAccessingSecurityScopedResource() }
    }

    deinit {
        for url in urls { url.stopAccessingSecurityScopedResource() }
    }

    /// One coordinated read, so files not yet on the phone download together, a cancel giving none at once even before it starts
    @concurrent
    static func read<Read: Sendable>(
        _ urls: [URL], _ read: @escaping @Sendable (_ picked: URL, _ current: URL, _ fetched: Bool) -> Read
    ) async -> [Read] {
        // Safe as only cancel crosses threads, which is thread safe
        nonisolated(unsafe) let coordinator = NSFileCoordinator()
        let intents = urls.map { NSFileAccessIntent.readingIntent(with: $0) }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                coordinator.coordinate(with: intents, queue: OperationQueue()) { error in
                    let cancelled = (error as? CocoaError)?.code == .userCancelled
                    done.resume(returning: cancelled ? [] : zip(urls, intents).map { read($0, $1.url, isFetched($1.url, failed: error != nil)) })
                }
            }
        } onCancel: {
            coordinator.cancel()
        }
    }

    /// After a failure, one still not downloaded goes unread
    private static func isFetched(_ url: URL, failed: Bool) -> Bool {
        !failed || (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus != .notDownloaded
    }
}

/// Hashed by `id` alone, so its files never are
nonisolated struct PickedFiles: Hashable {
    let id = UUID()
    let songs: [PickedSong]
    let access: FileAccess

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

nonisolated struct PickedSong {
    let url: URL
    /// Nil for a file the engine won't play
    let tags: FileTags?
    /// False for one in iCloud that couldn't be downloaded
    let fetched: Bool
    /// As its tags or name have it
    let track: Track
    /// Nil for one not searched
    let row: ImportRow?
    /// The same file added before
    let held: Bool
    /// A `.lrc` picked beside it, same name
    let lrc: String?

    init(url: URL, tags: FileTags?, fetched: Bool, held: Bool, lrc: String? = nil) {
        self.lrc = lrc
        let (title, artist) = tags.map { (title: $0.title, artist: $0.artist) } ?? FileTags.named(url.deletingPathExtension().lastPathComponent)
        self.url = url
        self.tags = tags
        self.fetched = fetched
        self.held = held
        track = Track(
            id: "", title: title, artists: artist.map { [ArtistRef(id: nil, name: $0)] } ?? [],
            duration: tags?.seconds.flatMap { Int(exactly: $0.rounded()) }
        )
        row = if !held, let tags, let artist, let seconds = tags.seconds {
            ImportRow.file(title: title, artist: artist, album: tags.album ?? "", duration: seconds)
        } else {
            nil
        }
    }
}
