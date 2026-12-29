import Foundation
import os
import Synchronization

/// The free path asks clients YouTube hands plain URLs to, so playing needs no player script, trying the next only
/// once the one before fails or stalls, as YouTube tends to break one at a time
struct StreamResolver: Sendable {
    let innerTube: InnerTube
    /// Holds the player script the token path unscrambles with
    var store: FileStore = .shared

    private struct State: Sendable {
        /// Clients whose URLs googlevideo cuts off here, refused longest ago first, kept for the session
        var cutOffClients: [String] = []
        /// Clients whose `player` request failed for a song a later client then played, demoted for `demotedFor`
        var failedClients: [String: ContinuousClock.Instant] = [:]
        /// When the token path played after every open client failed, asked first for `demotedFor`
        var tokenFirstSince: ContinuousClock.Instant?
    }

    private static let state = Mutex(State())
    static let demotedFor: Duration = .seconds(10 * 60)

    /// Whether every client asked before the token path is cut off once `client` newly is, so songs need tokens
    static func cutOff(client: String) -> Bool {
        guard ClientProfile.plainStreamClients.contains(where: { $0.name == client }),
              let cut = state.withLock({ mark(&$0.cutOffClients, client) ? $0.cutOffClients : nil }) else { return false }
        Logger.streams.warning("\(client, privacy: .public) streams are cut off here, asking other clients first from now on")
        return split(ClientProfile.plainStreamClients, cut: cut).open.isEmpty
    }

    /// Moves `client` to the back of `cut`, returning whether it is new there
    static func mark(_ cut: inout [String], _ client: String) -> Bool {
        let new = !cut.contains(client)
        cut.removeAll { $0 == client }
        cut.append(client)
        return new
    }

    /// The clients not cut off, then those that are, refused longest ago first, and within open ones any that failed
    /// within `demotedFor` go last, failed longest ago first
    static func clients(
        cut: [String], failed: [String: ContinuousClock.Instant] = [:], at now: ContinuousClock.Instant = .now
    ) -> [ClientProfile] {
        let all = ClientProfile.plainStreamClients
        let open = all.filter { !cut.contains($0.name) }
        let demoted = { (client: ClientProfile) in failed[client.name].flatMap { now - $0 < Self.demotedFor ? $0 : nil } }
        let sunk = open.compactMap { client in demoted(client).map { (client, $0) } }.sorted { $0.1 < $1.1 }.map(\.0)
        return open.filter { demoted($0) == nil } + sunk + cut.compactMap { name in all.first { $0.name == name } }
    }

    /// After a pass that `played` with one client, the ones whose request failed or was outrun are demoted and it is
    /// not, while a pass where all fail says nothing of any one client
    static func record(_ failed: inout [String: ContinuousClock.Instant], failing: [String], played: String, at now: ContinuousClock.Instant) {
        failed = failed.filter { now - $0.value < demotedFor }
        for name in failing { failed[name] = now }
        failed[played] = nil
    }

    /// YouTube sometimes bot-checks a visitor ID, so when every client fails they are asked once more with a fresh one,
    /// kept only if it works
    func resolve(videoId: String, maxKbps: Int?, itag: Int? = nil) async throws -> ResolvedStream {
        let visitor = try await innerTube.visitorData()
        do {
            return try await resolveWithClients(videoId: videoId, maxKbps: maxKbps, itag: itag, visitorData: visitor)
        } catch is CancellationError {
            throw CancellationError()
        } catch where !Self.freshVisitorMayHelp(error) {
            throw error
        } catch {
            let fresh = try await innerTube.candidateVisitorData(replacing: visitor)
            let stream = try await resolveWithClients(videoId: videoId, maxKbps: maxKbps, itag: itag, visitorData: fresh)
            await innerTube.adoptVisitorData(fresh, replacing: visitor)
            return stream
        }
    }

    /// A fresh visitor ID can't fix no answer or a lasting refusal
    static func freshVisitorMayHelp(_ error: any Error) -> Bool {
        guard let error = error as? YTMError else { return true }
        return error.kind != .network && error.kind != .unavailable
    }

    private func resolveWithClients(
        videoId: String, maxKbps: Int?, itag: Int?, visitorData: String
    ) async throws -> ResolvedStream {
        let now = ContinuousClock.now
        let snapshot = Self.state.withLock { $0 }
        let clients = Self.clients(cut: snapshot.cutOffClients, failed: snapshot.failedClients, at: now)
        let tokens = TokenStreams(innerTube: innerTube, store: store)
        let tokenFirst = snapshot.tokenFirstSince.map { now - $0 < Self.demotedFor } ?? false
        let (open, later) = Self.split(clients, cut: snapshot.cutOffClients)
        return try await Self.inStages(
            open: open, later: later, tokenFirst: tokenFirst,
            asking: { clients in
                let (stream, failing) = try await Self.firstStream(of: clients, maxKbps: maxKbps, itag: itag) { client in
                    try await player(videoId: videoId, as: client, visitorData: visitorData)
                }
                if let failing, let played = stream.client {
                    Self.state.withLock { Self.record(&$0.failedClients, failing: failing, played: played, at: .now) }
                }
                return stream
            },
            token: { try await tokens.resolve(videoId: videoId, maxKbps: maxKbps, itag: itag, visitorData: visitorData) }
        )
    }

    /// Lesser and cut-off clients go after the token path, in the order `clients` gives, which has cut-off ones last
    static func split(_ clients: [ClientProfile], cut: [String]) -> (open: [ClientProfile], later: [ClientProfile]) {
        let later = { (client: ClientProfile) in cut.contains(client.name) || ClientProfile.lesserStreamClients.contains(client) }
        return (clients.filter { !later($0) }, clients.filter(later))
    }

    /// Open clients, the token path, then `later` ones, lesser or cut off, which would cost quality or stall a megabyte in
    /// Even a refusal asks the token path, one client's word being too little, `tokenFirst` asks it before the open clients
    static func inStages(
        open: [ClientProfile], later: [ClientProfile], tokenFirst: Bool = false,
        asking: ([ClientProfile]) async throws -> ResolvedStream,
        token: () async throws -> ResolvedStream
    ) async throws -> ResolvedStream {
        var errors: [any Error] = []
        var tokenInternalFailure = false
        func askOpen() async throws -> ResolvedStream? {
            guard !open.isEmpty else { return nil }
            do {
                return try await asking(open)
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as YTMError where error.kind == .network {
                throw error
            } catch {
                errors.append(error)
                return nil
            }
        }
        if !tokenFirst, let stream = try await askOpen() { return stream }
        do {
            let stream = try await token()
            if !tokenFirst, !open.isEmpty { state.withLock { $0.tokenFirstSince = .now } }
            return stream
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Internal token or player-script failures never asked YouTube, so they don't overrule unanimous refusals
            if let ytm = error as? YTMError, ytm != .playerUnprepared {
                errors.append(ytm)
            } else {
                tokenInternalFailure = true
            }
            Logger.streams.info("Token path failed, \(reason(error), privacy: .public)")
        }
        if tokenFirst, let stream = try await askOpen() {
            state.withLock { $0.tokenFirstSince = nil }
            return stream
        }
        if !later.isEmpty {
            do {
                return try await asking(later)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                errors.append(error)
            }
        }
        if tokenInternalFailure, errors.allSatisfy({ ($0 as? YTMError)?.kind == .network }) {
            errors.append(noAudio)
        }
        throw failure(aboutTheSong(errors))
    }

    /// Why without the error itself, as a URLError's description carries its URL
    static func reason(_ error: any Error) -> String {
        switch error {
        case let error as URLError: "URLError \(error.code.rawValue)"
        case let error as YTMError: "\(error.kind)"
        case let error as BotGuardFailure: "\(error)"
        default: String(describing: type(of: error))
        }
    }

    /// How long the newest client asked may stay silent before the next is asked too
    static let hedgeAfter: Duration = .seconds(1)

    /// The first playable answer, the rest cancelled, the next client asked once the newest fails, refuses or stalls
    /// Errors keep client order, a failed or outrun request counts against its client, nil if the first played and none failed
    static func firstStream(
        of clients: [ClientProfile], maxKbps: Int?, itag: Int?, hedgeAfter: Duration = Self.hedgeAfter,
        ask: @escaping @Sendable (ClientProfile) async throws -> JSON
    ) async throws -> (ResolvedStream, failing: [String]?) {
        enum Event: Sendable {
            case answered(Int, Result<ResolvedStream, any Error>, requestFailed: Bool)
            case silent(Int)
        }
        // By client, nil until it fails or refuses
        var misses = [(error: any Error, requestFailed: Bool)?](repeating: nil, count: clients.count)
        return try await withThrowingTaskGroup(of: Event.self) { group in
            var asked = 0
            var answered = 0
            var askNext = true
            while true {
                if askNext, asked < clients.count {
                    let (index, client) = (asked, clients[asked])
                    group.addTask {
                        let json: JSON
                        do {
                            json = try await ask(client)
                        } catch {
                            return .answered(index, .failure(error), requestFailed: true)
                        }
                        return .answered(index, Result { try stream(in: json, from: client, maxKbps: maxKbps, itag: itag) }, requestFailed: false)
                    }
                    // The last client has none to hedge to
                    if index + 1 < clients.count {
                        group.addTask {
                            try? await Task.sleep(for: hedgeAfter)
                            return .silent(index)
                        }
                    }
                    asked += 1
                }
                guard answered < asked, let event = try await group.next() else { break }
                try Task.checkCancellation()
                switch event {
                case .silent(let index):
                    askNext = index == asked - 1
                case .answered(let winner, .success(let stream), _):
                    group.cancelAll()
                    // Unanswered before the winner means outrun
                    let failing = clients.indices.filter { misses[$0]?.requestFailed ?? ($0 < winner) }
                    return (stream, winner == 0 && failing.isEmpty ? nil : failing.map { clients[$0].name })
                case .answered(let index, .failure(let error), let requestFailed):
                    misses[index] = (error, requestFailed)
                    answered += 1
                    askNext = index == asked - 1
                }
            }
            throw failure(aboutTheSong(misses.compactMap { $0?.error }))
        }
    }

    /// An answer beats a failed connection, lasting only if every client refuses as one may play what another won't
    static func failure(_ errors: [any Error]) -> any Error {
        guard let chosen = errors.first(where: { ($0 as? YTMError)?.kind != .network }) ?? errors.first else { return noAudio }
        guard let refusal = chosen as? YTMError, refusal.kind == .unavailable,
              !errors.allSatisfy({ ($0 as? YTMError)?.kind == .unavailable }) else { return chosen }
        return YTMError(.unplayable, refusal.message)
    }

    /// Without any 400, which turns the client away and says nothing of the song, unless no other client answered
    static func aboutTheSong(_ errors: [any Error]) -> [any Error] {
        let rest = errors.filter { ($0 as? YTMError)?.status != 400 }
        return rest.contains { ($0 as? YTMError)?.kind != .network } ? rest : errors
    }

    func resolve(videoId: String, as client: ClientProfile) async throws -> ResolvedStream {
        try Self.stream(in: await player(videoId: videoId, as: client), from: client, maxKbps: nil, itag: nil)
    }

    private static func stream(in json: JSON, from client: ClientProfile, maxKbps: Int?, itag: Int?) throws -> ResolvedStream {
        var stream = try stream(in: json, userAgent: client.userAgent, maxKbps: maxKbps, itag: itag)
        stream.client = client.name
        return stream
    }

    /// Asked signed out, with `visitorData` or else the saved visitor ID
    func player(
        videoId: String, as client: ClientProfile, visitorData: String? = nil, fieldMask: String = PlayerResponse.plainFieldMask
    ) async throws -> JSON {
        // Not retried, because the next client is the retry, so a broken one costs a request rather than the song
        try await innerTube.post(
            "player",
            body: ["videoId": videoId, "contentCheckOk": true, "racyCheckOk": true],
            client: client,
            authenticated: false,
            visitorData: visitorData,
            retries: 0,
            fieldMask: fieldMask,
            locale: .english
        )
    }

    /// Fetches loudness alone without the format list, for local files missing ReplayGain tags
    func loudness(videoId: String) async throws -> Double? {
        let client = Self.clients(cut: [], failed: Self.state.withLock { $0.failedClients }).first ?? .visionOS
        let json = try await player(videoId: videoId, as: client, fieldMask: PlayerResponse.loudnessFieldMask)
        let audio = json["playerConfig", "audioConfig"]
        return audio["loudnessDb"].double.map { $0 + PlayerResponse.shift(in: audio) }
    }

    /// The best plain-URL stream, or with `itag`, that one. A client that answers with scrambled URLs only has none.
    static func stream(in json: JSON, userAgent: String, maxKbps: Int?, itag: Int? = nil) throws -> ResolvedStream {
        let response = try PlayerResponse(json: json)
        let chosen = if let itag {
            sameFormat(response.formats, itag: itag) { $0.url != nil }
        } else {
            bestAudio(response.formats, maxKbps: maxKbps, keep: { $0.url != nil })
        }
        guard let format = chosen,
              let url = format.url.flatMap(URL.init(string:)), HTTP.isStream(url)
        else { throw noAudio }
        return makeStream(format, url: url, userAgent: userAgent, response: response, isPremium: false)
    }

    static let noAudio = YTMError(.unplayable, String(localized: "YouTube offered no audio the app can play."))
    static let noVideo = YTMError(.unplayable, String(localized: "YouTube offered no video the app can play."))

    /// The music video's picture from the plain-URL clients, in the order audio asks them, cut-off ones last,
    /// each URL proved served before it is returned, with the token path behind them as for audio. Logged
    /// client by client so a real device can say which step refused.
    func resolveVideo(videoId: String, maxHeight: Int) async throws -> ResolvedVideo {
        let visitor = try await innerTube.visitorData()
        do {
            return try await resolveVideo(videoId: videoId, maxHeight: maxHeight, visitorData: visitor)
        } catch is CancellationError {
            throw CancellationError()
        } catch where !Self.freshVisitorMayHelp(error) {
            throw error
        } catch {
            let fresh = try await innerTube.candidateVisitorData(replacing: visitor)
            let video = try await resolveVideo(videoId: videoId, maxHeight: maxHeight, visitorData: fresh)
            await innerTube.adoptVisitorData(fresh, replacing: visitor)
            return video
        }
    }

    private func resolveVideo(videoId: String, maxHeight: Int, visitorData: String) async throws -> ResolvedVideo {
        let snapshot = Self.state.withLock { $0 }
        let clients = Self.clients(cut: snapshot.cutOffClients, failed: snapshot.failedClients)
        var errors: [any Error] = []
        // The first clients race: a slow or refused answer from the head of the queue must not hold the
        // picture up, as the MV button is pressed expecting it at once. The rest keep their order behind.
        let racing = Array(clients.prefix(3))
        if racing.count > 1 {
            let raced = await withTaskGroup(of: Result<ResolvedVideo, any Error>.self) { group in
                for client in racing {
                    group.addTask { [self] in
                        do {
                            return .success(try await video(videoId: videoId, as: client, maxHeight: maxHeight, visitorData: visitorData))
                        } catch {
                            return .failure(error)
                        }
                    }
                }
                var failures: [any Error] = []
                for await result in group {
                    switch result {
                    case .success(let video):
                        group.cancelAll()
                        return Result<ResolvedVideo, [any Error]>.success(video)
                    case .failure(let error):
                        failures.append(error)
                    }
                }
                return .failure(failures)
            }
            switch raced {
            case .success(let video):
                return video
            case .failure(let failures):
                if failures.contains(where: { $0 is CancellationError }) { throw CancellationError() }
                errors.append(contentsOf: failures)
            }
        }
        for client in clients.dropFirst(racing.count > 1 ? racing.count : 0) {
            try Task.checkCancellation()
            do {
                return try await video(videoId: videoId, as: client, maxHeight: maxHeight, visitorData: visitorData)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                errors.append(error)
            }
        }
        // Behind the plain clients, the token path the songs use: the web client signed out, its scrambled
        // URLs unscrambled and a PO token added, for videos no plain client is served.
        do {
            return try await tokenVideo(videoId: videoId, maxHeight: maxHeight, visitorData: visitorData)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Logger.streams.warning("Music video via token path failed: \(Self.reason(error), privacy: .public)")
            errors.append(error)
        }
        throw Self.failure(Self.aboutTheSong(errors))
    }

    /// One client's picture, its heights proved served in parallel and the tallest served one taken, as a
    /// plain URL googlevideo refuses is no answer and proving them one by one costs a round trip each.
    private func video(videoId: String, as client: ClientProfile, maxHeight: Int, visitorData: String) async throws -> ResolvedVideo {
        do {
            let json = try await player(videoId: videoId, as: client, visitorData: visitorData)
            let response = try PlayerResponse(json: json)
            let candidates = videoCandidates(response.videoFormats, maxHeight: maxHeight).compactMap { format -> ResolvedVideo? in
                guard let url = format.url.flatMap(URL.init(string:)), HTTP.isStream(url) else { return nil }
                return Self.video(format, url: url, userAgent: client.userAgent, client: client.name)
            }
            if let video = await Self.firstServed(candidates) {
                Logger.streams.info(
                    "Music video \(videoId, privacy: .private) via \(client.name, privacy: .public): itag \(video.itag) \(video.width)x\(video.height)"
                )
                return video
            }
            Logger.streams.warning(
                "Music video answer from \(client.name, privacy: .public) held \(response.videoFormats.count) playable pictures, none served"
            )
            throw Self.noVideo
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Logger.streams.warning(
                "Music video via \(client.name, privacy: .public) failed: \(Self.reason(error), privacy: .public)"
            )
            throw error
        }
    }

    /// The first candidate googlevideo actually serves, proved all at once in candidate order.
    private static func firstServed(_ candidates: [ResolvedVideo]) async -> ResolvedVideo? {
        guard !candidates.isEmpty else { return nil }
        return await withTaskGroup(of: (Int, Bool).self) { group in
            for (index, candidate) in candidates.enumerated() {
                group.addTask { (index, await serves(candidate)) }
            }
            var served: [Int: Bool] = [:]
            for await (index, ok) in group {
                served[index] = ok
                // Settled once every candidate ahead of the first served one has answered.
                if let first = served.filter(\.value).keys.min(), (0..<first).allSatisfy({ served[$0] != nil }) {
                    group.cancelAll()
                    return candidates[first]
                }
            }
            return served.filter(\.value).keys.min().map { candidates[$0] }
        }
    }

    private func tokenVideo(videoId: String, maxHeight: Int, visitorData: String) async throws -> ResolvedVideo {
        try await POTokens.shared.available(for: videoId)
        async let token = POTokens.shared.token(for: videoId)
        let player = try await PlayerScripts.shared.player(store: store)
        let response = try PlayerResponse(json: await PremiumResolver(innerTube: innerTube, player: player).request(
            videoId: videoId, as: .webRemix, authenticated: false, visitorData: visitorData
        ))
        for format in videoCandidates(response.videoFormats, maxHeight: maxHeight, scrambled: true) {
            let unscrambled = try await PremiumResolver.unscramble(
                url: format.url, cipher: format.signatureCipher, with: player
            )
            let url = try TokenStreams.adding(try await token, to: unscrambled)
            let video = Self.video(format, url: url, userAgent: Browser.safari, client: TokenStreams.client)
            if await Self.serves(video) {
                Logger.streams.info(
                    "Music video \(videoId, privacy: .private) via token path: itag \(video.itag) \(video.width)x\(video.height)"
                )
                return video
            }
            Logger.streams.warning("Music video via token path itag \(format.itag) was refused by googlevideo")
        }
        throw noVideo
    }

    /// Whether googlevideo actually serves this picture, proved the way the player will ask for it.
    private static func serves(_ video: ResolvedVideo) async -> Bool {
        var request = URLRequest(url: video.url, timeoutInterval: 10)
        request.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
        for (field, value) in video.headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        guard let (body, response) = try? await HTTP.boundedData(
            for: request, session: HTTP.api, limit: 64 << 10, policy: .success
        ) else { return false }
        // A nil body is a 2xx answer longer than the limit, which still proves it serves.
        return (200..<300).contains(response.statusCode) && body?.isEmpty != true
    }

    private static func video(_ format: VideoFormat, url: URL, userAgent: String, client: String) -> ResolvedVideo {
        ResolvedVideo(
            url: url,
            headers: ["User-Agent": userAgent],
            itag: format.itag,
            width: format.width,
            height: format.height,
            fps: format.fps,
            bitrate: format.bitrate,
            duration: format.durationSeconds,
            client: client
        )
    }
}

extension Logger {
    /// How songs' streams were found and unlocked, for Console, never cookies or URLs
    static let streams = Logger(subsystem: "Lily", category: "Streams")
}

extension YTMusic {
    /// Loudness alone, without fetching stream formats, for local files missing ReplayGain tags
    @concurrent
    package func loudness(videoId: String) async throws -> Double? {
        try await StreamResolver(innerTube: innerTube, store: store).loudness(videoId: videoId)
    }

    /// The music video's picture at or under `maxHeight`, muted over the song's own audio. Throws when no plain
    /// client offers a video URL the app can play, which the caller shows rather than swallowing.
    @concurrent
    public func videoStream(videoId: String, maxHeight: Int) async throws -> ResolvedVideo {
        try await StreamResolver(innerTube: innerTube, store: store).resolveVideo(videoId: videoId, maxHeight: maxHeight)
    }
}
