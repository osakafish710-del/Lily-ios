import Foundation

/// A music video's picture alone, resolved apart from the song's audio, which keeps playing through the usual
/// engine while a muted player shows this in step with it. Only plain URLs are taken, as for the free audio path:
/// whether the plain clients hand those out for video formats at all is unproven on a real answer, so a refusal
/// here is logged with its reason and surfaced to the user rather than leaving the MV button silent.
public struct ResolvedVideo: Hashable, Sendable {
    public var url: URL
    /// Headers the video request must send, as the client that asked.
    public var headers: [String: String]
    public var itag: Int
    public var width: Int
    public var height: Int
    public var fps: Int?
    /// In bits per second.
    public var bitrate: Int
    public var duration: Double?
    /// The plain-URL client it came from, if one.
    public var client: String?

    /// Width over height, for laying the picture out without stretching it.
    public var aspectRatio: Double {
        height > 0 ? Double(width) / Double(height) : 16.0 / 9.0
    }

    public init(
        url: URL, headers: [String: String], itag: Int, width: Int, height: Int,
        fps: Int?, bitrate: Int, duration: Double?, client: String? = nil
    ) {
        self.url = url
        self.headers = headers
        self.itag = itag
        self.width = width
        self.height = height
        self.fps = fps
        self.bitrate = bitrate
        self.duration = duration
        self.client = client
    }
}

/// One `video/…` entry of a player answer. AVPlayer plays H.264 in MP4 and nothing else YouTube offers here, so
/// VP9 and AV1 entries, and scrambled URLs, are dropped at the door.
struct VideoFormat: Sendable, Hashable {
    let itag: Int
    let url: String?
    /// In bits per second.
    let bitrate: Int
    let width: Int
    let height: Int
    let fps: Int?
    let durationSeconds: Double?

    init?(json: JSON) {
        guard let itag = json["itag"].int, let mime = json["mimeType"].string,
              mime.hasPrefix("video/mp4"), mime.contains("avc1"),
              let width = json["width"].int, let height = json["height"].int, width > 0, height > 0
        else { return nil }
        self.itag = itag
        url = json["url"].string
        bitrate = json["averageBitrate"].int ?? json["bitrate"].int ?? 0
        self.width = width
        self.height = height
        fps = json["fps"].int
        durationSeconds = json["approxDurationMs"].double.map { $0 / 1000 }
    }
}

/// The tallest picture at or under `maxHeight` (720p and 1080p are itags 136/298 and 137/299), the lightest of
/// that height so a 60 fps encode doesn't cost double the data for the same frame, else the shortest above the cap.
func bestVideo(_ formats: [VideoFormat], maxHeight: Int) -> VideoFormat? {
    let playable = formats.filter { $0.url != nil }
    let within = playable.filter { $0.height <= maxHeight }
    if let tallest = within.map(\.height).max() {
        return within.filter { $0.height == tallest }.min { ($0.bitrate, $0.itag) < ($1.bitrate, $1.itag) }
    }
    return playable.min { ($0.height, $0.bitrate, $0.itag) < ($1.height, $1.bitrate, $1.itag) }
}
