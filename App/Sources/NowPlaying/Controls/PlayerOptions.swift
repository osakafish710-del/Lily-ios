import SwiftUI
import YTMCore

extension PlayerAction {
    var name: String {
        switch self {
        case .sleepTimer: String(localized: "Sleep timer")
        case .airPlay: "AirPlay"
        case .cast: String(localized: "Cast")
        case .lyrics: String(localized: PanelTab.lyricsTitle(episode: false))
        case .musicVideo: String(localized: "Music video")
        case .upNext: String(localized: "Up next")
        case .saveToPlaylist: String(localized: "Save to playlist")
        case .pin: String(localized: "Pin to library")
        case .bestPart: String(localized: "Best part")
        case .goToArtist: String(localized: "Go to artist")
        case .goToAlbum: String(localized: "Go to album")
        case .copyLink: String(localized: "Copy link")
        case .share: String(localized: "Share")
        case .block: String(localized: "Block artist")
        }
    }

    /// Lyrics open an episode's chapters
    func name(for track: Track) -> String {
        self == .lyrics ? String(localized: PanelTab.lyricsTitle(episode: track.isEpisode)) : name
    }
}

/// Hibiki's bottom row: four grey circles — share, cast, playlist, more — spread across the player.
/// The volume slider only joins them while casting, where the phone's buttons don't reach.
struct PlayerOptions: View {
    let track: Track
    let open: (PanelTab) -> Void

    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 4) {
            if app.player.casting != nil {
                VolumeControl()
            }
            HStack {
                circle(.shareBox, label: "Share") { app.share(track.link, title: track.title) }
                Spacer()
                CastButton(circle: true)
                Spacer()
                circle(.playlist, label: "Save to playlist") { app.addToPlaylist(track) }
                Spacer()
                NowPlayingMoreMenu(track: track, open: open)
            }
            .padding(.top, 10)
            .padding(.bottom, 4)
        }
    }

    private func circle(_ icon: Icon, label: LocalizedStringResource, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            IconView(icon: icon, size: 24, colour: .white)
                .frame(width: 52, height: 52)
                .background(Color.black.opacity(0.32), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressScale(scale: 0.92))
        .accessibilityLabel(Text(plain: label))
    }
}

private struct VolumeControl: View {
    @Environment(AppModel.self) private var app
    @State private var volume = SystemVolume()
    /// Held locally while dragging Cast volume so `player.casting` doesn't invalidate peers at 120 Hz
    @State private var castDrag: Double?

    var body: some View {
        // The Cast device's own volume while casting
        let cast = app.player.casting?.volume
        let muted = castDrag == nil && (cast?.muted ?? app.muted)
        let level = castDrag ?? cast?.level ?? Double(volume.level)
        HStack(spacing: 8) {
            IconButton(icon: icon(muted: muted, level: level), size: 36, iconSize: 20) { toggleMute() }
                .accessibilityLabel(muted ? "Unmute" : "Mute")
            BarSlider(value: muted ? 0 : level, changed: { setVolume($0, committed: false) }, committed: { setVolume($0) })
                .accessibilityLabel("Volume")
                .background { SystemVolumeView(volume: volume).frame(width: 1, height: 1).accessibilityHidden(true) }
        }
        .onChange(of: app.player.casting?.device.id) { castDrag = nil }
    }

    private func icon(muted: Bool, level: Double) -> Icon {
        if muted || level == 0 { return .volumeOff }
        return level < 0.5 ? .volumeLow : .volume
    }

    private func toggleMute() {
        guard var cast = app.player.casting?.volume else { return app.player.toggleMute() }
        castDrag = nil
        cast.muted.toggle()
        app.player.setCastVolume(cast)
    }

    /// Moving the slider unmutes, as it would on a muted phone. A Cast device is sent the level once let go.
    private func setVolume(_ value: Double, committed: Bool = true) {
        if var cast = app.player.casting?.volume {
            if !committed {
                castDrag = value
                return
            }
            castDrag = nil
            cast.level = value
            cast.muted = false
            app.player.setCastVolume(cast)
            return
        }
        if app.muted { app.player.toggleMute() }
        volume.set(Float(value))
    }
}
