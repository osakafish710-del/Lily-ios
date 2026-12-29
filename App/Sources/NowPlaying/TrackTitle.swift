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
                    Text(track.title)
                        .scaledFont(compact ? 16 : 22, weight: .bold)
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                }
                .disabled(!track.mayHaveAlbum)
                Button { app.openArtist(of: track) } label: {
                    Text(track.artistNames)
                        .scaledFont(compact ? 13 : 16)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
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
