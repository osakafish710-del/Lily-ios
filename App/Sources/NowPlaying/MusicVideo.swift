import AVFoundation
import Network
import Observation
import SwiftUI
import YTMCore
import os

/// Hibiki's music video: the song keeps playing through the usual engine and a muted `AVPlayer` shows the video's
/// picture in step with it, so quality, EQ and gapless are untouched. One shared controller, as the button, the
/// artwork page, the landscape backdrop and study mode all drive the same player, and only one of those layers is
/// ever on screen at once.
@MainActor @Observable
final class MusicVideoController {
    static let shared = MusicVideoController()

    enum Phase: Equatable {
        case idle, loading, ready, failed
    }

    /// The mode itself, kept across songs while `musicVideoKeepsOn` allows and across leaving Now Playing.
    private(set) var isOn = false
    private(set) var phase = Phase.idle
    /// The song the picture belongs to, so a late answer for the last song never shows over this one.
    private(set) var trackId: String?
    private(set) var aspectRatio = 16.0 / 9.0
    /// The picture is behind the song for want of network, shown as a spinner over it.
    private(set) var buffering = false

    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var prefetchTask: Task<Void, Never>?
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var lastSeekCount = 0
    /// The song whose picture already failed once and was resolved afresh, so a second failure ends the mode.
    @ObservationIgnored private var retriedTrackId: String?
    /// Song ID to music video ID, kept between launches; a song with none is remembered for the session alone,
    /// as search may yet find one another day.
    @ObservationIgnored private var videoIds: [String: String] = MusicVideoController.keptVideoIds()
    @ObservationIgnored private var noVideo: Set<String> = []
    /// Resolved pictures by song, held briefly as googlevideo URLs expire.
    @ObservationIgnored private var streams: [String: (video: ResolvedVideo, at: Date, maxHeight: Int)] = [:]

    private static let keptKey = "musicVideoIds"
    private static let streamKeptFor: TimeInterval = 2 * 60 * 60
    private static let log = Logger(subsystem: "Lily", category: "MusicVideo")

    private init() {
        // Silent and the song's alone, as the moving artwork is; the screen stays on while a video plays.
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.automaticallyWaitsToMinimizeStalling = false
    }

    /// Whether the picture is ready to stand in for this song's artwork.
    func showsVideo(for track: Track) -> Bool {
        isOn && phase == .ready && trackId == track.id
    }

    func attach(_ app: AppModel) {
        self.app = app
    }

    func toggle(track: Track, app: AppModel) {
        attach(app)
        if isOn {
            turnOff()
        } else {
            isOn = true
            retriedTrackId = nil
            load(track, explicit: true)
        }
    }

    func turnOff() {
        isOn = false
        generation += 1
        loadTask?.cancel()
        syncTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        phase = .idle
        trackId = nil
        buffering = false
    }

    /// A new song while Now Playing is up: the video follows it, the mode ends, or the picture is resolved ahead
    /// of the button, as the settings say.
    func trackChanged(to track: Track?, app: AppModel) {
        attach(app)
        guard let track else {
            if isOn { turnOff() }
            return
        }
        if track.id == trackId, phase == .loading || phase == .ready { return }
        if isOn {
            if app.settings.value.musicVideoKeepsOn {
                load(track, explicit: false)
            } else {
                turnOff()
                prefetch(track, app: app)
            }
        } else {
            prefetch(track, app: app)
        }
    }

    /// Now Playing left the screen or the app went behind: the picture rests, the mode stays for the return.
    func suspend() {
        syncTask?.cancel()
        player.pause()
    }

    func resume(app: AppModel) {
        attach(app)
        guard isOn, let track = app.player.current else { return }
        if phase == .ready, trackId == track.id {
            startSync()
        } else if phase != .loading {
            load(track, explicit: false)
        }
    }

    // MARK: - Resolving

    private func load(_ track: Track, explicit: Bool) {
        generation += 1
        let generation = generation
        trackId = track.id
        phase = .loading
        buffering = false
        syncTask?.cancel()
        player.pause()
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            await self?.resolve(track, explicit: explicit, generation: generation)
        }
    }

    private func resolve(_ track: Track, explicit: Bool, generation: Int) async {
        guard let app else { return }
        do {
            guard let videoId = try await videoId(for: track, app: app) else {
                fail(explicit: explicit, message: "Couldn't find a music video for this song.", generation: generation)
                return
            }
            let video = try await stream(videoId: videoId, trackId: track.id, app: app)
            guard generation == self.generation, isOn, trackId == track.id else { return }
            start(video)
        } catch is CancellationError {
            return
        } catch {
            Self.log.warning("Music video for \(track.id, privacy: .private) failed: \(String(describing: type(of: error)), privacy: .public)")
            fail(explicit: explicit, message: "Couldn't load the music video.", generation: generation)
        }
    }

    /// A pressed button always hears why nothing showed and the mode ends; a song change under a kept-on mode
    /// fails quietly, the artwork staying, and the next song tries again.
    private func fail(explicit: Bool, message: LocalizedStringResource, generation: Int) {
        guard generation == self.generation else { return }
        phase = .failed
        buffering = false
        syncTask?.cancel()
        player.pause()
        if explicit {
            app?.showToast(message)
            turnOff()
        }
    }

    private func videoId(for track: Track, app: AppModel) async throws -> String? {
        if track.isVideo { return track.id }
        if let kept = videoIds[track.id] { return kept }
        if noVideo.contains(track.id) { return nil }
        guard let found = try await app.api.musicVideoVersion(of: track) else {
            noVideo.insert(track.id)
            return nil
        }
        videoIds[track.id] = found.id
        if videoIds.count > 500 { videoIds = [track.id: found.id] }
        UserDefaults.standard.set(videoIds, forKey: Self.keptKey)
        return found.id
    }

    private static func keptVideoIds() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: keptKey) as? [String: String] ?? [:]
    }

    private func stream(videoId: String, trackId: String, app: AppModel) async throws -> ResolvedVideo {
        let network = await Self.network()
        // A pressed button asks on any network, at a lighter height on a metered one.
        let maxHeight = network.expensive ? 720 : 1080
        if let kept = streams[trackId], kept.maxHeight >= maxHeight,
           Date().timeIntervalSince(kept.at) < Self.streamKeptFor {
            return kept.video
        }
        let video = try await app.api.videoStream(videoId: videoId, maxHeight: maxHeight)
        streams[trackId] = (video, Date(), maxHeight)
        return video
    }

    /// Resolves the ID and the picture's URL ahead of the button, within the prefetch setting. Nothing plays and
    /// no picture data is fetched, only the two answers the button would otherwise wait on.
    private func prefetch(_ track: Track, app: AppModel) {
        let setting = app.settings.value.musicVideoPrefetch
        guard setting != .never, !track.isEpisode, track.id != trackId else { return }
        prefetchTask?.cancel()
        prefetchTask = Task { [weak self] in
            guard let self else { return }
            let network = await Self.network()
            guard network.satisfied, setting == .always || !network.expensive else { return }
            do {
                guard let videoId = try await videoId(for: track, app: app) else { return }
                _ = try await stream(videoId: videoId, trackId: track.id, app: app)
            } catch {
                Self.log.info("Music video prefetch for \(track.id, privacy: .private) failed quietly")
            }
        }
    }

    private static func network() async -> (satisfied: Bool, expensive: Bool) {
        await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            let once = MusicVideoOnce()
            monitor.pathUpdateHandler = { path in
                guard once.claim() else { return }
                monitor.cancel()
                continuation.resume(returning: (path.status == .satisfied, path.isExpensive))
            }
            monitor.start(queue: .global(qos: .utility))
        }
    }

    // MARK: - Playing in step

    private func start(_ video: ResolvedVideo) {
        aspectRatio = video.aspectRatio
        // The header option has no constant in the SDK; AVFoundation reads it by this name.
        let asset = AVURLAsset(url: video.url, options: ["AVURLAssetHTTPHeaderFieldsKey": video.headers])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 12
        player.replaceCurrentItem(with: item)
        phase = .ready
        lastSeekCount = app?.player.lastSeek.count ?? 0
        syncOnce(forceSeek: true)
        startSync()
    }

    private func startSync() {
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.syncOnce(forceSeek: false)
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    /// The song is the clock: drift past a blink, a seek, a speed change or a pause all pull the picture back.
    private func syncOnce(forceSeek: Bool) {
        guard isOn, phase == .ready, let app, let item = player.currentItem else { return }
        if item.status == .failed {
            Self.log.warning("Music video item failed with code \((item.error as NSError?)?.code ?? 0)")
            if let trackId { streams[trackId] = nil }
            // One fresh resolve before giving up, as a refused or expired URL is the usual cause.
            if let track = app.player.current, track.id == trackId, retriedTrackId != track.id {
                retriedTrackId = track.id
                load(track, explicit: true)
                return
            }
            fail(explicit: false, message: "Couldn't load the music video.", generation: generation)
            app.showToast("Couldn't load the music video.")
            turnOff()
            return
        }
        buffering = app.player.isPlaying && item.status == .readyToPlay && !item.isPlaybackLikelyToKeepUp
        let offset = Double(app.settings.value.musicVideoOffsetTenths) / 10
        let target = max(0, app.player.currentTime + offset)
        let length = item.duration.seconds
        // A video shorter than the song rests on its last frame rather than looping or ending the mode.
        if length.isFinite, length > 0, target >= length - 0.25 {
            if player.rate != 0 { player.pause() }
            return
        }
        let seeked = app.player.lastSeek.count != lastSeekCount
        lastSeekCount = app.player.lastSeek.count
        let drift = item.currentTime().seconds - target
        if forceSeek || seeked || abs(drift) > 0.4 {
            let tolerance = CMTime(seconds: 0.12, preferredTimescale: 600)
            item.seek(
                to: CMTime(seconds: target, preferredTimescale: 600),
                toleranceBefore: tolerance, toleranceAfter: tolerance
            ) { _ in }
        }
        if app.player.isPlaying {
            let rate = Float(app.player.playbackSpeed)
            if player.timeControlStatus == .paused || abs(player.rate - rate) > 0.01 {
                player.playImmediately(atRate: rate)
            }
        } else if player.rate != 0 {
            player.pause()
        }
    }
}

/// The MV button, on the player's row beside lyrics, in its More menu's place and in study mode.
struct MusicVideoButton: View {
    let track: Track
    var colour: Color?
    var size: CGFloat = 44
    var iconSize: CGFloat = 22

    @Environment(AppModel.self) private var app

    var body: some View {
        let video = MusicVideoController.shared
        IconButton(icon: .musicVideo, size: size, iconSize: iconSize, active: video.isOn, colour: colour) {
            video.toggle(track: track, app: app)
        }
        .disabled(track.isEpisode)
        .accessibilityLabel("Music video")
        .overlay(alignment: .topTrailing) {
            if video.isOn, video.phase == .loading {
                ProgressView()
                    .controlSize(.small)
                    .offset(x: -2, y: 2)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// The picture in the artwork's place, the whole width at its own aspect, black around it rather than stretched.
struct MusicVideoStage: View {
    var body: some View {
        let video = MusicVideoController.shared
        ZStack {
            Color.black
            MusicVideoLayerView(player: video.player, fill: false)
            if video.buffering {
                ProgressView()
                    .tint(.white)
            }
        }
        .aspectRatio(CGFloat(video.aspectRatio), contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: LargeArtwork.radius))
        .accessibilityLabel("Music video")
    }
}

/// Landscape: the picture fills the screen behind the controls, shaded so they stay readable over it.
struct MusicVideoBackdrop: View {
    var body: some View {
        let video = MusicVideoController.shared
        ZStack {
            Color.black
            MusicVideoLayerView(player: video.player, fill: true)
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.35), location: 0),
                    .init(color: .clear, location: 0.3),
                    .init(color: .clear, location: 0.55),
                    .init(color: .black.opacity(0.55), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            if video.buffering {
                ProgressView()
                    .tint(.white)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct MusicVideoLayerView: UIViewRepresentable {
    let player: AVPlayer
    let fill: Bool

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .black
        view.show(player, fill: fill)
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        view.show(player, fill: fill)
    }

    static func dismantleUIView(_ view: PlayerView, coordinator: Void) {
        (view.layer as? AVPlayerLayer)?.player = nil
    }

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }

        func show(_ player: AVPlayer, fill: Bool) {
            guard let layer = layer as? AVPlayerLayer else { return }
            layer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
            if layer.player !== player { layer.player = player }
        }
    }
}

/// The path handler may fire again before the monitor stops; only the first answer resumes.
private nonisolated final class MusicVideoOnce: Sendable {
    private let claimed = OSAllocatedUnfairLock(initialState: false)

    func claim() -> Bool {
        claimed.withLock { claimed in
            defer { claimed = true }
            return !claimed
        }
    }
}
