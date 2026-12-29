import Foundation

extension YTMusic {
    /// What playing a card queues; for an artist, its top songs without the discography the page fetches.
    @concurrent
    public func tracks(of card: Card) async throws -> [Track] {
        switch card.kind {
        case .album: try await albumPage(card.id).headerTracks
        case .playlist, .podcast: try await playlistTracks(card.id)
        // The first batch alone, as Play goes by the page
        case .artist where Renderers.isUploadPage(card.id): try await uploadedArtistPage(card.id).headerTracks
        case .artist: try await artist(card.id, songsOnly: true).songs
        case .genre, .song: []
        }
    }

    @concurrent
    public func playlistTracks(_ playlistId: String) async throws -> [Track] {
        try await playlistTracks(playlistId, limit: Self.cap(for: playlistId), asOwner: true)
    }

    /// Throws rather than end short, so a downloaded or exported playlist never loses songs to a bad connection.
    /// `PlaylistCutShort` holds what a list that led back to its start gave
    @concurrent
    public func wholePlaylistTracks(_ playlistId: String) async throws -> [Track] {
        try await playlistTracks(playlistId, limit: Self.cap(for: playlistId), asOwner: true, whole: true)
    }

    /// Read off the byline YouTube's queue gives the song
    @concurrent
    public func album(ofSong videoId: String) async throws -> AlbumRef {
        let reply = try await innerTube.post(
            "music/get_queue", body: ["videoIds": [try Self.videoId(videoId)]], authenticated: false, needsVisitorData: false,
            fieldMask: FieldMasks.songAlbum
        )
        let song = Renderers.panelVideo(reply["queueDatas"][0]["content"])
        guard let album = Renderers.album(song["longBylineText"].runs) else {
            throw YTMError(.notFound, String(localized: "YouTube has no album for this song."))
        }
        return album
    }

    /// Found by title and artists. Uploads, such as slowed or sped-up edits, have none.
    @concurrent
    public func songVersion(of video: Track) async throws -> Track? {
        guard case .tracks(let found)? = try? await search("\(video.title) \(video.artistNames)", .songs) else { return nil }
        return found.tracks.first { !$0.isVideo && Self.isSongVersion(of: video, $0) }
    }

    /// Other takes of the song, songs then videos as live takes often are
    @concurrent
    public func otherVersions(of track: Track) async throws -> [Track] {
        let title = LyricsMatch.songTitle(track)
        let query = "\(LyricsMatch.bareTitle(title)) \(track.artistNames)"
        async let videos = try? search(query, .videos, retries: 0, bulk: false)
        // One side failing still leaves the other's versions, as the music video only needs the videos.
        let songs = try? await search(query, .songs, bulk: false)
        let key = LyricsMatch.workKey(title)
        var seen: Set<String> = [track.id]
        var matches: [Track] = []
        for case .tracks(let found)? in [songs, await videos] {
            for version in found.tracks where !seen.contains(version.id) && version.isBy(anyOf: track.artists) {
                let name = LyricsMatch.songTitle(version)
                guard name == title || LyricsMatch.workKey(name) == key else { continue }
                seen.insert(version.id)
                matches.append(version)
            }
        }
        return matches
    }

    /// The music video of a song, for showing its picture over the song's own audio: the track itself when it
    /// already is the video, else the closest-length video among its other versions, as a live take or an edit
    /// drifts furthest from the song. Nil for uploads and episodes, which have no separate video to find.
    @concurrent
    public func musicVideoVersion(of track: Track) async throws -> Track? {
        if track.isVideo { return track }
        guard !track.isUpload, !track.isEpisode else { return nil }
        // The videos search alone, as the songs search beside it only doubled the wait for the MV button.
        guard case .tracks(let found)? = try? await search(
            "\(LyricsMatch.bareTitle(LyricsMatch.songTitle(track))) \(track.artistNames)", .videos, retries: 0, bulk: false
        ) else { return nil }
        let title = LyricsMatch.songTitle(track)
        let key = LyricsMatch.workKey(title)
        let videos = found.tracks.filter { version in
            guard version.isVideo, version.id != track.id, version.isBy(anyOf: track.artists) else { return false }
            let name = LyricsMatch.songTitle(version)
            return name == title || LyricsMatch.workKey(name) == key
        }
        guard let seconds = track.duration else { return videos.first }
        return videos.min { lhs, rhs in
            let left = lhs.duration.map { abs($0 - seconds) } ?? .max
            let right = rhs.duration.map { abs($0 - seconds) } ?? .max
            return left < right
        }
    }

    @concurrent
    public func suggestions(for query: String, onMiss: @Sendable () async throws -> Void = {}) async -> [String] {
        let prefix = SearchShelfKey.normalise(query)
        guard !Task.isCancelled, !prefix.isEmpty, !JamInvite.isPrivateText(query) else { return [] }
        let cache = apiCache
        let locale = innerTube.currentLocale()
        let key = APICache.localeKey(prefix, locale)
        // Backspacing to a prefix we've seen can skip the typing delay too.
        if let hit = cache.suggestions.cached(key) { return hit }
        guard (try? await onMiss()) != nil, cache === apiCache else { return [] }
        // An empty answer may be a layout we can't read, give it another go next time
        return (try? await cache.suggestions.value(for: key, keep: { !$0.isEmpty }) { [innerTube] in
            let response = try await innerTube.post(
                "music/get_search_suggestions", body: ["input": query], authenticated: false, needsVisitorData: false,
                fieldMask: FieldMasks.searchSuggestions, locale: locale
            )
            return Renderers.suggestions(in: response)
        }) ?? []
    }

    /// Only the same title by one of the same artists counts, so an edit is never swapped for the original or a
    /// namesake by someone else. Labels such as "(Official Video)" and the artist a video leads with aside.
    static func isSongVersion(of video: Track, _ song: Track) -> Bool {
        guard song.isBy(anyOf: video.artists) else { return false }
        let videoTitle = LyricsMatch.songTitle(video), songTitle = LyricsMatch.songTitle(song)
        // The raw titles' versions too, lest a version after a bare "ft." credit be cut with it
        return LyricsMatch.title(videoTitle).caseInsensitiveCompare(LyricsMatch.title(songTitle)) == .orderedSame
            && LyricsMatch.versions(videoTitle) == LyricsMatch.versions(songTitle)
            && LyricsMatch.creditTail(videoTitle) == LyricsMatch.creditTail(songTitle)
    }
}

extension Renderers {
    static func suggestions(in response: JSON) -> [String] {
        var out: [String] = []
        func read(_ list: JSON) {
            for item in list["contents"].elements {
                if let text = item["searchSuggestionRenderer", "suggestion"].text, !text.isEmpty {
                    out.append(text)
                }
            }
        }
        for section in response["contents"].elements {
            read(section["searchSuggestionsSectionRenderer"])
            // Some visitor IDs always get them in a shelf instead
            for shelf in section["sectionListRenderer", "contents"].elements { read(shelf["musicShelfRenderer"]) }
        }
        return out
    }
}
