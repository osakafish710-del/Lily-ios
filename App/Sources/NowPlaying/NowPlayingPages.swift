import SwiftUI
import YTMCore

struct CompactControls: View {
    let track: Track

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                ArtworkView(url: track.thumbnail, size: 52)
                CompactTransport(playSize: 44) { TrackTitle(track: track, compact: true) }
            }
            MiniProgress()
        }
        .padding(.horizontal, NowPlayingScreen.padding)
        .padding(.vertical, 8)
    }
}

/// Equatable so switching panel tabs never redraws the artwork or controls
struct ArtworkPageView: View, Equatable {
    let track: Track
    let moves: Bool
    let stillHidden: Bool
    let peeks: Bool
    /// Wider than tall in the pager, where the music video fills the background instead of the artwork's place
    var wide = false
    let open: (PanelTab) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.track == rhs.track && lhs.moves == rhs.moves && lhs.stillHidden == rhs.stillHidden && lhs.peeks == rhs.peeks
            && lhs.wide == rhs.wide
    }

    @Environment(AppModel.self) private var app

    var body: some View {
        // An episode has chapters instead, and a song without lyrics gets its room back.
        // Landscape has no height for the peek, so it rests there.
        let showsPeek = peeks && !wide && !track.isEpisode && !app.player.lyrics.isMissing
        // Study mode draws its own picture over this page, so the video layer lives there alone while it is up
        let video = MusicVideoController.shared
        let showsVideo = video.showsVideo(for: track) && !app.studyMode
        Group {
            if wide && showsVideo {
                // With MV on, the picture fills the whole background and the controls sit over it,
                // exactly as they already do.
                HStack(spacing: 0) {
                    Color.clear
                        .accessibilityAction(named: "Up next") { open(.upNext) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.vertical, 12)
                        .padding(.leading, NowPlayingScreen.padding)
                    NowPlayingControls(track: track, showsPeek: false, open: open)
                        .frame(maxWidth: .infinity)
                        .layoutPriority(1)
                }
            } else if wide {
                // Hibiki's landscape without MV: the jacket large on the left, the controls on the
                // right. The split is fixed, as flexible widths let the controls (spacers, slider)
                // claim the row and squeeze the jacket out of its half.
                GeometryReader { space in
                    HStack(spacing: 0) {
                        LargeArtwork(track: track, moves: moves, stillHidden: stillHidden)
                            .accessibilityAction(named: "Up next") { open(.upNext) }
                            .padding(.vertical, 12)
                            .padding(.leading, NowPlayingScreen.padding)
                            .frame(width: space.size.width * 0.46, height: space.size.height)
                        NowPlayingControls(track: track, showsPeek: false, spread: true, open: open)
                            .frame(width: space.size.width * 0.54, height: space.size.height)
                    }
                }
            } else {
                VStack(spacing: 0) {
                    Group {
                        if showsVideo {
                            MusicVideoStage()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            LargeArtwork(track: track, moves: moves, stillHidden: stillHidden)
                        }
                    }
                    .accessibilityAction(named: "Up next") { open(.upNext) }
                    .padding(.vertical, 12)
                    // The video runs the screen's whole width, the artwork keeps its margin
                    .padding(.horizontal, showsVideo ? 0 : NowPlayingScreen.padding)
                    NowPlayingControls(track: track, showsPeek: showsPeek, open: open)
                        // Sized first, so the artwork takes only the room they leave
                        .layoutPriority(1)
                }
            }
        }
        // Here, so the artwork grows as the row goes rather than jumping
        .animation(Theme.normal, value: showsPeek)
    }
}

struct NowPlayingControls: View {
    let track: Track
    let showsPeek: Bool
    /// Landscape without MV, where the column is tall enough to spread its rows over the height
    var spread = false
    let open: (PanelTab) -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Lyrics and MV as matching pills, left and right, as the reference has them
            HStack {
                PlayerPill(title: PanelTab.lyricsTitle(episode: track.isEpisode), active: false) { open(.lyrics) }
                Spacer()
                if !track.isEpisode {
                    MusicVideoPill(track: track)
                }
            }
            .padding(.bottom, 14)
            if spread { Spacer(minLength: 0) }
            TrackTitle(track: track, compact: false)
            if showsPeek {
                // By song, so the last one's line never shows over this one's lyrics
                LyricPeek { open(.lyrics) }
                    .id(track.id)
            }
            if spread { Spacer(minLength: 0) }
            Scrubber()
                // The line's row already keeps it clear of the title
                .padding(.top, showsPeek ? 4 : 12)
            if spread { Spacer(minLength: 0) }
            TransportControls()
            if spread { Spacer(minLength: 0) }
            PlayerOptions(track: track, open: open)
        }
        .padding(.horizontal, NowPlayingScreen.padding)
    }
}

/// A grey pill over the blurred jacket, the lyrics and MV switches' shared shape
struct PlayerPill: View {
    let title: LocalizedStringResource
    let active: Bool
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if busy {
                    ProgressView().controlSize(.small).tint(.white)
                }
                Text(plain: title)
                    .scaledFont(14, weight: .semibold)
                    .foregroundStyle(active ? .black : .white)
            }
            .padding(.horizontal, 18)
            .frame(height: 36)
            .background(active ? Color.white : Color.black.opacity(0.32), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressScale(scale: 0.95))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// The MV pill, mirroring the lyrics pill across the title
struct MusicVideoPill: View {
    let track: Track

    @Environment(AppModel.self) private var app

    var body: some View {
        let video = MusicVideoController.shared
        PlayerPill(title: "MV", active: video.isOn, busy: video.isOn && video.phase == .loading) {
            video.toggle(track: track, app: app)
        }
        .accessibilityLabel("Music video")
    }
}
