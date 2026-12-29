import SwiftUI
import YTMCore
import YTMPlayback

struct TrackTitle: View {
    let track: Track
    /// Small and without the rating and download buttons or the next song, so the title has room beside the controls.
    let compact: Bool

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                Button { app.openAlbum(of: track) } label: {
                    if compact {
                        Text(track.title)
                            .scaledFont(16, weight: .bold)
                            .foregroundStyle(theme.text)
                            .lineLimit(1)
                    } else {
                        // Hibiki's title flows sideways when it's too long to fit, rather than cutting off
                        MarqueeText(text: track.title, size: 22, weight: .bold, colour: theme.text)
                    }
                }
                .disabled(!track.mayHaveAlbum)
                Button { app.openArtist(of: track) } label: {
                    if compact {
                        Text(track.artistNames)
                            .scaledFont(13)
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(1)
                    } else {
                        MarqueeText(text: track.artistNames, size: 16, weight: .regular, colour: theme.textSecondary)
                    }
                }
                .disabled(track.firstArtistId == nil)
            }
            .buttonStyle(PressScale(scale: 0.98))
            .frame(maxWidth: .infinity, alignment: .leading)
            if !compact {
                RatingButtons(track: track)
            }
        }
    }
}

/// One line that scrolls sideways in a loop when it doesn't fit, and sits still when it does.
/// The words are drawn twice with a gap, so the loop wraps without a jump.
private struct MarqueeText: View {
    let text: String
    let size: CGFloat
    let weight: Font.Weight
    let colour: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var textWidth: CGFloat = 0
    @State private var roomWidth: CGFloat = 0
    @State private var shifted = false

    private var overflows: Bool { textWidth > roomWidth + 1 && roomWidth > 0 }

    var body: some View {
        GeometryReader { room in
            HStack(spacing: 48) {
                line
                if overflows && !reduceMotion {
                    line.accessibilityHidden(true)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .offset(x: shifted && overflows && !reduceMotion ? -(textWidth + 48) : 0)
            .frame(width: room.size.width, alignment: .leading)
            .clipped()
            .onGeometryChange(for: CGFloat.self) { _ in room.size.width } action: { roomWidth = $0 }
        }
        .frame(height: size * 1.35)
        .accessibilityLabel(Text(verbatim: text))
        .onChange(of: overflows, initial: true) { _, flows in
            shifted = false
            guard flows, !reduceMotion else { return }
            // A beat at rest first, then a steady crawl, wrapping through the second copy
            withAnimation(.linear(duration: Double(textWidth + 48) / 28).delay(1.2).repeatForever(autoreverses: false)) {
                shifted = true
            }
        }
        .id(text)
    }

    private var line: some View {
        Text(verbatim: text)
            .scaledFont(size, weight: weight)
            .foregroundStyle(colour)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .background {
                GeometryReader { measured in
                    Color.clear.onGeometryChange(for: CGFloat.self) { _ in measured.size.width } action: { textWidth = $0 }
                }
            }
    }
}

/// Hibiki's thin heart beside the title: filled while the song is liked, a tap likes or unlikes it.
/// Signed out it still shows, and a tap asks for sign-in through the usual rating path's toast.
private struct RatingButtons: View {
    let track: Track

    @Environment(AppModel.self) private var app

    var body: some View {
        let liked = app.rating(of: track) == .like
        Button {
            if app.isSignedIn {
                app.rate(track, liked ? .none : .like)
            } else {
                app.sheet = .signIn
            }
        } label: {
            IconView(icon: liked ? .heartFilled : .heart, size: 28, colour: liked ? theme.accent : .white)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressScale(scale: 0.9))
        .accessibilityLabel(liked ? "Unlike" : "Like")
        .accessibilityAddTraits(liked ? .isSelected : [])
    }

    @Environment(\.theme) private var theme
}
