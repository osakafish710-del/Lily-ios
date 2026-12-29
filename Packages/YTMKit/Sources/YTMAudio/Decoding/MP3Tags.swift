import AudioToolbox
import Foundation

/// An `.mp3` file's length, tags and cover, from its ID3v2 tag and a scan of its frames
extension FileTags {
    /// Listed as playback lists it, so only a file the engine plays whole is taken. The scan reads every
    /// frame header, as nothing in an MP3 states the length but a Xing count some files lack.
    static func readMP3(_ file: TagFile) throws -> Read {
        var fields = ID3.fields(in: file)
        // An ID3v1 tag fills in what no ID3v2 tag said
        for (name, values) in ID3.v1Fields(in: file) where fields[name] == nil {
            fields[name] = values
        }
        let source = try file.demuxed()
        guard let format = source.format, format.description.mFormatID == kAudioFormatMPEGLayer3,
              source.packets.count > 0 else { throw AudioFailure.unsupported }
        let frames = source.packets.firstFrame + source.packets.frames - format.leadingFrames - source.trailingFrames
        guard frames > 0 else { throw AudioFailure.damaged }
        let seconds = Double(frames) / format.sampleRate
        guard seconds <= SourceFormat.longestSeconds else { throw AudioFailure.damaged }
        return (seconds, fields, kAudioFormatMPEGLayer3)
    }

    static func mp3Fields(_ file: TagFile, _ names: [String]) -> [String: [String]] {
        ID3.fields(in: file).filter { names.contains($0.key) }
    }

    static func mp3Picture(_ file: TagFile) -> Data? {
        ID3.picture(in: file)
    }
}

/// ID3v2 tags as taggers write them, versions 2.2 to 2.4, and the ID3v1 tag at a file's end.
/// Fields come out under FLAC's names, as an `.m4a` file's do.
private enum ID3 {
    /// A larger tag is read to here and its later frames passed over, as covers run to a few MB
    private static let longestTag = 16 << 20

    private struct Frame {
        let id: String
        let body: ArraySlice<UInt8>
    }

    /// TITLE, ARTIST, ALBUM, LYRICS and REPLAYGAIN_TRACK_GAIN, none without a tag that holds together
    static func fields(in file: FileTags.TagFile) -> [String: [String]] {
        var fields: [String: [String]] = [:]
        for frame in frames(in: file) {
            switch frame.id {
            case "TIT2", "TT2": keep(text(frame.body), as: "TITLE", in: &fields)
            case "TPE1", "TP1": keep(text(frame.body), as: "ARTIST", in: &fields)
            case "TALB", "TAL": keep(text(frame.body), as: "ALBUM", in: &fields)
            case "USLT", "ULT":
                if let lyrics = lyrics(frame.body) { FileTags.keep(lyrics, as: "LYRICS", in: &fields) }
            case "TXXX", "TXX":
                if let (name, value) = described(frame.body), name.uppercased() == "REPLAYGAIN_TRACK_GAIN" {
                    FileTags.keep(value, as: "REPLAYGAIN_TRACK_GAIN", in: &fields)
                }
            case "RVA2":
                if fields["REPLAYGAIN_TRACK_GAIN"] == nil, let gain = relativeVolume(frame.body) {
                    fields["REPLAYGAIN_TRACK_GAIN"] = ["\(gain)"]
                }
            default:
                break
            }
        }
        return fields
    }

    /// The front cover, else the first picture, nil without a JPEG or PNG one
    static func picture(in file: FileTags.TagFile) -> Data? {
        var first: Data?
        for frame in frames(in: file) where frame.id == "APIC" || frame.id == "PIC" {
            guard let (kind, image) = picture(frame) else { continue }
            if kind == 3 { return image }
            if first == nil { first = image }
        }
        return first
    }

    /// The last 128 bytes, when they are an ID3v1 tag
    static func v1Fields(in file: FileTags.TagFile) -> [String: [String]] {
        guard file.bytes >= 128, let read = try? file.read(at: file.bytes - 128, count: 128) else { return [:] }
        // A slice of the head cache keeps its indices, so the tag is copied to count from zero
        let tag = Array(read)
        guard tag.starts(with: Array("TAG".utf8)) else { return [:] }
        var fields: [String: [String]] = [:]
        let names = ["TITLE", "ARTIST", "ALBUM"]
        for (index, name) in names.enumerated() {
            let field = tag[(3 + index * 30)..<(33 + index * 30)]
            let text = decode(Array(field.prefix { $0 != 0 }), encoding: 0)
            FileTags.keep(text, as: name, in: &fields)
        }
        return fields
    }

    /// The frames of the tag at the file's head, none when there is no tag or it doesn't hold together.
    /// The tag is read whole, to `longestTag`, as unsynchronisation makes its frames' offsets in the
    /// file mean nothing until it is undone.
    private static func frames(in file: FileTags.TagFile) -> [Frame] {
        guard let head = try? file.read(at: 0, count: 10), head.starts(with: Array("ID3".utf8)) else { return [] }
        let version = head[3]
        guard (2...4).contains(version) else { return [] }
        // A v2.2 tag flagged compressed holds nothing readable here
        guard version != 2 || head[5] & 0x40 == 0 else { return [] }
        let size = head[6..<10].reduce(0) { $0 << 7 | Int($1 & 0x7F) }
        let count = min(size, longestTag, Int(file.bytes) - 10)
        guard count > 0, let body = try? file.read(at: 10, count: count) else { return [] }
        var bytes = Array(body)
        if head[5] & 0x80 != 0 { bytes = deunsynchronised(bytes) }
        var offset = extendedHeader(in: bytes, version: version, flags: head[5])
        var frames: [Frame] = []
        let headerLength = version == 2 ? 6 : 10
        while offset + headerLength <= bytes.count {
            let idLength = version == 2 ? 3 : 4
            let id = bytes[offset..<offset + idLength]
            // Padding, or a frame ID no tagger writes, ends the frames
            guard id.allSatisfy({ (0x41...0x5A).contains($0) || (0x30...0x39).contains($0) }) else { break }
            let frameSize: Int
            var frameFlags: UInt8 = 0
            if version == 2 {
                frameSize = bytes[offset + 3..<offset + 6].reduce(0) { $0 << 8 | Int($1) }
            } else if version == 4 {
                frameSize = bytes[offset + 4..<offset + 8].reduce(0) { $0 << 7 | Int($1 & 0x7F) }
                frameFlags = bytes[offset + 9]
            } else {
                frameSize = bytes[offset + 4..<offset + 8].reduce(0) { $0 << 8 | Int($1) }
                frameFlags = bytes[offset + 9]
            }
            let start = offset + headerLength
            guard frameSize <= bytes.count - start else { break }
            var frameBody = Array(bytes[start..<start + frameSize])
            // Compressed or encrypted frames hold nothing readable here
            let unreadable = version == 3 ? frameFlags & 0xC0 != 0 : version == 4 && frameFlags & 0x0C != 0
            if !unreadable {
                // v2.4 may unsynchronise a frame on its own, flagged in its second flag byte,
                // and state its length ahead of the frame when flagged for that too
                if version == 4, frameFlags & 0x02 != 0 { frameBody = deunsynchronised(frameBody) }
                if version == 4, frameFlags & 0x01 != 0 { frameBody = Array(frameBody.dropFirst(4)) }
                frames.append(Frame(id: String(decoding: id, as: UTF8.self), body: frameBody[...]))
            }
            offset = start + frameSize
            if frames.count >= FileTags.maxComments { break }
        }
        return frames
    }

    /// Where the frames start, past an extended header when the tag flags one
    private static func extendedHeader(in bytes: [UInt8], version: UInt8, flags: UInt8) -> Int {
        guard flags & 0x40 != 0, version >= 3, bytes.count >= 4 else { return 0 }
        if version == 4 {
            // Synchsafe, counting its own four bytes
            return min(bytes[0..<4].reduce(0) { $0 << 7 | Int($1 & 0x7F) }, bytes.count)
        }
        // Counted from after its own four bytes, six or ten of them
        return min(4 + bytes[0..<4].reduce(0) { $0 << 8 | Int($1) }, bytes.count)
    }

    /// 0xFF 0x00 stands for a lone 0xFF, so no false frame sync lies in a tag
    private static func deunsynchronised(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            out.append(bytes[index])
            index += bytes[index] == 0xFF && index + 1 < bytes.count && bytes[index + 1] == 0 ? 2 : 1
        }
        return out
    }

    private static func keep(_ values: [String], as name: String, in fields: inout [String: [String]]) {
        for value in values { FileTags.keep(value, as: name, in: &fields) }
    }

    /// A text frame's values, several split on NUL as v2.4 writes them
    private static func text(_ body: ArraySlice<UInt8>) -> [String] {
        guard let encoding = body.first else { return [] }
        return decode(Array(body.dropFirst()), encoding: encoding)
            .split(separator: "\0", omittingEmptySubsequences: true)
            .map { String($0) }
    }

    /// A frame of a description then text: TXXX's name and value
    private static func described(_ body: ArraySlice<UInt8>) -> (name: String, value: String)? {
        guard let encoding = body.first,
              let (description, rest) = terminated(Array(body.dropFirst()), encoding: encoding) else { return nil }
        let value = decode(rest, encoding: encoding)
            .split(separator: "\0", omittingEmptySubsequences: true)
            .first.map { String($0) } ?? ""
        return (description, value)
    }

    /// USLT's text, past its language and description
    private static func lyrics(_ body: ArraySlice<UInt8>) -> String? {
        guard body.count > 4, let encoding = body.first,
              let (_, rest) = terminated(Array(body.dropFirst(4)), encoding: encoding) else { return nil }
        let text = decode(rest, encoding: encoding).trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
        return text.isEmpty ? nil : text
    }

    /// RVA2's master volume adjustment in dB, as ReplayGain writes it
    private static func relativeVolume(_ body: ArraySlice<UInt8>) -> Double? {
        let bytes = Array(body)
        guard let end = bytes.firstIndex(of: 0) else { return nil }
        var offset = end + 1
        while offset + 4 <= bytes.count {
            let channel = bytes[offset]
            let adjustment = Double(Int16(bitPattern: UInt16(bytes[offset + 1]) << 8 | UInt16(bytes[offset + 2]))) / 512
            let peakBytes = (Int(bytes[offset + 3]) + 7) / 8
            if channel == 1, (-30.0...30.0).contains(adjustment) { return adjustment }
            offset += 4 + peakBytes
        }
        return nil
    }

    /// An APIC or PIC frame's picture kind and image, nil for any other image or one over the cover limit
    private static func picture(_ frame: Frame) -> (kind: UInt8, image: Data)? {
        let bytes = Array(frame.body)
        guard let encoding = bytes.first else { return nil }
        let offset: Int
        if frame.id == "PIC" {
            // A three-letter format name stands where APIC states a MIME type
            guard bytes.count > 5 else { return nil }
            offset = 4
        } else {
            guard let mimeEnd = bytes.dropFirst().firstIndex(of: 0) else { return nil }
            offset = mimeEnd + 1
        }
        guard offset < bytes.count else { return nil }
        let kind = bytes[offset]
        guard let (_, image) = terminated(Array(bytes.dropFirst(offset + 1)), encoding: encoding),
              (4...Int(FileTags.largestPicture)).contains(image.count), FileTags.isImage(image) else { return nil }
        return (kind, Data(image))
    }

    /// The text up to its terminator, one byte or an aligned pair by encoding, and what follows it
    private static func terminated(_ bytes: [UInt8], encoding: UInt8) -> (text: String, rest: [UInt8])? {
        if encoding == 1 || encoding == 2 {
            var index = 0
            while index + 1 < bytes.count {
                if bytes[index] == 0, bytes[index + 1] == 0 {
                    return (decode(Array(bytes[..<index]), encoding: encoding), Array(bytes.dropFirst(index + 2)))
                }
                index += 2
            }
            return nil
        }
        guard let end = bytes.firstIndex(of: 0) else { return nil }
        return (decode(Array(bytes[..<end]), encoding: encoding), Array(bytes.dropFirst(end + 1)))
    }

    /// ID3's four text encodings: ISO-8859-1, UTF-16 with a byte order mark, UTF-16BE and UTF-8
    private static func decode(_ bytes: [UInt8], encoding: UInt8) -> String {
        switch encoding {
        case 1, 2:
            var units: [UInt16] = []
            var index = 0
            var littleEndian = false
            if encoding == 1, bytes.count >= 2 {
                if bytes[0] == 0xFF, bytes[1] == 0xFE {
                    littleEndian = true
                    index = 2
                } else if bytes[0] == 0xFE, bytes[1] == 0xFF {
                    index = 2
                }
            }
            while index + 1 < bytes.count {
                let pair = littleEndian
                    ? UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
                    : UInt16(bytes[index]) << 8 | UInt16(bytes[index + 1])
                units.append(pair)
                index += 2
            }
            return String(decoding: units, as: UTF16.self)
        case 3:
            return String(decoding: bytes, as: UTF8.self)
        default:
            return String(bytes.map { Character(UnicodeScalar($0)) })
        }
    }
}
