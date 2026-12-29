import SwiftUI
import YTMCore

/// Hibiki's study mode: Now Playing hidden behind a dark screen, the time large and the artwork beside
/// or below it, so the phone can sit face-up while studying. No timer and nothing to fiddle with, only
/// the transport, the MV switch and the way out. The colours are fixed dark whatever the look, as
/// hiding the screen is the point. Portrait: clock, artwork, title, line, transport. Landscape:
/// artwork on the left, clock and the rest on the right, as the approved mock has them.
struct StudyModeView: View {
    let track: Track

    @Environment(AppModel.self) private var app

    var body: some View {
        GeometryReader { space in
            let wide = space.size.width > space.size.height
            Group {
                if wide {
                    HStack(spacing: 48) {
                        artwork(edge: min(space.size.height - 96, space.size.width * 0.38))
                        VStack(spacing: 22) {
                            clock(size: min(space.size.height * 0.3, 170))
                            titleLine
                            MiniProgress()
                            transport
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 48)
                } else {
                    VStack(spacing: 26) {
                        clock(size: min(space.size.width * 0.26, 170))
                        artwork(edge: min(space.size.width - 96, space.size.height * 0.36))
                        titleLine
                        MiniProgress()
                            .padding(.horizontal, 8)
                        transport
                    }
                    .padding(.horizontal, 40)
                }
            }
            .frame(width: space.size.width, height: space.size.height)
        }
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            // The mock's badge is the way out, so it says what it closes
            Button {
                app.settings.value.studyMode = false
            } label: {
                Text("Study mode")
                    .scaledFont(14, weight: .semibold)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 36)
                    .background(Color(rgb: RGB(hex: 0x7b5cd6)), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(PressScale(scale: 0.95))
            .accessibilityLabel("Close")
            .padding(.top, 12)
            .padding(.trailing, 16)
        }
        // Dark in every look, placeholder art and all
        .environment(\.theme, Theme(look: .black, accent: Theme.lily))
        .preferredColorScheme(.dark)
    }

    private func clock(size: CGFloat) -> some View {
        TimelineView(.everyMinute) { timeline in
            VStack(spacing: 2) {
                Text(timeline.date, format: .dateTime.hour().minute())
                    .font(app.fontDesign.font(size: size, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.92))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(timeline.date, format: .dateTime.month(.wide).day().weekday(.wide))
                    .scaledFont(15, weight: .medium)
                    .foregroundStyle(Color.white.opacity(0.55))
            }
        }
    }

    private func artwork(edge: CGFloat) -> some View {
        // The music video takes the artwork's place at its own aspect while its mode is on
        Group {
            if MusicVideoController.shared.showsVideo(for: track) {
                MusicVideoStage(radius: 12)
                    .frame(width: edge)
            } else {
                ArtworkView(url: track.thumbnail, size: edge, radius: 12, pixelEdge: ImagePipeline.playerEdge)
                    .opacity(0.92)
            }
        }
    }

    private var titleLine: some View {
        Text(verbatim: track.artistNames.isEmpty ? track.title : "\(track.title)  •  \(track.artistNames)")
            .scaledFont(16, weight: .medium)
            .foregroundStyle(Color.white.opacity(0.85))
            .lineLimit(1)
    }

    private var transport: some View {
        HStack(spacing: 36) {
            IconButton(icon: .previous, size: 52, iconSize: 30, colour: .white.opacity(0.85), feedback: .skip) {
                app.player.previous()
            }
            .accessibilityLabel("Previous song")
            PlayButton(size: 68, playing: app.player.shownPlaying, colour: Color.white.opacity(0.18), iconColour: .white) {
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
