import Foundation

/// What a music file says about itself: FLAC and Ogg comments, ID3 in MP3 (and in WAV and AIFF), and the atoms of MP4.
struct Tags: Equatable {
    var title, artist, albumArtist, album, genre: String?
    var track, disc, year, bits: Int?
    var trackGain, albumGain: Double?       // dB, against -18 LUFS
    var compilation = false
    var cover: Data?

    init() {}

    init(_ url: URL) {
        guard let f = try? File(url) else { return }
        let head = f.read(0, 12)
        guard head.count == 12 else { return }
        var at = 0
        if head.prefix(3) == Data("ID3".utf8) { at = id3(f, at: 0) }
        let start = at == 0 ? head : f.read(at, 12)
        switch start.prefix(4) {
        case Data("fLaC".utf8): flac(f, at: at + 4)
        case Data("OggS".utf8): ogg(f)
        case Data("RIFF".utf8): chunks(f, big: false)
        case Data("FORM".utf8): chunks(f, big: true)
        default: if start.count > 8, start[4..<8] == Data("ftyp".utf8) { atoms(f, 0, f.size, path: []) }
        }
        if title == nil, artist == nil { old(f) }
    }

    /// A file read in small pieces from any place, never past its end.
    final class File {
        private let handle: FileHandle
        let size: Int
        init(_ url: URL) throws {
            handle = try FileHandle(forReadingFrom: url)
            size = Int(try handle.seekToEnd())
        }
        deinit { try? handle.close() }
        func read(_ at: Int, _ count: Int) -> Data {
            guard at >= 0, count > 0, at < size, (try? handle.seek(toOffset: UInt64(at))) != nil else { return Data() }
            return Data((try? handle.read(upToCount: min(count, size - at))) ?? Data())
        }
    }

    // MARK: FLAC and Ogg

    private mutating func flac(_ f: File, at start: Int) {
        var at = start, best = -1
        while true {
            let h = f.read(at, 4)
            guard h.count == 4 else { return }
            let kind = h[0] & 0x7f, size = Int(h[1]) << 16 | Int(h[2]) << 8 | Int(h[3])
            switch kind {
            case 0:
                let d = f.read(at + 4, 18)
                if d.count == 18 { bits = Int((d[12] & 1) << 4 | d[13] >> 4) + 1 }
            case 4: comments(f.read(at + 4, size))
            case 6 where size < 24_000_000:
                let d = f.read(at + 4, size)
                if let (type, picture) = Self.picture(d), (type == 3 ? 2 : type == 0 ? 1 : 0) > best { (best, cover) = (type == 3 ? 2 : type == 0 ? 1 : 0, picture) }
            default: break
            }
            at += 4 + size
            if h[0] & 0x80 != 0 { return }
        }
    }

    private static func picture(_ d: Data) -> (Int, Data)? {
        var r = Reader(d)
        guard let type = r.big(4), let mime = r.big(4), r.skip(mime), let words = r.big(4), r.skip(words), r.skip(16), let n = r.big(4), let p = r.take(n), !p.isEmpty else { return nil }
        return (type, p)
    }

    private mutating func comments(_ d: Data) {
        var r = Reader(d)
        guard let maker = r.little(4), r.skip(maker), let count = r.little(4) else { return }
        var all: [String: [String]] = [:]
        for _ in 0..<min(count, 4096) {
            guard let n = r.little(4), let line = r.take(n) else { break }
            guard let eq = line.firstIndex(of: UInt8(ascii: "=")) else { continue }
            let key = String(decoding: line[line.startIndex..<eq], as: UTF8.self).uppercased().replacingOccurrences(of: "_", with: " ")
            if key == "METADATA BLOCK PICTURE" {
                if cover == nil, let raw = Data(base64Encoded: line[line.index(after: eq)...], options: .ignoreUnknownCharacters) { cover = Self.picture(raw)?.1 }
                continue
            }
            let value = String(decoding: line[line.index(after: eq)...], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { all[key, default: []].append(value) }
        }
        func one(_ keys: String...) -> String? { keys.lazy.compactMap { all[$0]?.first }.first }
        title = one("TITLE") ?? title
        artist = all["ARTIST"].map { Self.unique($0) } ?? artist
        albumArtist = one("ALBUM ARTIST", "ALBUMARTIST") ?? albumArtist
        album = one("ALBUM") ?? album
        genre = one("GENRE") ?? genre
        track = Self.number(one("TRACKNUMBER", "TRACK")) ?? track
        disc = Self.number(one("DISCNUMBER", "DISC")) ?? disc
        year = Self.year(one("YEAR", "DATE", "ORIGINALDATE")) ?? year
        trackGain = Self.gain(one("REPLAYGAIN TRACK GAIN")) ?? trackGain
        albumGain = Self.gain(one("REPLAYGAIN ALBUM GAIN")) ?? albumGain
        compilation = one("COMPILATION") == "1"
    }

    private mutating func ogg(_ f: File) {
        let d = f.read(0, 4_000_000)
        var packet = Data(), number = 0, at = 0
        while at + 27 < d.count, d[at..<at + 4] == Data("OggS".utf8) {
            let n = Int(d[at + 26])
            guard at + 27 + n <= d.count else { return }
            var p = at + 27 + n
            for s in d[(at + 27)..<(at + 27 + n)] {
                guard p + Int(s) <= d.count else { return }
                if number == 1 { packet += d[p..<p + Int(s)] }
                p += Int(s)
                if s < 255 {
                    if number == 1 {
                        let skip = packet.starts(with: Data("OpusTags".utf8)) ? 8 : 7
                        return comments(Data(packet.dropFirst(skip)))
                    }
                    number += 1
                }
            }
            at = p
        }
    }

    // MARK: ID3

    /// Reads the tag at this place and says where it ends.
    @discardableResult private mutating func id3(_ f: File, at: Int) -> Int {
        let h = f.read(at, 10)
        guard h.count == 10, h.prefix(3) == Data("ID3".utf8), (2...4).contains(h[3]) else { return at }
        let version = h[3], size = Self.safe(h[6..<10]), end = at + 10 + size + (h[5] & 0x10 != 0 ? 10 : 0)
        guard size < 64_000_000 else { return end }
        var d = f.read(at + 10, size)
        if h[5] & 0x80 != 0, version < 4 { d = Self.joined(d) }
        var p = 0
        if h[5] & 0x40 != 0, version > 2, d.count > 4 { p = version == 4 ? Self.safe(d[0..<4]) : Self.big(d[0..<4]) + 4 }
        let idSize = version == 2 ? 3 : 4, headSize = version == 2 ? 6 : 10
        var best = -1
        while p + headSize < d.count, d[p] != 0 {
            let id = String(decoding: d[p..<p + idSize], as: UTF8.self)
            var n = version == 2 ? Self.big(d[(p + 3)..<(p + 6)]) : version == 3 ? Self.big(d[(p + 4)..<(p + 8)]) : Self.safe(d[(p + 4)..<(p + 8)])
            if version == 4 {
                // Some programs write plain numbers here. The right reading is the one after which another frame follows.
                let plain = Self.big(d[(p + 4)..<(p + 8)])
                if plain != n, !Self.frame(d, at: p + 10 + n), Self.frame(d, at: p + 10 + plain) { n = plain }
            }
            let flags = version == 2 ? 0 : Int(d[p + 9])
            p += headSize
            guard n > 0, p + n <= d.count else { break }
            var body = Data(d[p..<p + n])
            p += n
            if version == 4 {
                if flags & 0x0c != 0 { continue }           // compressed or encrypted
                if flags & 1 != 0 { body = Data(body.dropFirst(4)) }
                if flags & 2 != 0 { body = Self.joined(body) }
            } else if version == 3, flags & 0xc0 != 0 { continue }
            switch id {
            case "TIT2", "TT2": title = Self.text(body) ?? title
            case "TPE1", "TP1": artist = Self.text(body) ?? artist
            case "TPE2", "TP2": albumArtist = Self.text(body) ?? albumArtist
            case "TALB", "TAL": album = Self.text(body) ?? album
            case "TRCK", "TRK": track = Self.number(Self.text(body)) ?? track
            case "TPOS", "TPA": disc = Self.number(Self.text(body)) ?? disc
            case "TYER", "TYE", "TDRC", "TDRL": year = Self.year(Self.text(body)) ?? year
            case "TCON", "TCO": genre = Self.genre(Self.text(body)) ?? genre
            case "TCMP", "TCP": compilation = Self.text(body) == "1"
            case "TXXX", "TXX":
                let parts = Self.strings(body)
                if parts.count >= 2 {
                    if parts[0].lowercased() == "replaygain_track_gain" { trackGain = Self.gain(parts[1]) }
                    if parts[0].lowercased() == "replaygain_album_gain" { albumGain = Self.gain(parts[1]) }
                }
            case "APIC", "PIC":
                guard body.count > 6 else { break }
                let encoding = body[0]
                var q = 4
                if id == "APIC" { q = 1; while q < body.count, body[q] != 0 { q += 1 }; q += 1 }
                guard q < body.count else { break }
                let type = Int(body[q])
                q += 1
                if encoding == 1 || encoding == 2 { while q + 1 < body.count, body[q] != 0 || body[q + 1] != 0 { q += 2 }; q += 2 }
                else { while q < body.count, body[q] != 0 { q += 1 }; q += 1 }
                let rank = type == 3 ? 2 : type == 0 ? 1 : 0
                if q < body.count, rank > best { (best, cover) = (rank, Data(body[q...])) }
            default: break
            }
        }
        return end
    }

    /// The oldest kind of tag: the last 128 bytes.
    private mutating func old(_ f: File) {
        let d = f.read(f.size - 128, 128)
        guard d.count == 128, d.prefix(3) == Data("TAG".utf8) else { return }
        func part(_ r: Range<Int>) -> String? { Self.clean(Self.local(Data(d[r].prefix { $0 != 0 }))) }
        (title, artist, album, year) = (part(3..<33), part(33..<63), album ?? part(63..<93), year ?? Self.year(part(93..<97)))
        if track == nil, d[125] == 0, d[126] != 0 { track = Int(d[126]) }
    }

    // MARK: MP4, WAV and AIFF

    private mutating func atoms(_ f: File, _ from: Int, _ to: Int, path: [String]) {
        var at = from, count = 0
        while at + 8 <= to, count < 4096 {
            count += 1
            let h = f.read(at, 16)
            guard h.count >= 8 else { return }
            var size = Self.big(h[0..<4]), head = 8
            if size == 1, h.count == 16 { (size, head) = (Self.big(h[8..<16]), 16) }
            if size == 0 { size = to - at }
            guard size >= head, at + size <= to else { return }
            let name = String(decoding: h[4..<8].map { $0 == 0xa9 ? UInt8(ascii: "@") : $0 }, as: UTF8.self)
            let inside = path + [name]
            switch inside {
            case ["moov"], ["moov", "udta"], ["moov", "udta", "meta", "ilst"]: atoms(f, at + head, at + size, path: inside)
            case ["moov", "udta", "meta"]: atoms(f, at + head + 4, at + size, path: inside)
            default: if path == ["moov", "udta", "meta", "ilst"], size < 32_000_000 { entry(name, f.read(at + head, size - head)) }
            }
            at += size
        }
    }

    private mutating func entry(_ name: String, _ d: Data) {
        var p = 0, key = "", value = Data()
        while p + 8 <= d.count {
            let n = Self.big(d[p..<p + 4]), kind = String(decoding: d[(p + 4)..<(p + 8)], as: UTF8.self)
            guard n >= 8, p + n <= d.count else { break }
            if kind == "name", n > 12 { key = String(decoding: d[(p + 12)..<(p + n)], as: UTF8.self).lowercased() }
            if kind == "data", n > 16, value.isEmpty { value = Data(d[(p + 16)..<(p + n)]) }
            p += n
        }
        guard !value.isEmpty else { return }
        let words = Self.clean(String(decoding: value, as: UTF8.self))
        switch name {
        case "@nam": title = words
        case "@ART": artist = words
        case "aART": albumArtist = words
        case "@alb": album = words
        case "@gen": genre = words
        case "@day": year = Self.year(words)
        case "trkn": if value.count >= 4 { track = Self.positive(Self.big(value[2..<4])) }
        case "disk": if value.count >= 4 { disc = Self.positive(Self.big(value[2..<4])) }
        case "cpil": compilation = value.first == 1
        case "covr": cover = value
        case "----":
            if key == "replaygain_track_gain" { trackGain = Self.gain(words) }
            if key == "replaygain_album_gain" { albumGain = Self.gain(words) }
        default: break
        }
    }

    private mutating func chunks(_ f: File, big: Bool) {
        var at = 12
        while at + 8 <= f.size {
            let h = f.read(at, 8), n = big ? Self.big(h[4..<8]) : Self.big(Data(h[4..<8].reversed()))
            let name = String(decoding: h[0..<4], as: UTF8.self)
            switch name {
            case "ID3 ", "id3 ": id3(f, at: at + 8)
            case "fmt ": let d = f.read(at + 8, 16); if d.count == 16 { bits = Int(d[14]) | Int(d[15]) << 8 }
            case "COMM": let d = f.read(at + 8, 8); if d.count == 8 { bits = Int(d[6]) << 8 | Int(d[7]) }
            case "LIST":
                let d = f.read(at + 8, min(n, 65536))
                guard d.prefix(4) == Data("INFO".utf8) else { break }
                var p = 4
                while p + 8 <= d.count {
                    let m = Self.big(Data(d[(p + 4)..<(p + 8)].reversed()))
                    guard m > 0, p + 8 + m <= d.count else { break }
                    let words = Self.clean(Self.local(Data(d[(p + 8)..<(p + 8 + m)].prefix { $0 != 0 })))
                    switch String(decoding: d[p..<p + 4], as: UTF8.self) {
                    case "INAM": title = title ?? words
                    case "IART": artist = artist ?? words
                    case "IPRD": album = album ?? words
                    case "ICRD": year = year ?? Self.year(words)
                    case "IPRT", "ITRK": track = track ?? Self.number(words)
                    default: break
                    }
                    p += 8 + m + m % 2
                }
            default: break
            }
            at += 8 + n + n % 2
        }
    }

    // MARK: Small things

    private struct Reader {
        let d: Data
        var p = 0
        init(_ d: Data) { self.d = d }
        mutating func take(_ n: Int) -> Data? {
            guard n >= 0, p + n <= d.count else { return nil }
            defer { p += n }
            return Data(d[(d.startIndex + p)..<(d.startIndex + p + n)])
        }
        mutating func skip(_ n: Int) -> Bool { take(n) != nil }
        mutating func big(_ n: Int) -> Int? { take(n).map { Tags.big($0) } }
        mutating func little(_ n: Int) -> Int? { take(n).map { Tags.big(Data($0.reversed())) } }
    }
    private static func big(_ d: Data) -> Int { d.reduce(0) { ($0 & 0x7fff_ffff_ffff) << 8 | Int($1) } }
    private static func safe(_ d: Data) -> Int { d.reduce(0) { $0 << 7 | Int($1 & 0x7f) } }
    private static func joined(_ d: Data) -> Data {
        var out = Data(capacity: d.count), last: UInt8 = 0
        for b in d { if !(last == 0xff && b == 0) { out.append(b) }; last = b }
        return out
    }
    private static func frame(_ d: Data, at p: Int) -> Bool {
        if p == d.count { return true }
        guard p >= 0, p + 10 <= d.count else { return false }
        return d[p] == 0 || d[p..<p + 4].allSatisfy { (65...90).contains($0) || (48...57).contains($0) }
    }
    private static func strings(_ d: Data) -> [String] {
        guard let encoding = d.first else { return [] }
        let body = Data(d.dropFirst())
        switch encoding {
        case 1, 2:
            var little = encoding == 1, words: [UInt16] = [], out: [String] = []
            for i in stride(from: 0, to: body.count - 1, by: 2) {
                let w = little ? UInt16(body[i]) | UInt16(body[i + 1]) << 8 : UInt16(body[i]) << 8 | UInt16(body[i + 1])
                if w == 0xfeff { continue }
                if w == 0xfffe { little.toggle(); continue }
                if w == 0 { out.append(String(decoding: words, as: UTF16.self)); words = [] } else { words.append(w) }
            }
            return out + (words.isEmpty ? [] : [String(decoding: words, as: UTF16.self)])
        case 3: return body.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        default: return body.split(separator: 0, omittingEmptySubsequences: false).map { local(Data($0)) }
        }
    }
    private static func text(_ d: Data) -> String? { unique(strings(d)) }
    private static func unique(_ all: [String]) -> String? {
        var seen = Set<String>()
        return clean(all.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ", "))
    }
    /// Old tags say Latin and often are not: what is good UTF-8 with letters beyond ASCII is UTF-8.
    private static func local(_ d: Data) -> String {
        if d.contains(where: { $0 > 127 }), let s = String(data: d, encoding: .utf8) { return s }
        return String(data: d, encoding: .windowsCP1252) ?? String(data: d, encoding: .isoLatin1) ?? ""
    }
    private static func clean(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)), !t.isEmpty else { return nil }
        return t
    }
    private static func positive(_ n: Int) -> Int? { n > 0 ? n : nil }
    private static func number(_ s: String?) -> Int? { s.flatMap { Int($0.trimmingCharacters(in: .whitespaces).prefix { $0.isASCII && $0.isNumber }) }.flatMap(positive) }
    private static func year(_ s: String?) -> Int? {
        guard let s else { return nil }
        // "1987", "2014-02-18" and "18-02-2014" alike: the first four digits that stand together.
        for part in s.split(whereSeparator: { !$0.isASCII || !$0.isNumber }) where part.count == 4 || part.count == 8 { if let y = Int(part.prefix(4)), y > 1000, y < 2200 { return y } }
        return nil
    }
    private static func gain(_ s: String?) -> Double? {
        s.flatMap { Double($0.lowercased().replacingOccurrences(of: "db", with: "").trimmingCharacters(in: .whitespaces)) }.flatMap { abs($0) < 60 ? $0 : nil }
    }
    private static let genres = ["Blues", "Classic Rock", "Country", "Dance", "Disco", "Funk", "Grunge", "Hip-Hop", "Jazz", "Metal", "New Age", "Oldies", "Other", "Pop", "R&B", "Rap", "Reggae", "Rock", "Techno", "Industrial", "Alternative", "Ska", "Death Metal", "Pranks", "Soundtrack", "Euro-Techno", "Ambient", "Trip-Hop", "Vocal", "Jazz+Funk", "Fusion", "Trance", "Classical", "Instrumental", "Acid", "House", "Game", "Sound Clip", "Gospel", "Noise"]
    private static func genre(_ s: String?) -> String? {
        guard let s else { return nil }
        let digits = s.hasPrefix("(") ? s.dropFirst().prefix { $0.isNumber } : s.prefix { $0.isNumber }
        if let n = Int(digits), digits.count + (s.hasPrefix("(") ? 2 : 0) >= s.count { return genres.indices.contains(n) ? genres[n] : nil }
        if s.hasPrefix("("), let close = s.firstIndex(of: ")") { return clean(String(s[s.index(after: close)...])) ?? s }
        return s
    }
}
