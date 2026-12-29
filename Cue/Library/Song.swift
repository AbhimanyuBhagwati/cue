import AVFAudio
import Foundation

struct Song: Codable, Identifiable, Equatable {
    var id = UUID()
    var path: String               // inside the app's folder
    var size: Int
    var changed: Date
    var added = Date()

    var title: String
    var artist: String?
    var albumArtist: String?
    var album: String?
    var track, disc, year: Int?
    var genre: String?
    var compilation = false

    var seconds: Double
    var kind: String               // FLAC, MP3, AAC …
    var rate: Double
    var bits: Int?
    var channels: Int
    var gain: Double?              // from the file, dB against -18 LUFS

    var cover: String?
    var tint = Tint.none

    var artistName: String { artist ?? albumArtist ?? "Unknown artist" }
    /// One album, whatever way its songs are spelled. Songs without an album belong to none.
    var albumKey: String? {
        guard let album else { return nil }
        let who = compilation ? "" : albumArtist ?? artist ?? ""
        return (album + "\u{1}" + who).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// "FLAC 24-bit 96 kHz", "MP3 320 kbps"
    var format: String {
        let khz = rate.truncatingRemainder(dividingBy: 1000) == 0 ? "\(Int(rate / 1000))" : String(format: "%.1f", rate / 1000)
        if lossless { return kind + (bits.map { "  \($0)-bit" } ?? "") + "  \(khz) kHz" }
        return kind + (seconds > 0 ? "  \(Int((Double(size) * 8 / seconds / 1000).rounded())) kbps" : "")
    }
    var lossless: Bool { ["FLAC", "ALAC", "WAV", "AIFF"].contains(kind) }

    static let endings: Set<String> = ["mp3", "flac", "m4a", "m4b", "aac", "alac", "wav", "wave", "aif", "aiff", "aifc", "caf", "opus", "ogg", "oga", "mp2", "ac3"]
    static let pictures: Set<String> = ["jpg", "jpeg", "png", "webp"]

    /// Reads a file. Throws when it holds nothing that can be played.
    static func read(_ url: URL, path: String, covers: Covers) throws -> Song {
        let file = try AVAudioFile(forReading: url)
        let rate = file.fileFormat.sampleRate, length = Double(file.length)
        guard rate > 0, length > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let v = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let tags = Tags(url), described = file.fileFormat.streamDescription.pointee

        let kinds: [AudioFormatID: String] = [kAudioFormatFLAC: "FLAC", kAudioFormatMPEGLayer3: "MP3", kAudioFormatMPEG4AAC: "AAC", kAudioFormatMPEG4AAC_HE: "AAC", kAudioFormatMPEG4AAC_HE_V2: "AAC", kAudioFormatAppleLossless: "ALAC", kAudioFormatOpus: "Opus", kAudioFormatAC3: "AC-3"]
        let ending = url.pathExtension.lowercased()
        let kind = kinds[described.mFormatID] ?? (described.mFormatID == kAudioFormatLinearPCM ? (ending.hasPrefix("aif") ? "AIFF" : "WAV") : ending.uppercased())
        var bits = tags.bits
        if kind == "ALAC" { bits = [1: 16, 2: 20, 3: 24, 4: 32][described.mFormatFlags] }
        if kind == "WAV" || kind == "AIFF" { bits = Int(described.mBitsPerChannel) }

        let name = Name(url.deletingPathExtension().lastPathComponent), folder = (path as NSString).deletingLastPathComponent
        var s = Song(path: path, size: v.fileSize ?? 0, changed: v.contentModificationDate ?? .distantPast, title: tags.title ?? name.title, seconds: length / rate, kind: kind, rate: rate, bits: bits, channels: Int(file.fileFormat.channelCount))
        s.artist = tags.artist
        s.albumArtist = tags.albumArtist
        // A folder of songs without any tags is an album of that name.
        s.album = tags.album ?? (tags.title == nil && !folder.isEmpty ? (folder as NSString).lastPathComponent : nil)
        s.track = tags.track ?? (tags.title == nil ? name.track : nil)
        (s.disc, s.year, s.genre, s.compilation, s.gain) = (tags.disc, tags.year, tags.genre, tags.compilation, tags.trackGain)

        let picture = tags.cover ?? (folder.isEmpty ? nil : beside(url))
        if let c = picture.flatMap(covers.keep) ?? covers.draw(s.album ?? s.title) { (s.cover, s.tint) = (c.id, c.tint) }
        return s
    }

    /// "01 - Alap", "1-03 Name", "07. Name": the number in front is the track.
    struct Name {
        var title: String, track: Int?
        init(_ file: String) {
            let words = file.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
            title = words
            guard let m = words.wholeMatch(of: #/(?:\d{1,2}-)?(\d{1,3})(?:\s*[-.–]\s*|\s+)(\S.*)/#), let n = Int(m.1), n > 0 else { return }
            (title, track) = (String(m.2), n)
        }
    }

    /// cover.jpg, folder.png and the like, in the same folder as the song.
    private static func beside(_ url: URL) -> Data? {
        let all = (try? FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
        let pictures = all.filter { Self.pictures.contains($0.pathExtension.lowercased()) }
        func rank(_ u: URL) -> Int { let n = u.deletingPathExtension().lastPathComponent.lowercased(); return ["cover", "folder", "front", "album"].firstIndex { n.contains($0) } ?? 9 }
        guard let best = pictures.min(by: { (rank($0), $0.lastPathComponent) < (rank($1), $1.lastPathComponent) }), rank(best) < 9 || pictures.count == 1 else { return nil }
        return try? Data(contentsOf: best)
    }
}

/// The shape of a song and how loud it is, from listening to all of it once.
struct Wave: Codable, Equatable {
    static let count = 300
    var bars: [UInt8]              // 0 to 255
    var known: Int                 // so many bars are worked out
    var loudness = -100.0          // LUFS
    var peak = 1.0

    var done: Bool { known == bars.count }

    /// Listens to a song from start to end. `step` gets what is known so far, a few times a second, and can stop it with false.
    static func listen(_ url: URL, step: (Wave) -> Bool) -> Wave? {
        guard let reel = try? Reel(url, block: 16384), let meter = loudness_make(reel.rate) else { return nil }
        defer { loudness_free(meter) }
        let p = Pair(16384), per = max(1, Double(reel.length) / Double(count))
        var sums = [Double](repeating: 0, count: count), counts = sums, frame = 0, peak: Float = 0, told = Date()
        func shape(_ upTo: Int) -> [UInt8] {
            let level = sums.indices.map { counts[$0] > 0 ? sqrt(sums[$0] / counts[$0]) : 0 }, top = max(level.max() ?? 0, 0.0005)
            return level.enumerated().map { $0 < upTo ? UInt8(min(255, 255 * pow($1 / top, 0.8))) : 0 }
        }
        while true {
            let n = reel.read(p.l, p.r, 16384)
            if n == 0 { break }
            loudness_add(meter, p.l, p.r, UInt32(n))
            for i in stride(from: 0, to: n, by: 4) {
                let v = (p.l[i] + p.r[i]) / 2, bar = min(count - 1, Int(Double(frame + i) / per))
                sums[bar] += Double(v * v)
                counts[bar] += 1
                peak = max(peak, abs(p.l[i]), abs(p.r[i]))
            }
            frame += n
            if Date().timeIntervalSince(told) > 0.12 {
                told = Date()
                let k = min(count - 1, Int(Double(frame) / per))
                if !step(Wave(bars: shape(k), known: k)) { return nil }
            }
        }
        guard frame > 0 else { return nil }
        return Wave(bars: shape(count), known: count, loudness: loudness_result(meter), peak: Double(peak))
    }
}
