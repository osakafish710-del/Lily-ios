import SwiftUI
import YTMCore
import YTMPlayback

/// Apple Music's way, the whole width at the top, under the bar, fading into the background below
struct TallMotion: View {
    let clip: MotionClip
    let active: Bool
    /// Off the page, the player and its buffers go, made again from the file on return.
    let onPage: Bool

    @Environment(\.scenePhase) private var scenePhase

    private static let mask = LinearGradient(
        stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)],
        startPoint: .top,
        endPoint: .bottom
    )

    /// Shades the clip under the status bar and the top bar's light icons, as a bright clip would hide them.
    private static let scrim = LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom)

    var body: some View {
        GeometryReader { space in
            ZStack {
                Image(decorative: clip.frame, scale: 1)
                    .resizable()
                    .scaledToFill()
                // Likewise in the background.
                if let file = clip.file, onPage, scenePhase != .background {
                    TallMotionVideo(file: file, active: active && scenePhase == .active)
                }
            }
            // A shorter screen, as iPhone Duo's outer one, crops it rather than run it under the controls.
            .frame(width: space.size.width, height: min(space.size.width * 4 / 3, space.size.height * 0.62))
            .clipped()
            .overlay(alignment: .top) { Self.scrim.frame(height: 160) }
            .mask(Self.mask)
        }
        .ignoresSafeArea()
        .opacity(active ? 1 : 0)
        .animation(MotionArtworkView.fade, value: active)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Reads `isPlaying` and `sheetCovered` alone so play, pause and modal sheets never rebuild the tall motion mask or still frame
private struct TallMotionVideo: View {
    let file: URL
    let active: Bool

    @Environment(AppModel.self) private var app
    @Environment(\.sheetCovered) private var sheetCovered
    /// Fade in once per player, even when another sheet covers it for a while
    @State private var drawn = false

    var body: some View {
        LoopingVideo(url: file, playing: active && !sheetCovered && app.player.isPlaying) {
            drawn = true
        }
        .opacity(drawn ? 1 : 0)
        .animation(MotionArtworkView.fade, value: drawn)
    }
}

/// Hibiki's player backdrop: the jacket itself, blurred wide and darkened under the controls, as the
/// Amazon Music reference has it. No jacket, a plain dark ground.
struct NowPlayingBackground: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ZStack {
            Color.black
            if let thumbnail = app.player.current?.thumbnail {
                ArtworkImage(url: thumbnail, edge: 240, placeholder: false, pixelEdge: ImagePipeline.cardEdge)
                    .scaleEffect(1.6)
                    .blur(radius: 60)
                    .opacity(0.85)
            }
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.25), location: 0),
                    .init(color: .black.opacity(0.45), location: 0.55),
                    .init(color: .black.opacity(0.78), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
        }
        .animation(.easeInOut(duration: 0.5), value: app.player.current?.thumbnail)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
