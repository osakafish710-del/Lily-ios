import AudioToolbox
import Foundation

/// MPEG audio Layer III as an `.mp3` file holds it: frames of a stated length back to back, after any ID3v2 tag
/// `ID3Demuxer` has stepped over, with ID3v1 or APE tags after the last frame
final class MP3Demuxer: PacketSource {
    private(set) var format: SourceFormat?
    private(set) var packets = PacketIndex()
    private(set) var seekPoints: [SeekPoint] = []
    private(set) var trailingFrames: Int64 = 0
    /// The first frame's version, rate and channels, which every later frame must keep
    private var version: MP3.Version?
    private var sampleRate = 0
    private var channels = 0
    /// Bytes arrived but not yet used, from `bufferStart` in the file
    private var buffer: [UInt8] = []
    private var bufferStart: Int64
    private var state: State = .boundary
    /// The first frame is held whole, to read a Xing or VBRI header in it before it is listed or passed over
    private var firstFrame: [UInt8] = []
    private var checkedFirst = false

    private enum State {
        /// A frame header is expected at the front of the buffer
        case boundary
        /// A frame's bytes are passing, `remaining` of them still to come
        case body(header: MP3.FrameHeader, start: Int64, remaining: Int, first: Bool)
        /// Junk or damage is being scanned for a frame that the frame after it confirms
        case searching
        /// A tag after the last frame, so nothing after is read
        case trailed
    }

    /// `start` is where the frames begin: 0, past an ID3v2 tag, or a seek point's frame
    init(startingAt start: Int64 = 0) {
        bufferStart = start
    }

    func parse(_ bytes: UnsafeRawBufferPointer) throws {
        buffer.append(contentsOf: bytes)
        var index = 0
        loop: while true {
            switch state {
            case .trailed:
                index = buffer.count
                break loop
            case .body(let header, let start, let remaining, let first):
                let take = min(remaining, buffer.count - index)
                if first { firstFrame.append(contentsOf: buffer[index..<index + take]) }
                index += take
                guard take == remaining else {
                    state = .body(header: header, start: start, remaining: remaining - take, first: first)
                    break loop
                }
                state = .boundary
                try finish(header, at: start, first: first)
            case .boundary:
                let available = buffer.count - index
                switch Self.trailer(in: buffer[index...]) {
                case true:
                    state = .trailed
                    continue
                case nil:
                    break loop
                case false:
                    break
                }
                guard available >= 4 else { break loop }
                switch MP3.header(buffer, at: index) {
                case .frame(let header) where consistent(header):
                    if version == nil {
                        version = header.version
                        sampleRate = header.sampleRate
                        channels = header.channels
                    }
                    state = .body(
                        header: header, start: bufferStart + Int64(index), remaining: header.length,
                        first: !checkedFirst
                    )
                    checkedFirst = true
                // Layer I or II, or free format, where the frames were to start is a file this engine won't play
                case .unsupported where version == nil && packets.count == 0:
                    throw AudioFailure.unsupported
                default:
                    state = .searching
                    index += 1
                }
            case .searching:
                guard let found = search(from: index) else {
                    // Keep a trailing 0xFF, which the next piece may complete into a sync
                    index = buffer.last == 0xFF ? buffer.count - 1 : buffer.count
                    break loop
                }
                switch found {
                case .confirmed(let at):
                    index = at
                    state = .boundary
                case .waiting(let at):
                    index = at
                    break loop
                case .rejected(let at):
                    index = at + 1
                }
            }
        }
        buffer.removeFirst(index)
        bufferStart += Int64(index)
    }

    /// A frame body's bytes need not be read, only counted, once the first frame has been checked
    func skipPayload(upTo limit: Int64) -> Int64 {
        switch state {
        case .trailed where buffer.isEmpty:
            bufferStart += limit
            return limit
        case .body(let header, let start, let remaining, let first) where !first && buffer.isEmpty:
            let skipped = min(Int64(remaining), limit)
            bufferStart += skipped
            if skipped == Int64(remaining) {
                state = .boundary
                // Listing the frame cannot fail here: its size and frame count were checked with its header,
                // and a full index is damage the next parse would have thrown on anyway
                try? finish(header, at: start, first: false)
            } else {
                state = .body(header: header, start: start, remaining: remaining - Int(skipped), first: false)
            }
            return skipped
        default:
            return 0
        }
    }

    func resumed(at point: SeekPoint) -> any PacketSource {
        let source = MP3Demuxer(startingAt: point.offset)
        source.format = format
        source.trailingFrames = trailingFrames
        source.version = version
        source.sampleRate = sampleRate
        source.channels = channels
        source.checkedFirst = true
        source.packets = PacketIndex(firstFrame: point.frame)
        return source
    }

    private func consistent(_ header: MP3.FrameHeader) -> Bool {
        version == nil || (header.version == version && header.sampleRate == sampleRate && header.channels == channels)
    }

    private enum Search {
        case confirmed(Int)
        /// A candidate whose confirming frame has not arrived whole
        case waiting(Int)
        case rejected(Int)
    }

    /// The next sync in the buffer from `index`, confirmed by a consistent frame or a tag right after it,
    /// as a sync alone turns up in junk and in tag pictures often enough
    private func search(from index: Int) -> Search? {
        var at = index
        while at + 1 < buffer.count {
            guard buffer[at] == 0xFF, buffer[at + 1] & 0xE0 == 0xE0 else {
                at += 1
                continue
            }
            guard at + 4 <= buffer.count else { return .waiting(at) }
            guard case .frame(let header) = MP3.header(buffer, at: at), consistent(header) else {
                return .rejected(at)
            }
            let next = at + header.length
            guard next + 4 <= buffer.count else { return .waiting(at) }
            switch Self.trailer(in: buffer[next...]) {
            case true: return .confirmed(at)
            case nil: return .waiting(at)
            case false: break
            }
            if case .frame(let following) = MP3.header(buffer, at: next),
               following.version == header.version, following.sampleRate == header.sampleRate,
               following.channels == header.channels {
                return .confirmed(at)
            }
            return .rejected(at)
        }
        return nil
    }

    /// Whether the buffer's front is a tag that follows the last frame, nil when more bytes could still tell.
    /// A lone frame's sync is never one of these, as they start with letters.
    private static let signatures = ["TAG", "ID3", "APETAGEX", "LYRICSBEGIN", "LYRICS200"].map { Array($0.utf8) }

    private static func trailer(in bytes: ArraySlice<UInt8>) -> Bool? {
        for name in signatures {
            if bytes.count >= name.count {
                if Array(bytes.prefix(name.count)) == name { return true }
            } else if name.starts(with: bytes) {
                return nil
            }
        }
        return false
    }

    /// Lists a frame whole in hand, or passes over a Xing or VBRI frame and takes the gapless trim from it.
    /// The format is set only here, so a decoder made from it has the trim already.
    private func finish(_ header: MP3.FrameHeader, at start: Int64, first: Bool) throws {
        if first {
            let gapless = MP3.gapless(in: firstFrame, header: header)
            firstFrame = []
            if format == nil {
                format = SourceFormat(
                    description: AudioStreamBasicDescription(
                        mSampleRate: Double(header.sampleRate), mFormatID: kAudioFormatMPEGLayer3, mFormatFlags: 0,
                        mBytesPerPacket: 0, mFramesPerPacket: UInt32(header.samples), mBytesPerFrame: 0,
                        mChannelsPerFrame: UInt32(header.channels), mBitsPerChannel: 0, mReserved: 0
                    ),
                    leadingFrames: gapless?.leading ?? 0,
                    duration: gapless?.seconds(rate: header.sampleRate, samples: header.samples)
                )
            }
            if let gapless {
                trailingFrames = gapless.trailing
                return
            }
        }
        let before = packets.frames
        try packets.append(offset: start, size: header.length, frames: header.samples)
        // A point every five seconds or so, the first packet's first, as the engine expects of an index
        if packets.count == 1 || packets.count % 192 == 0 {
            seekPoints.appendSeekPoint(frame: packets.firstFrame + before, offset: start)
        }
    }
}

/// A file led by an ID3v2 tag, which a FLAC file may carry as well as an MP3, so what follows the tag
/// decides the demuxer. Tags may be stacked.
final class ID3Demuxer: PacketSource {
    private var inner: (any PacketSource)?
    /// The tag header being gathered, or the bytes after a tag that decide, from `bufferStart`
    private var buffer: [UInt8] = []
    private var bufferStart: Int64 = 0
    /// Tag body and footer bytes still to step over, while the buffer is empty
    private var skipping: Int64 = 0

    var format: SourceFormat? { inner?.format }
    var packets: PacketIndex { inner?.packets ?? PacketIndex() }
    var seekPoints: [SeekPoint] { inner?.seekPoints ?? [] }
    var trailingFrames: Int64 { inner?.trailingFrames ?? 0 }

    func parse(_ bytes: UnsafeRawBufferPointer) throws {
        if let inner {
            try inner.parse(bytes)
            return
        }
        buffer.append(contentsOf: bytes)
        while inner == nil {
            if skipping > 0 {
                let take = min(skipping, Int64(buffer.count))
                buffer.removeFirst(Int(take))
                bufferStart += take
                skipping -= take
                if skipping > 0 { return }
                continue
            }
            // Ten bytes tell another tag header from the audio, which is never shorter
            guard buffer.count >= 10 else { return }
            guard buffer.starts(with: Array("ID3".utf8)) else { break }
            let size = buffer[6..<10].reduce(Int64(0)) { $0 << 7 | Int64($1 & 0x7F) }
            skipping = size + (buffer[5] & 0x10 == 0 ? 0 : 10)
            buffer.removeFirst(10)
            bufferStart += 10
        }
        let decided: any PacketSource = buffer.starts(with: Array("fLaC".utf8))
            ? FLACDemuxer(markerAt: bufferStart) : MP3Demuxer(startingAt: bufferStart)
        inner = decided
        let held = buffer
        buffer = []
        try held.withUnsafeBytes { try decided.parse($0) }
    }

    func skipPayload(upTo limit: Int64) -> Int64 {
        if let inner { return inner.skipPayload(upTo: limit) }
        let skipped = min(skipping, limit)
        skipping -= skipped
        bufferStart += skipped
        return skipped
    }

    func resumed(at point: SeekPoint) -> any PacketSource {
        inner?.resumed(at: point) ?? self
    }
}

/// MPEG audio Layer III's frame header and the Xing header a first frame may carry instead of sound
enum MP3 {
    enum Version {
        case mpeg1, mpeg2, mpeg25
    }

    struct FrameHeader {
        let version: Version
        let bitrate: Int
        let sampleRate: Int
        let channels: Int
        /// The whole frame's bytes, header included
        let length: Int
        /// Codec frames in the frame
        var samples: Int { version == .mpeg1 ? 1_152 : 576 }
    }

    enum Header {
        case frame(FrameHeader)
        /// Layer I or II, or Layer III at a free bitrate whose frame length nothing states
        case unsupported
        case invalid
    }

    /// Layer III bitrates in kbps by index, MPEG 1's then MPEG 2 and 2.5's
    private static let bitrates = [
        [32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320],
        [8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
    ]
    private static let rates: [Version: [Int]] = [
        .mpeg1: [44_100, 48_000, 32_000],
        .mpeg2: [22_050, 24_000, 16_000],
        .mpeg25: [11_025, 12_000, 8_000],
    ]

    /// The header at `at` in `bytes`, which must hold four bytes there
    static func header(_ bytes: [UInt8], at: Int) -> Header {
        guard bytes[at] == 0xFF, bytes[at + 1] & 0xE0 == 0xE0 else { return .invalid }
        let version: Version
        switch bytes[at + 1] >> 3 & 0x3 {
        case 0: version = .mpeg25
        case 2: version = .mpeg2
        case 3: version = .mpeg1
        default: return .invalid
        }
        switch bytes[at + 1] >> 1 & 0x3 {
        case 1: break
        case 0: return .invalid
        default: return .unsupported
        }
        let bitrateIndex = Int(bytes[at + 2] >> 4)
        guard bitrateIndex != 15 else { return .invalid }
        guard bitrateIndex != 0 else { return .unsupported }
        let rateIndex = Int(bytes[at + 2] >> 2 & 0x3)
        guard rateIndex != 3, let rate = rates[version]?[rateIndex] else { return .invalid }
        let bitrate = bitrates[version == .mpeg1 ? 0 : 1][bitrateIndex - 1] * 1_000
        let padding = Int(bytes[at + 2] >> 1 & 0x1)
        let channels = bytes[at + 3] >> 6 == 3 ? 1 : 2
        // 144 or 72 is the frame's samples over eight, so the length is that much bitrate over the rate
        let coefficient = version == .mpeg1 ? 144 : 72
        let length = coefficient * bitrate / rate + padding
        guard length >= 24 else { return .invalid }
        return .frame(FrameHeader(version: version, bitrate: bitrate, sampleRate: rate, channels: channels, length: length))
    }

    /// The same, for a sniffed head of any bytes
    static func header(_ bytes: UnsafeRawBufferPointer) -> Header {
        guard bytes.count >= 4 else { return .invalid }
        return header(Array(bytes.prefix(4)), at: 0)
    }

    /// What a Xing, Info or VBRI first frame states: the trim at each end and the audio frames' count.
    /// Nil for a first frame that is sound.
    fileprivate struct Gapless {
        let leading: Int64
        let trailing: Int64
        let frames: Int?

        func seconds(rate: Int, samples: Int) -> Double? {
            frames.flatMap { SourceFormat.stated(Double(Int64($0) * Int64(samples) - leading - trailing) / Double(rate)) }
        }
    }

    /// The synthesis filterbank delays every frame's sound by this much past the encoder's own delay,
    /// which the LAME tag states, so the trim at the start is the two together and at the end the
    /// padding less it
    private static let decoderDelay: Int64 = 529

    fileprivate static func gapless(in frame: [UInt8], header: FrameHeader) -> Gapless? {
        // VBRI sits at a fixed offset, Xing after the side information and any CRC
        if frame.count >= 40, Array(frame[36..<40]) == Array("VBRI".utf8) {
            let frames = frame.count >= 54 ? Int(bigEndian: frame[50..<54]) : nil
            return Gapless(leading: 0, trailing: 0, frames: frames.flatMap { $0 > 0 ? $0 : nil })
        }
        let sideInfo = header.version == .mpeg1 ? (header.channels == 1 ? 17 : 32) : (header.channels == 1 ? 9 : 17)
        let crc = frame.count > 1 && frame[1] & 0x1 == 0 ? 2 : 0
        let at = 4 + crc + sideInfo
        guard frame.count >= at + 8 else { return nil }
        let name = Array(frame[at..<at + 4])
        guard name == Array("Xing".utf8) || name == Array("Info".utf8) else { return nil }
        let flags = Int(bigEndian: frame[at + 4..<at + 8]) ?? 0
        var offset = at + 8
        var frames: Int?
        if flags & 0x1 != 0 {
            frames = frame.count >= offset + 4 ? Int(bigEndian: frame[offset..<offset + 4]) : nil
            offset += 4
        }
        if flags & 0x2 != 0 { offset += 4 }
        if flags & 0x4 != 0 { offset += 100 }
        if flags & 0x8 != 0 { offset += 4 }
        // The LAME tag follows, whoever wrote it: Lavc writes one too. Its delay and padding are
        // twelve bits each, 21 bytes in. No tag leaves zeros there, which trim nothing.
        var leading: Int64 = 0
        var trailing: Int64 = 0
        if frame.count >= offset + 24 {
            let delay = Int64(frame[offset + 21]) << 4 | Int64(frame[offset + 22] >> 4)
            let padding = Int64(frame[offset + 22] & 0xF) << 8 | Int64(frame[offset + 23])
            if delay > 0 || padding > 0 {
                leading = delay + decoderDelay
                trailing = max(padding - decoderDelay, 0)
            }
        }
        return Gapless(leading: leading, trailing: trailing, frames: frames.flatMap { $0 > 0 ? $0 : nil })
    }
}

private extension Int {
    /// A big-endian count, nil past what an Int holds
    init?(bigEndian bytes: ArraySlice<UInt8>) {
        var value: UInt64 = 0
        for byte in bytes { value = value << 8 | UInt64(byte) }
        guard let exact = Int(exactly: value) else { return nil }
        self = exact
    }
}
