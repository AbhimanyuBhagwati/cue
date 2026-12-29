import Foundation
import ImageIO

/// Tags, covers and shapes, on files made by ffmpeg and flac, and on real ones when a folder is given in CUE_REAL.
func filesPart(_ place: URL) {
    func run(_ tool: String, _ args: [String]) { let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.standardError = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; try! p.run(); p.waitUntilExit() }
    let ff = "/opt/homebrew/bin/ffmpeg", covers = Covers(place.appendingPathComponent("covers"))
    func at(_ n: String) -> URL { place.appendingPathComponent(n) }
    run(ff, ["-y", "-f", "lavfi", "-i", "sine=440:d=2:r=44100", "-ac", "2", at("s.wav").path])
    run(ff, ["-y", "-f", "lavfi", "-i", "color=0xE03C28:s=600x600:d=1", "-frames:v", "1", at("red.jpg").path])
    let words = ["title=Übung für Дождь 雨", "artist=Ana Ñ", "album_artist=Various", "album=Tést \"Album\"", "track=3/12", "disc=2/2", "date=2014-02-18", "genre=Jazz"].flatMap { ["-metadata", $0] }
    let withCover = ["-i", at("s.wav").path, "-i", at("red.jpg").path, "-map", "0", "-map", "1", "-disposition:v", "attached_pic", "-c:v", "copy"]
    let cases: [(String, [String], String)] = [
        ("t.flac", withCover + ["-sample_fmt", "s32", "-bits_per_raw_sample", "24"], "FLAC"), ("v3.mp3", withCover + ["-id3v2_version", "3"], "MP3"), ("v4.mp3", withCover + ["-id3v2_version", "4"], "MP3"),
        ("a.m4a", withCover + ["-c:a", "aac"], "AAC"), ("l.m4a", withCover + ["-c:a", "alac"], "ALAC"), ("o.opus", ["-i", at("s.wav").path, "-c:a", "libopus"], "Opus"), ("i.aiff", ["-i", at("s.wav").path, "-write_id3v2", "1"], "AIFF"), ("w.wav", ["-i", at("s.wav").path], "WAV")]
    for (name, args, kind) in cases {
        run(ff, ["-y"] + args + words + [at(name).path])
        do {
            let s = try Song.read(at(name), path: name, covers: covers)
            check(s.title == "Übung für Дождь 雨" && s.artist == "Ana Ñ" && s.album == "Tést \"Album\"" && s.year == 2014, "\(name): \(s.title) / \(s.artist ?? "-") / \(s.album ?? "-") / \(s.year ?? 0)")
            check(s.track == 3 || name == "i.aiff", "\(name) track \(s.track ?? 0)")
            if !["w.wav", "i.aiff"].contains(name) { check(s.disc == 2 && s.albumArtist == "Various" && s.genre == "Jazz", "\(name) disc \(s.disc ?? 0), \(s.albumArtist ?? "-"), \(s.genre ?? "-")") }
            check(s.kind == kind && abs(s.seconds - 2) < 0.03, "\(name) is \(s.kind), \(s.seconds) s")
            if args.contains("attached_pic") { check(s.cover?.hasPrefix("drawn") == false && abs(s.tint.hue - 0.51) < 0.12 && s.tint.strength > 0.15, "\(name) cover \(s.cover ?? "-") \(s.tint)") } else { check(s.cover?.hasPrefix("drawn") == true, "\(name) gets a drawn cover") }
            if name == "t.flac" { check(s.format == "FLAC  24-bit  44.1 kHz", s.format) }
        } catch { check(false, "\(name) cannot be read: \(error)") }
    }
    // No tags at all: names of files and folders say something too.
    let dir = at("My Album"); try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    run(ff, ["-y", "-i", at("s.wav").path, "-map_metadata", "-1", dir.appendingPathComponent("07 - The_Song.mp3").path])
    try! FileManager.default.copyItem(at: at("red.jpg"), to: dir.appendingPathComponent("Folder.jpg"))
    let bare = try! Song.read(dir.appendingPathComponent("07 - The_Song.mp3"), path: "My Album/07 - The_Song.mp3", covers: covers)
    check(bare.title == "The Song" && bare.track == 7 && bare.album == "My Album" && bare.cover?.hasPrefix("drawn") == false, "\(bare.title) \(bare.track ?? 0) \(bare.album ?? "-") \(bare.cover ?? "-")")
    for (file, title, track) in [("1-03 Name", "Name", 3), ("99 Luftballons", "Luftballons", 99), ("7 Rings.", "Rings.", 7), ("Song 2", "Song 2", nil), ("1979", "1979", nil), ("12. A - B", "A - B", 12)] as [(String, String, Int?)] { let n = Song.Name(file); check(n.title == title && n.track == track, "\(file): \(n)") }
    run("/opt/homebrew/bin/metaflac", ["--add-replay-gain", at("t.flac").path])
    let gain = Tags(at("t.flac")).trackGain; check(gain != nil, "gain from the file")
    let w = Wave.listen(at("t.flac")) { _ in true }!
    check(w.done && w.bars.min()! > 200, "shape \(w.bars.min()!)")
    /// The same question put to ffmpeg.
    func ebur128(_ u: URL) -> Double {
        let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: ff); p.arguments = ["-nostats", "-i", u.path, "-map", "0:a", "-af", "ebur128=framelog=quiet", "-f", "null", "-"]; p.standardError = out; try! p.run()
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); p.waitUntilExit()
        return said.components(separatedBy: "I:").last.flatMap { Double($0.trimmingCharacters(in: .whitespaces).prefix { !$0.isWhitespace }) } ?? 0
    }
    let theirs = ebur128(at("t.flac")); check(abs(w.loudness - theirs) < 0.2, "loudness \(w.loudness) against \(theirs)")

    // Damage: cut at every kind of place, and noise written over the head. Nothing may crash; what is read must be text.
    var broken = 0
    for name in ["t.flac", "v3.mp3", "v4.mp3", "a.m4a", "o.opus", "i.aiff", "w.wav"] {
        let whole = try! Data(contentsOf: at(name))
        for k in 0..<120 {
            var d = k % 2 == 0 ? whole.prefix(Int.random(in: 0...min(whole.count, 9000))) : whole
            if k % 2 == 1 { d = Data(d); for _ in 0..<Int.random(in: 1...40) { d[Int.random(in: 0..<min(d.count, 4000))] = UInt8.random(in: 0...255) } }
            let u = at("broken-" + name); try! d.write(to: u); _ = Tags(u); broken += 1
        }
    }
    check(broken == 840, "damaged files")
    // Colours: letters on every ground stand out enough.
    var least = 99.0
    for h in stride(from: 0.0, to: 6.28, by: 0.1) { for c in [0.0, 0.05, 0.1, 0.2, 0.3] { for look in Look.allCases { for dark in [false, true] {
        let p = Palette.numbers(Tint(hue: h, strength: c), look: look, dark: dark)
        for (a, b) in [(p.ink, p.ground), (p.ink2, p.ground), (p.accent, p.ground), (p.onAccent, p.accent), (p.ink, p.raised), (p.ink2, p.raised)] { least = min(least, OK.contrast(a, b)) }
    } } } }
    check(least >= 4.5, "least contrast \(least)")
    print("  least contrast of any letters on any cover's colours, in every look: \(String(format: "%.2f", least)) to 1")

    if let real = ProcessInfo.processInfo.environment["CUE_REAL"] {
        for u in (try! FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: real), includingPropertiesForKeys: nil)).sorted(by: { $0.path < $1.path }) where Song.endings.contains(u.pathExtension.lowercased()) {
            let t0 = Date(), s = try! Song.read(u, path: u.lastPathComponent, covers: covers), t1 = Date()
            print("  \(s.title) | \(s.artistName) | \(s.album ?? "-") | \(s.track ?? 0) | \(s.year ?? 0) | \(s.format) | \(Int(s.seconds)) s | hue \(Int(s.tint.hue * 57)) \(String(format: "%.2f", s.tint.strength)) | \(Int(t1.timeIntervalSince(t0) * 1000)) ms")
            if s.seconds < 700 {
                let t2 = Date(), w = Wave.listen(u) { _ in true }!, took = Date().timeIntervalSince(t2), e = ebur128(u)
                check(abs(w.loudness - e) < 0.2, "loudness \(w.loudness) against \(e)")
                print("    loudness \(String(format: "%.1f", w.loudness)), ffmpeg says \(e); listened to \(Int(s.seconds)) s in \(String(format: "%.2f", took)) s")
            }
        }
    }
}
