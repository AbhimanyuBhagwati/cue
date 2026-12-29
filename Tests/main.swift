import AVFAudio
import Foundation

// Checks the parts that work without a screen: the queue, the joins between songs, the equalizer. Run it with Tests/run.sh.

var failed = 0, passed = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("  FAILED (line \(line)): \(what())") }
}
let place = URL(fileURLWithPath: CommandLine.arguments[1]), part = CommandLine.arguments.dropFirst(2).first
/// The parts do not depend on each other, so that Tests/run.sh can run them side by side.
func section(_ s: String) -> Bool { guard part == nil || part == s.components(separatedBy: CharacterSet(charactersIn: " :")).first else { return false }; print(s); return true }
setvbuf(stdout, nil, _IONBF, 0)

// MARK: The queue

if section("Queue") {
    let s = (0..<6).map { _ in UUID() }, x = UUID(), y = UUID()
    var q = PlayQueue()
    q.play(s, at: 1, source: "A")
    check(q.current?.song == s[1] && q.ahead.map(\.song) == Array(s[2...]), "starts in the middle")
    q.add([x]); q.add([y])
    check(q.ahead.map(\.song) == [x, y] + s[2...] && q.mine == 2, "what is added comes before the rest of the album, in the order it was added")
    let z = UUID(); q.playNext([z])
    check(q.ahead.first?.song == z && q.mine == 3, "play next comes first")
    q.advance(); check(q.current?.song == z && q.mine == 2, "advance takes from what was added")
    q.back(); check(q.current?.song == s[1] && q.ahead.first?.song == z && q.mine == 3, "back, and the one we came from is next again")
    q.jump(to: q.ahead[4].id)
    check(q.current?.song == s[3] && q.ahead.map(\.song) == [z, x, y, s[4], s[5]] && q.mine == 3, "a jump into the album leaves what was added")
    q.setShuffle(true); check(Set(q.ahead[3...].map(\.song)) == [s[4], s[5]] && q.ahead[..<3].map(\.song) == [z, x, y], "shuffle leaves what was added")
    q.setShuffle(false); check(q.ahead.map(\.song) == [z, x, y, s[4], s[5]], "order comes back")
    q.setMode(.all); q.clear(); check(q.ahead.map(\.song) == [s[3]], "cleared with repeat: only this one, again")
    q.setMode(.off); check(q.ahead.isEmpty, "and without repeat nothing")
    q.play(Array(s[0..<2]), at: 0, source: "B"); q.setMode(.all)
    check(q.ahead.map(\.song) == [s[1]], "one more to come"); q.advance()
    check(q.ahead.map(\.song) == [s[0], s[1]], "begins anew before the last is over")
    q.setMode(.off); check(q.ahead.isEmpty && q.current?.song == s[1], "repeat off takes the next round away")
    check(!q.advance(), "the end"); q.rewind(); check(q.current?.song == s[0] && q.ahead.map(\.song) == [s[1]], "back at the start")
    q.play(s, at: nil, source: "C", shuffle: true)
    check(Set([q.current!.song] + q.ahead.map(\.song)) == Set(s), "shuffle plays all of them")
    q.setMode(.one); check(q.plan(round: 3).map(\.round) == [3, 4, 5, 6] && Set(q.plan(round: 3).map(\.entry.id)).count == 1, "repeat one")

    // Ten thousand random deeds: nothing is ever doubled or lost from the count.
    for seed in 0..<400 {
        var q = PlayQueue(), songs = (0..<Int.random(in: 1...8)).map { _ in UUID() }
        q.play(songs, at: Int.random(in: 0..<songs.count), source: "R", shuffle: Bool.random())
        for step in 0..<60 {
            let deed = Int.random(in: 0..<13), was = q
            switch deed {
            case 0: q.advance()
            case 1: q.back()
            case 2: if let e = q.ahead.randomElement() { q.jump(to: e.id); check(q.current?.id == e.id, "jump \(seed) \(step)") }
            case 3: q.add([UUID()]); check(q.ahead.count == was.ahead.count + 1 || was.current == nil, "add")
            case 4: q.playNext([UUID(), UUID()])
            case 5: if let e = q.ahead.randomElement() { q.remove([e.id]); check(!q.ahead.contains { $0.id == e.id }, "remove") }
            case 6: q.setShuffle(Bool.random())
            case 7: q.setMode([.off, .all, .one].randomElement()!)
            case 8:
                var ids = q.ahead.map(\.id); ids.shuffle(); let n = Int.random(in: 0...ids.count)
                q.arrange(ids, mine: n); check(Array(q.ahead.map(\.id).prefix(ids.count)) == ids && (q.mine == n), "arrange \(seed) \(step)")
            case 9: songs = (0..<Int.random(in: 1...8)).map { _ in UUID() }; q.play(songs, at: nil, source: "S")
            case 10: if Int.random(in: 0..<6) == 0 { q.clear() }
            case 11: if q.ahead.isEmpty { q.rewind() }
            default: if let g = ([q.current] + q.ahead).compactMap({ $0?.song }).randomElement() { q.purge { $0 != g }; check(!([q.current] + q.ahead + q.past).contains { $0?.song == g }, "purge") }
            }
            let ids = q.ahead.map(\.id) + [q.current?.id].compactMap { $0 }
            check(Set(ids).count == ids.count, "doubled after deed \(deed), seed \(seed), step \(step)")
            check(q.mine >= 0 && q.mine <= q.ahead.count, "mine \(q.mine) of \(q.ahead.count) after \(deed)")
            check(q.current != nil || q.ahead.isEmpty, "something is ahead but nothing plays after \(deed)")
            if q.mode == .all, q.current != nil { check(!q.ahead.isEmpty, "a list that repeats has no end, after \(deed)") }
            let d = try! JSONEncoder().encode(q); check(try! JSONDecoder().decode(PlayQueue.self, from: d) == q, "kept")
        }
    }
}

// MARK: Songs to play with

struct Music { var l: [Float], r: [Float] }
/// Music without a repeat in it: every place is different from every other, so a frame too many or too few shows.
func music(_ n: Int, rate: Double, from: Int = 0, seed: Double = 1) -> Music {
    var m = Music(l: .init(repeating: 0, count: n), r: .init(repeating: 0, count: n))
    for i in 0..<n {
        let t = Double(from + i) / rate
        m.l[i] = Float(0.3 * sin(2 * .pi * (180 * seed * t + 7 * t * t)) + 0.1 * sin(2 * .pi * 1234.5 * seed * t))
        m.r[i] = Float(0.35 * sin(2 * .pi * (240 * seed * t + 5 * t * t)))
    }
    return m
}
func save(_ m: Music, _ name: String, rate: Double) -> URL {
    let u = place.appendingPathComponent(name), f = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
    try? FileManager.default.removeItem(at: u)
    let flac = name.hasSuffix("flac")
    let out = try! AVAudioFile(forWriting: u, settings: [AVFormatIDKey: flac ? kAudioFormatFLAC : kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 24, AVEncoderBitDepthHintKey: 24], commonFormat: .pcmFormatFloat32, interleaved: false)
    let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: UInt32(m.l.count))!
    b.frameLength = UInt32(m.l.count)
    b.floatChannelData![0].update(from: m.l, count: m.l.count)
    b.floatChannelData![1].update(from: m.r, count: m.r.count)
    try! out.write(from: b)
    return u
}
func item(_ u: URL, gain: Float = 1) -> Item { Item(key: .init(entry: UUID(), round: 0), url: u, gain: gain) }

/// Takes the sound out of a stream as the audio thread would, in uneven blocks.
func listen(_ s: Stream, frames: Int, block: Int = 1024, each: ((Int) -> Void)? = nil) -> Music {
    var out = Music(l: .init(repeating: 0, count: frames), r: .init(repeating: 0, count: frames)), at = 0
    var l = [Float](repeating: 0, count: 8192), r = l
    while at < frames {
        let n = min(block, frames - at)
        s.pulse()
        sound_render(s.sound, &l, &r, UInt32(n))
        for i in 0..<n { out.l[at + i] = l[i]; out.r[at + i] = r[i] }
        at += n
        each?(at)
    }
    return out
}
func worst(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>) -> Float { zip(a, b).reduce(0) { max($0, abs($1.0 - $1.1)) } }
/// The main thread's letters, delivered.
func deliver() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }

// MARK: Joins

if section("Joins") { for (fileRate, outRate) in [(48000.0, 48000.0), (44100, 48000), (96000, 48000), (44100, 44100), (48000, 44100)] {
    // One piece of music cut into three songs, the middle one very short.
    let cuts = [0, Int(fileRate * 3.137), Int(fileRate * 3.337), Int(fileRate * 6.5)]
    let whole = music(cuts[3], rate: fileRate)
    let urls = (0..<3).map { i in save(Music(l: Array(whole.l[cuts[i]..<cuts[i + 1]]), r: Array(whole.r[cuts[i]..<cuts[i + 1]])), "part\(i)-\(Int(fileRate)).flac", rate: fileRate) }
    let all = save(whole, "whole-\(Int(fileRate)).flac", rate: fileRate)
    var starts: [Item.Key] = [], ended = 0
    let s = Stream(rate: outRate), plan = urls.map { item($0) }
    s.onStart = { k, _ in starts.append(k) }; s.onEnd = { _ in ended += 1 }
    sound_play(s.sound, true, 0)
    s.start(plan, at: 0, blend: 0); s.wait()
    let n = Int(6.5 * outRate) + 4000, got = listen(s, frames: n)
    let one = Stream(rate: outRate)
    sound_play(one.sound, true, 0)
    one.start([item(all)], at: 0, blend: 0); one.wait()
    let want = listen(one, frames: n)
    deliver()
    let d = max(worst(got.l[0..<n], want.l[0..<n]), worst(got.r[0..<n], want.r[0..<n]))
    check(d < 1e-6, "\(Int(fileRate)) to \(Int(outRate)): three songs differ from the uncut one by \(d)")
    check(starts == plan.dropFirst().map(\.key) && ended == 1, "told of \(starts.count) starts and \(ended) ends")
    if fileRate == outRate { check(worst(want.l[600..<whole.l.count], whole.l[600...]) < 3e-7, "comes out as it is in the file, \(worst(want.l[600..<whole.l.count], whole.l[600...]))") }
    else {
        let ideal = music(Int(6.4 * outRate), rate: outRate)
        let e = worst(want.l[4000..<Int(6.4 * outRate)], ideal.l[4000...])
        check(e < 1e-4, "\(Int(fileRate)) to \(Int(outRate)): error of the conversion \(20 * log10(e)) dB")
        print("  \(Int(fileRate)) to \(Int(outRate)): conversion right to \(Int(20 * log10(e))) dB")
    }

    // From the middle: the same as from the start, at the same place.
    for at in [1.2345, 3.0, 4.75] {
        let m = Stream(rate: outRate); sound_play(m.sound, true, 0)
        m.start([item(all)], at: at, blend: 0); m.wait()
        let y = listen(m, frames: Int(outRate)), from = Int((at * outRate).rounded())
        let e = worst(y.l[500..<Int(outRate)], want.l[(from + 500)..<(from + Int(outRate))])
        check(e < (fileRate == outRate ? 1e-6 : 0.004), "from second \(at): differs by \(e)")
    }
    // Where we are
    let p = Stream(rate: outRate); sound_play(p.sound, true, 0); p.start(plan, at: 1, blend: 0); p.wait()
    _ = listen(p, frames: Int(outRate * 2)); check(p.place?.key == plan[0].key && abs(p.place!.seconds - 3) < 0.001, "place \(String(describing: p.place))")
    _ = listen(p, frames: Int(outRate * 0.5)); check(p.place?.key == plan[2].key && abs(p.place!.seconds - (3.5 - Double(cuts[2]) / fileRate)) < 0.001, "place in the third \(String(describing: p.place))")
} }

if section("Changes to the queue after the next song was decoded") { for (fileRate, outRate) in [(48000.0, 48000.0), (44100, 48000)] {
    let a = music(Int(fileRate * 4), rate: fileRate), b = music(Int(fileRate * 3), rate: fileRate, seed: 1.7), c = music(Int(fileRate * 3), rate: fileRate, seed: 2.3)
    let (ua, ub, uc) = (save(a, "a-\(Int(fileRate)).flac", rate: fileRate), save(b, "b-\(Int(fileRate)).flac", rate: fileRate), save(c, "c-\(Int(fileRate)).flac", rate: fileRate))
    let ia = item(ua), ib = item(ub), ic = item(uc)
    func whole(_ plan: [Item]) -> Music { let s = Stream(rate: outRate); sound_play(s.sound, true, 0); s.start(plan, at: 0, blend: 0); s.wait(); return listen(s, frames: Int(outRate * 6.9)) }
    let right = whole([ia, ic])
    // At the start everything up to second 8 is decoded: a, b and a part of c. Then b goes.
    for when in [0.5, 2, 3.5, 3.79] {
        let s = Stream(rate: outRate); sound_play(s.sound, true, 0); s.start([ia, ib, ic], at: 0, blend: 0); s.wait()
        var changed = false
        let got = listen(s, frames: Int(outRate * 6.9)) { at in if !changed, Double(at) > when * outRate { changed = true; s.update([ia, ic], blend: 0); s.wait() } }
        let e = worst(got.l[0..<got.l.count], right.l[0..<got.l.count])
        check(e < (fileRate == outRate ? 1e-6 : 0.004), "changed at \(when): differs by \(e)")
        check(s.place?.key == ic.key, "and c is heard")
    }
    // Taken away and put back, many times.
    let s = Stream(rate: outRate); sound_play(s.sound, true, 0); s.start([ia, ib], at: 0, blend: 0); s.wait()
    var k = 0
    let got = listen(s, frames: Int(outRate * 6.9)) { at in k += 1; if Double(at) < 3.7 * outRate { s.update(k % 2 == 0 ? [ia] : [ia, k % 3 == 0 ? ib : ic], blend: 0) } else if Double(at) < 3.8 * outRate { s.update([ia, ic], blend: 0) } }
    check(worst(got.l[0..<got.l.count], right.l[0..<got.l.count]) < (fileRate == outRate ? 1e-6 : 0.004), "changed again and again: \(worst(got.l[0..<got.l.count], right.l[0..<got.l.count]))")
    // The queue was at its end, and a song is added in its last seconds.
    let t = Stream(rate: outRate); sound_play(t.sound, true, 0); t.start([ia], at: 0, blend: 0); t.wait()
    var added = false
    let more = listen(t, frames: Int(outRate * 6.9)) { at in if !added, Double(at) > 3.4 * outRate { added = true; t.update([ia, ic], blend: 0) } }
    check(worst(more.l[0..<more.l.count], right.l[0..<more.l.count]) < (fileRate == outRate ? 1e-6 : 0.01), "added at the last moment: \(worst(more.l[0..<more.l.count], right.l[0..<more.l.count]))")
} }

if section("Songs of different rates, blends, broken files") {
    let a = save(music(48000 * 8, rate: 48000), "x48.flac", rate: 48000), b = save(music(44100 * 8, rate: 44100, seed: 2), "x44.flac", rate: 44100), c = save(music(96000 * 5, rate: 96000, seed: 3), "x96.flac", rate: 96000)
    let s = Stream(rate: 48000); sound_play(s.sound, true, 0)
    let p = [item(a), item(b), item(c)]
    s.start(p, at: 0, blend: 0); s.wait()
    let got = listen(s, frames: 48000 * 21 + 5000)
    check(worst(got.l[(48000 * 8)..<(48000 * 8 + 40000)], music(40000, rate: 48000, seed: 2).l[...]) < 0.02, "another rate begins on the frame")
    check(got.l[(48000 * 21 + 100)...].allSatisfy { $0 == 0 } && got.l[(48000 * 21 - 200)..<(48000 * 21)].contains { $0 != 0 }, "and all end on the frame")
    // A blend of 2 seconds: together 21 - 4 seconds, and never louder than one song and a bit.
    let f = Stream(rate: 48000); sound_play(f.sound, true, 0); f.start(p, at: 0, blend: 1.5); f.wait()
    let mixed = listen(f, frames: 48000 * 19)
    let end = mixed.l.lastIndex { $0 != 0 }!
    check(abs(end - 48000 * 18) < 100, "a blend makes it shorter by its length: ends at \(Double(end) / 48000)")
    check(worst(mixed.l[600..<(48000 * 6)], got.l[600..<(48000 * 6)]) < 1e-6, "before the blend nothing changes")
    check(worst(mixed.l[(48000 * 8 + 200)..<(48000 * 12)], got.l[(48000 * 9 + 24200)..<(48000 * 13 + 24000)]) < 0.02, "after it neither")
    func rms(_ x: ArraySlice<Float>) -> Float { sqrt(x.reduce(0) { $0 + $1 * $1 } / Float(x.count)) }
    let levels = stride(from: 48000 * 6, to: 48000 * 9, by: 4800).map { rms(mixed.l[$0..<($0 + 4800)]) }
    check(levels.min()! > levels.max()! * 0.7, "as loud in the middle of the blend as beside it: \(levels.min()!) to \(levels.max()!)")
    // The next song goes while the blend was decoded already
    let g = Stream(rate: 48000); sound_play(g.sound, true, 0); g.start(p, at: 4, blend: 1.5); g.wait()
    var changed = false
    let left = listen(g, frames: 48000 * 6) { at in if !changed, at > 48000 { changed = true; g.update([p[0]], blend: 1.5) } }
    check(worst(left.l[600..<(48000 * 4 - 10)], got.l[(48000 * 4 + 600)..<(48000 * 8 - 10)]) < 1e-6 && left.l[(48000 * 4 + 200)...].allSatisfy { $0 == 0 }, "without a next one it plays to its end")
    // Broken files are passed over.
    let bad = place.appendingPathComponent("bad.flac"), half = place.appendingPathComponent("half.flac")
    try! Data("no music".utf8).write(to: bad)
    let d = try! Data(contentsOf: a); try! d.prefix(d.count / 2).write(to: half)
    var failures: [Item.Key] = [], starts: [Item.Key] = []
    let q = [item(bad), item(a), item(bad), item(place.appendingPathComponent("gone.mp3")), item(half), item(c)]
    let h = Stream(rate: 48000); h.onFail = { k, _ in failures.append(k) }; h.onStart = { k, _ in starts.append(k) }; sound_play(h.sound, true, 0)
    h.start(q, at: 0, blend: 0); h.wait()
    let through = listen(h, frames: 48000 * 25)
    deliver()
    check(failures == [q[0].key, q[2].key, q[3].key], "told of \(failures.count) broken files")
    check(starts.last == q[5].key && through.l.contains { $0 != 0 }, "half a file does not stop the rest, starts \(starts.count)")
}

if section("Skips and stops") {
    let a = save(music(48000 * 20, rate: 48000), "long.flac", rate: 48000), b = save(music(48000 * 20, rate: 48000, seed: 2), "long2.flac", rate: 48000)
    let s = Stream(rate: 48000); sound_play(s.sound, true, 0.05); s.start([item(a)], at: 0, blend: 0); s.wait()
    func jump(_ m: Music) -> Float { (1..<m.l.count).reduce(0) { max($0, abs(m.l[$1] - m.l[$1 - 1])) } }
    let normal = jump(listen(s, frames: 48000)); let at = s.place!.seconds
    sound_play(s.sound, false, 0.08)
    var m = listen(s, frames: 9600); check(jump(m) <= normal * 1.01 && m.l.last == 0 && sound_silent(s.sound), "stops without a click: \(jump(m)) against \(normal)")
    check(s.place!.seconds - at < 0.085, "and stays where it is")
    sound_play(s.sound, true, 0.05); m = listen(s, frames: 9600); check(jump(m) <= normal * 1.01, "goes on without a click")
    // A skip, while a thread keeps taking sound as the engine does
    final class Box: @unchecked Sendable { var run = true, music = Music(l: [], r: []) }; let box = Box(); let gate = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        var l = [Float](repeating: 0, count: 512), r = l
        while box.run { sound_render(s.sound, &l, &r, 512); box.music.l += l; usleep(3000) }
        gate.signal()
    }
    sound_live(s.sound, true); usleep(100_000)
    let steps = max(jump(music(48000 * 20, rate: 48000)), jump(music(48000 * 20, rate: 48000, seed: 2)))
    for k in 0..<20 { s.start([item(k % 2 == 0 ? b : a)], at: Double(k), blend: 0); s.wait(); usleep(60_000) }
    box.run = false; gate.wait(); sound_live(s.sound, false)
    check(jump(box.music) < steps * 1.05, "twenty skips without a click: \(jump(box.music)) against \(steps)")
    let began = Date(); s.start([item(b)], at: 0, blend: 0); s.wait(); print("  a skip with the engine at rest takes \(Int(Date().timeIntervalSince(began) * 1000)) ms")
}

// MARK: The equalizer

if section("Equalizer") {
    /// What a tone of this frequency comes out as, in dB.
    func measured(_ tone: Tone, _ f: Double, rate: Double = 48000) -> Double {
        let s = sound_make(rate, 65536)!; defer { sound_free(s) }
        var shape = tone.shape(rate: rate); let level = Double(shape.level); shape.level = 0
        sound_shape(s, &shape); sound_play(s, true, 0)
        var phase = 0.0, inSum = 0.0, outSum = 0.0, l = [Float](repeating: 0, count: 512), r = l
        for k in 0..<180 {
            for i in 0..<512 { l[i] = Float(0.1 * sin(phase)); r[i] = l[i]; phase += 2 * .pi * f / rate }
            if k > 80 { inSum += l.reduce(0) { $0 + Double($1 * $1) } }
            sound_write(s, l, r, 512); sound_render(s, &l, &r, 512)
            if k > 80 { outSum += l.reduce(0) { $0 + Double($1 * $1) } }
        }
        _ = level
        return 10 * log10(outSum / inSum)
    }
    var biggest = 0.0, off = 0.0
    var tones = Preset.own.map { p in var t = Tone(); t.bands = p.bands; return t }
    for _ in 0..<12 { var t = Tone(); t.bands = (0..<10).map { _ in Float.random(in: -9...9) }; tones.append(t) }
    var six = Tone(); six.bands = .init(repeating: 6, count: 10); tones.append(six)
    var boom = Tone(); boom.bass = 1; tones.append(boom)
    for t in tones {
        for (i, f) in Tone.frequencies.enumerated() where i < 9 && t.bass == 0 { let m = measured(t, f); biggest = max(biggest, abs(m - Double(t.bands[i]))) }
        let filters = Tone.filters(for: t.bands, rate: 48000), somewhere = [45.0, 90, 180, 700, 3000, 11000]
        for (f, c) in zip(somewhere, Tone.curve(filters, bass: t.bassGain, at: somewhere, rate: 48000)) { off = max(off, abs(measured(t, f) - c)) }
        let peak = Tone.curve(filters, bass: t.bassGain, at: Tone.axis, rate: 48000).max()!
        check(peak + Double(t.shape(rate: 48000).level) < 0.001, "never above full level")
    }
    check(biggest < 0.35, "the sound goes through the points as drawn, but for \(biggest) dB")
    check(off < 0.2, "and between them as in the picture, but for \(off) dB")
    print("  measured against drawn: \(String(format: "%.2f", biggest)) dB at the points, \(String(format: "%.2f", off)) dB between them")

    // With everything at rest, not one bit changes; and moving a fader makes no crackle.
    let s = sound_make(48000, 65536)!; sound_play(s, true, 0); var shape = Tone().shape(rate: 48000); sound_shape(s, &shape)
    let x = music(48000, rate: 48000); var l = [Float](repeating: 0, count: 512), r = l, same = true, at = 0
    while at + 512 <= 48000 { sound_write(s, Array(x.l[at..<at + 512]), Array(x.r[at..<at + 512]), 512); sound_render(s, &l, &r, 512); if at > 1000 { same = same && l == Array(x.l[at..<at + 512]) && r == Array(x.r[at..<at + 512]) }; at += 512 }
    check(same, "bit for bit the same without effects")
    var t = Tone(), last: Float = 0, jump: Float = 0, phase = 0.0
    for k in 0..<600 {
        if k % 5 == 0 { t.bands[Int.random(in: 0..<10)] = Float.random(in: -12...12); t.width = Float.random(in: 0...2); t.bass = Float.random(in: 0...1); t.around = Float.random(in: 0...1); shape = t.shape(rate: 48000); sound_shape(s, &shape) }
        for i in 0..<512 { l[i] = Float(0.2 * sin(phase)); r[i] = l[i]; phase += 2 * .pi * 200 / 48000 }
        sound_write(s, l, r, 512); sound_render(s, &l, &r, 512)
        for v in l { jump = max(jump, abs(v - last)); last = v }
    }
    check(jump < 0.03, "no crackle while everything moves: largest step \(jump), of a plain tone \(0.2 * 2 * Float.pi * 200 / 48000)")
    // Around the head: both sides get their turn.
    t = Tone(); t.around = 1; shape = t.shape(rate: 48000); sound_shape(s, &shape); var left: [Float] = [], right: [Float] = []
    for _ in 0..<900 { for i in 0..<512 { l[i] = Float.random(in: -0.2...0.2); r[i] = l[i] }; sound_write(s, l, r, 512); sound_render(s, &l, &r, 512); left.append(l.reduce(0) { $0 + $1 * $1 }); right.append(r.reduce(0) { $0 + $1 * $1 }) }
    let ratio = zip(left, right).map { 10 * log10($0 / $1) }; check(ratio.max()! > 6 && ratio.min()! < -6, "from \(ratio.min()!) to \(ratio.max()!) dB between the ears")
    var began = Date(); for _ in 0..<2000 { sound_write(s, l, r, 512); sound_render(s, &l, &r, 512) }
    print("  all effects at once use \(String(format: "%.2f", Date().timeIntervalSince(began) / (2000 * 512 / 48000) * 100)) % of one core"); began = Date()
    let f = Tone.filters(for: six.bands, rate: 48000); _ = f; for _ in 0..<100 { _ = t.shape(rate: 48000); _ = six.shape(rate: 48000) }
    print("  one move of a fader is worked out in \(String(format: "%.2f", Date().timeIntervalSince(began) * 5)) ms")
}

if section("Loudness") {
    // The standard's own check: a tone of 997 Hz at 0 dB on one side is -3.01 LUFS.
    for rate in [44100.0, 48000, 96000] {
        let m = loudness_make(rate); let n = Int(rate) * 10
        loudness_add(m, (0..<n).map { Float(sin(2 * .pi * 997 * Double($0) / rate)) }, [Float](repeating: 0, count: n), UInt32(n))
        check(abs(loudness_result(m) + 3.01) < 0.05, "\(rate): \(loudness_result(m))"); loudness_free(m)
    }
}

/// The whole way as on the phone, worked out as fast as the Mac can instead of being played.
if section("Machines: speed, key, hall, guard") {
    func through(_ url: URL, seconds: Double, tone: Tone, change: ((Double) -> Tone?)? = nil) -> (Music, Stream) {
        let s = Stream(rate: 48000), g = Graph(s); g.set(tone, on: s); sound_play(s.sound, true, 0); s.start([item(url)], at: 0, blend: 0); s.wait()
        let f = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        try! g.engine.enableManualRenderingMode(.offline, format: f, maximumFrameCount: 1024); try! g.engine.start()
        let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 1024)!; var out = Music(l: [], r: [])
        while Double(out.l.count) < seconds * 48000 {
            s.pulse(); if let t = change?(Double(out.l.count) / 48000) { g.set(t, on: s) }; _ = g.step()
            guard try! g.engine.renderOffline(256, to: b) == .success else { continue }
            out.l += UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)); out.r += UnsafeBufferPointer(start: b.floatChannelData![1], count: Int(b.frameLength))
        }
        g.engine.stop(); return (out, s)
    }
    let m = music(48000 * 12, rate: 48000), u = save(m, "m.flac", rate: 48000)
    let (plain, _) = through(u, seconds: 5, tone: Tone())
    check(worst(plain.l[(600 + 96)..<240000], m.l[600...]) < 3e-7, "without effects the music comes out as it is in the file: \(worst(plain.l[(600 + 96)..<240000], m.l[600...]))")
    /// How often a tone swings in a second.
    func pitch(_ x: ArraySlice<Float>) -> Double { let a = Array(x); return Double((1..<a.count).filter { a[$0 - 1] < 0 && a[$0] >= 0 }.count) / Double(a.count) * 48000 }
    let a440: [Float] = (0..<48000 * 12).map { i in let x = Double(i) / 48000; return Float(0.3 * sin(2 * .pi * 440 * x)) }
    let tone = save(Music(l: a440, r: a440), "440.flac", rate: 48000)
    var t = Tone(); t.speed = 1.5; let (fast, fs) = through(tone, seconds: 4, tone: t)
    check(abs(pitch(fast.l[96000..<180000]) - 440) < 3 && abs(fs.place!.seconds - 6) < 0.3, "faster in the same key: \(pitch(fast.l[96000..<180000])) Hz, \(fs.place!.seconds) s of the song in 4 s")
    t = Tone(); t.pitch = 12; let (high, hs) = through(tone, seconds: 4, tone: t)
    check(abs(pitch(high.l[96000..<180000]) - 880) < 6 && abs(hs.place!.seconds - 4) < 0.3, "an octave up at the same speed: \(pitch(high.l[96000..<180000])) Hz, \(hs.place!.seconds) s")
    t = Tone(); t.on = false; t.speed = 1.5; t.space = 1; t.bands = .init(repeating: 9, count: 10)
    let (off, _) = through(u, seconds: 3, tone: t); check(worst(off.l[(600 + 96)..<140000], m.l[600...]) < 3e-7, "switched off, nothing of it is left")
    // As loud as can be, with everything at its most: never above full level.
    var full = Music(l: [], r: [])
    for i in 0..<48000 * 8 { let x = Double(i) / 48000; full.l.append(Float(sin(2 * .pi * (60 + x * 300) * x))); full.r.append(Float(sin(2 * .pi * 70 * x))) }
    let loud = save(full, "loud.flac", rate: 48000)
    t = Tone(); t.bands = .init(repeating: 12, count: 10); t.bass = 1; t.space = 1; t.width = 2; t.around = 1
    let (most, _) = through(loud, seconds: 6, tone: t); let top = (most.l + most.r).map { abs($0) }.max()!
    check(top <= 1.0, "everything at its most peaks at \(top)"); print("  loudest possible music with every effect at its most: peak \(String(format: "%.2f", top))")
    // Effects that come and go in the middle of a tone: how large is the worst step?
    func step(_ x: [Float]) -> Float { (1..<x.count).reduce(0) { max($0, abs(x[$1] - x[$1 - 1])) } }
    let still = step(Array(through(tone, seconds: 3, tone: Tone()).0.l[4800...]))
    for (name, make) in [("speed", { (x: Double) in var t = Tone(); if Int(x * 2) % 2 == 1 { t.speed = 1.2 }; return t }), ("hall", { x in var t = Tone(); if Int(x * 2) % 2 == 1 { t.space = 0.5 }; return t }), ("bass", { x in var t = Tone(); if Int(x * 2) % 2 == 1 { t.bass = 1 }; return t })] as [(String, (Double) -> Tone)] {
        let s = step(Array(through(tone, seconds: 4, tone: Tone(), change: make).0.l[4800...]))
        print("  \(name) on and off: worst step \(String(format: "%.3f", s)), the tone itself \(String(format: "%.3f", still))")
        check(s < still * 3.2, "\(name) clicks: \(s) against \(still)")
    }
}

if section("Files: tags, covers, shapes, colours") { filesPart(place) }

print("  \(passed) passed" + (failed == 0 ? "" : ", \(failed) FAILED"))
exit(failed == 0 && passed > 0 ? 0 : 1)
