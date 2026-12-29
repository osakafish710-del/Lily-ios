import Foundation

/// Hibiki's search landing: genre tiles and the Japan / global / rising rankings, all YouTube Music's own
/// data. Any part that fails comes back empty rather than invented, and the landing shows what it has.
public struct SearchDiscovery: Sendable {
    public var genres: [Card] = []
    public var japan: [Track] = []
    public var global: [Track] = []
    public var rising: [Track] = []

    public init() {}
}

extension YTMusic {
    @concurrent
    public func searchDiscovery() async -> SearchDiscovery {
        async let genres = genreTiles()
        async let japanPlaylists = chartPlaylists(country: "JP")
        async let globalPlaylists = chartPlaylists(country: "ZZ")
        let (tiles, jp, zz) = await (genres, japanPlaylists, globalPlaylists)
        // Japan's daily chart, the global daily chart, and Japan's rising chart, as the old Hibiki picked
        // them: by title where YouTube names them, else by their place on the charts page.
        async let japan = chartSongs(jp.pickDaily(fallbackIndex: 2))
        async let global = chartSongs(zz.pickDaily(fallbackIndex: 0))
        async let rising = chartSongs(jp.pickRising())
        var discovery = SearchDiscovery()
        discovery.genres = tiles
        discovery.japan = await japan
        discovery.global = await global
        discovery.rising = await rising
        // A ranking that came back empty falls back to the charts page's own lists, never to made-up songs.
        if discovery.japan.isEmpty || discovery.global.isEmpty || discovery.rising.isEmpty {
            let fallback = await chartFallback()
            if discovery.japan.isEmpty { discovery.japan = fallback }
            if discovery.global.isEmpty { discovery.global = fallback }
            if discovery.rising.isEmpty { discovery.rising = fallback }
        }
        return discovery
    }

    private func genreTiles() async -> [Card] {
        guard let chips = try? await moodsAndGenres() else { return [] }
        return chips.genres.isEmpty ? chips.moods : chips.genres
    }

    /// The chart playlists YouTube lists for a country, `JP` for Japan and `ZZ` for global, which is how
    /// the charts page itself selects one.
    private func chartPlaylists(country: String) async -> [Card] {
        var locale = innerTube.currentLocale()
        if country != "ZZ" { locale.region = country }
        guard let response = try? await innerTube.browse(
            Charts.browseId, params: Charts.params, formData: ["selectedValues": [country]],
            authenticated: false, fieldMask: FieldMasks.charts, locale: locale
        ) else { return [] }
        let sections = BrowseShelves(response, context: ItemContext(language: locale.hl)).sections
        var seen = Set<String>()
        var playlists: [Card] = []
        for section in sections {
            guard case .cards(let shelf) = section else { continue }
            for card in shelf.cards where card.kind == .playlist && seen.insert(card.id).inserted {
                playlists.append(card)
            }
        }
        return playlists
    }

    private func chartSongs(_ playlist: Card?) async -> [Track] {
        guard let playlist else { return [] }
        let id = playlist.id.hasPrefix("VL") ? String(playlist.id.dropFirst(2)) : playlist.id
        return Array(((try? await playlistTracks(id)) ?? []).prefix(10))
    }

    /// The trending list off the ordinary charts page, for a ranking whose own playlist didn't answer.
    private func chartFallback() async -> [Track] {
        let locale = innerTube.currentLocale()
        guard let shelves = try? await chartShelves(locale: locale, reload: false) else { return [] }
        let charts = Charts(shelves.sections)
        if !charts.trendingTracks.isEmpty { return Array(charts.trendingTracks.prefix(10)) }
        guard let id = charts.trendingPlaylistId else { return [] }
        return Array(((try? await playlistTracks(id)) ?? []).prefix(10))
    }
}

private extension [Card] {
    func pickDaily(fallbackIndex: Int) -> Card? {
        first {
            ($0.title.contains("デイリー") || $0.title.contains("Daily"))
                && !$0.title.contains("人気上昇") && !$0.title.contains("Trending")
        } ?? (indices.contains(fallbackIndex) ? self[fallbackIndex] : first)
    }

    func pickRising() -> Card? {
        first {
            $0.title.contains("人気上昇") || $0.title.contains("Trending") || $0.title.contains("Rising")
        }
    }
}
