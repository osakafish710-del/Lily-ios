import SwiftUI
import YTMCore

/// Hibiki's study mode: Now Playing hidden behind a dark screen, the time large at the top and the artwork below,
/// so the phone can sit face-up while studying. No timer and nothing to fiddle with, only the transport and the
/// way out. The colours are fixed dark whatever the look, as hiding the screen is the point.
struct StudyModeView: View {
    let track: Track

    @Environment(AppModel.self) private var app

    var body: some View {
        GeometryReader { space in
            let wide = space.size.width > space.size.height
            Group {
                if wide {
                    HStack(spacing: 40) {
                        clock(size: min(space.size.height * 0.26, 150))
                        song(edge: min(space.size.height * 0.52, space.size.width * 0.36))
                    }
                } else {
                    VStack(spacing: 28) {
                        clock(size: min(space.size.width * 0.24, 160))
                        song(edge: min(space.size.width - 96, space.size.height * 0.36))
                    }
                }
            }
            .frame(width: space.size.width, height: space.size.height)
        }
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            IconButton(icon: .close, size: 44, iconSize: 18, colour: .white.opacity(0.55)) {
                app.settings.value.studyMode = false
            }
            .accessibilityLabel("Close")
            .padding(.top, 8)
            .padding(.trailing, 12)
        }
        // Dark in every look, placeholder art and all
        .environment(\.theme, Theme(look: .black, accent: Theme.lily))
        .preferredColorScheme(.dark)
    }

    private func clock(size: CGFloat) -> some View {
        TimelineView(.everyMinute) { timeline in
            VStack(spacing: 2) {
                Text(timeline.date, format: .dateTime.month(.wide).day().weekday(.wide))
                    .scaledFont(15, weight: .medium)
                    .foregroundStyle(Color.white.opacity(0.55))
                Text(timeline.date, format: .dateTime.hour().minute())
                    .font(.system(size: size, weight: .semibold, design: app.fontDesign.systemDesign))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.92))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
    }

    private func song(edge: CGFloat) -> some View {
        VStack(spacing: 18) {
            // The music video takes the artwork's place at its own aspect while its mode is on
            if MusicVideoController.shared.showsVideo(for: track) {
                MusicVideoStage()
                    .frame(width: edge)
            } else {
                ArtworkView(url: track.thumbnail, size: edge, radius: 12, pixelEdge: ImagePipeline.playerEdge)
                    .opacity(0.92)
            }
            VStack(spacing: 3) {
                Text(verbatim: track.title)
                    .scaledFont(17, weight: .semibold)
                    .foregroundStyle(Color.white.opacity(0.92))
                    .lineLimit(1)
                if !track.artistNames.isEmpty {
                    Text(verbatim: track.artistNames)
                        .scaledFont(14)
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 32)
            transport
        }
    }

    private var transport: some View {
        HStack(spacing: 36) {
            IconButton(icon: .previous, size: 52, iconSize: 30, colour: .white.opacity(0.85), feedback: .skip) {
                app.player.previous()
            }
            .accessibilityLabel("Previous song")
            PlayButton(size: 68, playing: app.player.shownPlaying, colour: .white, iconColour: .black) {
                app.player.togglePlayPause()
            }
            IconButton(icon: .next, size: 52, iconSize: 30, colour: .white.opacity(0.85), feedback: .skip) {
                app.player.next()
            }
            .accessibilityLabel("Next song")
            MusicVideoButton(track: track, colour: .white.opacity(0.85), size: 52, iconSize: 28)
        }
    }
}
