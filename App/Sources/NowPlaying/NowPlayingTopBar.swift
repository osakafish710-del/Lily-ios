import SwiftUI
import YTMCore
import YTMPlayback

/// Its menu skips rating, by the title, and queueing, no use for the playing song
struct NowPlayingTopBar: View {
    let track: Track?
    var overClip = false
    let open: (PanelTab) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    var body: some View {
        HStack {
            // Hibiki's close: a grey circle with a down chevron, top left
            Button { dismiss() } label: {
                IconView(icon: .chevronDown, size: 24, colour: .white)
                    .frame(width: 44, height: 44)
                    .background(Color.black.opacity(0.32), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(PressScale(scale: 0.92))
            .accessibilityLabel("Close")
            Spacer()
            jamButton
        }
        .padding(.horizontal, NowPlayingScreen.padding - 4)
        .padding(.top, 12)
    }

    private var jamButton: some View {
        let jam = app.player.jam
        let waiting = jam?.pending.count ?? 0
        return Button { app.present(.jam) } label: {
            IconView(icon: .group, size: 22, colour: jam == nil ? .white : theme.accent)
                .frame(width: 44, height: 44)
                .background(Color.black.opacity(0.32), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressScale(scale: 0.92))
        .accessibilityLabel("Jam")
        .accessibilityValue(Text(verbatim: waiting > 0 ? String(waiting) : ""))
        .overlay(alignment: .topTrailing) {
            if waiting > 0 {
                Text(verbatim: String(waiting)).font(.system(size: 11, weight: .bold))
                    .foregroundStyle(theme.textInverse)
                    .frame(minWidth: 17, minHeight: 17).background(theme.text, in: Circle())
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// The player's More menu, in the bottom row's last grey circle. Share, Cast and Save to playlist have
/// circles of their own and Lyrics and MV their pills, so they leave the menu; the rest stays reachable.
struct NowPlayingMoreMenu: View {
    let track: Track
    let open: (PanelTab) -> Void

    @Environment(AppModel.self) private var app

    private static let ownCircle: Set<PlayerAction> = [.share, .cast, .saveToPlaylist, .lyrics, .musicVideo]

    var body: some View {
        Menu {
            // Study mode lives here too, not only in Settings, as the player is where it's wanted
            Button {
                app.settings.value.studyMode = true
            } label: {
                Label("Study mode", systemImage: "book")
            }
            Divider()
            ForEach(PlayerAction.allCases.filter { !Self.ownCircle.contains($0) }, id: \.self) { item($0, for: track) }
            LoopItems()
            TrackDownloadItem(track: track)
            ListenedItem(episode: track)
            SongLibraryItem(track: track)
            SongInfoItems(track: track)
            // Outside the actions, so a Block button on the player row leaves it here
            BlockSongItem(track: track)
            if track.isEpisode, track.showId != nil {
                EpisodeSpeedPicker()
            }
        } label: {
            IconView(icon: .more, size: 24, colour: .white)
                .frame(width: 52, height: 52)
                .background(Color.black.opacity(0.32), in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel("More options")
    }

    @ViewBuilder
    private func item(_ action: PlayerAction, for track: Track) -> some View {
        switch action {
        case .sleepTimer: SleepTimerMenu(inMenu: true)
        // A menu can't hold a route picker
        case .airPlay: EmptyView()
        // Its device list can't open from a menu, but a cast whose button was taken off can still be stopped
        case .cast: StopCastItem()
        case .lyrics: Button(action.name(for: track)) { open(.lyrics) }
        case .musicVideo:
            if !track.isEpisode {
                Button(action.name) { MusicVideoController.shared.toggle(track: track, app: app) }
            }
        case .upNext: Button(action.name) { open(.upNext) }
        case .saveToPlaylist: Button(action.name) { app.addToPlaylist(track) }
        case .pin: PinItem(card: Card(song: track))
        case .bestPart: BestPartButton(inMenu: true)
        case .goToArtist:
            if track.isEpisode {
                PodcastLink(episode: track)
            } else {
                Button(action.name) { app.openArtist(of: track) }.disabled(track.firstArtistId == nil)
            }
        case .goToAlbum:
            if !track.isEpisode { Button(action.name) { app.openAlbum(of: track) }.disabled(!track.mayHaveAlbum) }
        case .copyLink: Button(action.name) { app.copyLink(track.link) }
        case .share: Button(action.name) { app.share(track.link, title: track.title) }
        case .block: if let artist = track.artists.first { BlockItem(artist: artist) }
        }
    }
}

/// Isolated so Cast volume or state updates never redraw the top bar
private struct StopCastItem: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let casting = app.player.casting {
            Button("Stop casting to \(casting.device.name)", role: .destructive) { app.player.stopCasting() }
        }
    }
}

private struct EpisodeSpeedPicker: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let player = app.player
        Picker("Speed for this podcast", selection: Binding(get: { player.showSpeed }, set: { player.setShowSpeed($0) })) {
            Text("As in Settings").tag(Double?.none)
            ForEach(Settings.speeds, id: \.self) { Text(verbatim: $0.formatted() + "×").tag(Double?.some($0)) }
        }
        .pickerStyle(.menu)
    }
}

/// An A-B loop's edges at the playhead, none while casting as a receiver can't lap
private struct LoopItems: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let player = app.player
        if player.casting == nil, player.jam == nil {
            // The time isn't observed, so too short a loop is turned down on the tap rather than greyed out
            Section {
                Button("Set loop start") { player.setLoop(start: player.currentTime, end: player.loopEnd) }
                Button("Set loop end") { player.setLoop(start: player.loopStart, end: player.currentTime) }
                if player.loopStart != nil || player.loopEnd != nil {
                    Button("Clear loop", role: .destructive) { player.setLoop(start: nil, end: nil) }
                }
            }
        }
    }
}
