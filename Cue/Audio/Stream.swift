import Foundation
import os

/// What to play, in order. The first is the one that is heard now.
struct Item: Equatable {
    /// One playing of one place in the queue. A song that repeats keeps its place and counts its rounds.
    struct Key: Hashable { let entry: UUID; let round: Int }
    let key: Key
    let url: URL
    var gain: Float = 1
}

/// Decodes the songs of a plan into the ring, a few seconds ahead of what is heard, and knows at every moment which song that is.
/// The plan can change at any time: what was decoded for the old one is taken back without anybody hearing it.
final class Stream: @unchecked Sendable {
    struct Place: Equatable { let key: Item.Key; let seconds: Double }

    private struct Span { let item: Item; let start: UInt64; let seconds: Double }   // a song in the ring: from which frame, and which second of the song that is

    let sound: OpaquePointer
    let rate: Double
    /// Told on the main thread: another song is heard now, a song could not be read, everything has been heard. The number is the
    /// one `start` was called with, so that nobody mistakes late news for new ones.
    var onStart: ((Item.Key, Int) -> Void)?
    var onFail: ((Item.Key, Int) -> Void)?
    var onEnd: ((Int) -> Void)?

    private let queue = DispatchQueue(label: "cue.stream", qos: .userInitiated)
    private var plan: [Item] = []
    private var voice: Voice?, voiceStart: UInt64 = 0
    private var leaving: Voice?, blended = 0
    private var blend = 0.0
    private var done = false, told = false
    private var heard: Item.Key?
    private var clock: DispatchSourceTimer?
    private var speed = 1.0
    private var turn = 0, number = 0
    private let a = Pair(4096), b = Pair(4096)
    private let spans = OSAllocatedUnfairLock(initialState: [Span]())
    private let ahead: Double

    /// `ahead`: how many seconds are decoded in advance.
    init(rate: Double, ahead: Double = 8) {
        self.rate = rate
        self.ahead = ahead
        sound = sound_make(rate, UInt32(rate * (ahead + 2)))
    }
    deinit { clock?.cancel(); sound_free(sound) }

    // MARK: From outside

    /// Plays this plan from a second in its first song. `then` is called once there is something to hear.
    func start(_ plan: [Item], at seconds: Double, blend: Double, number: Int = 0, then: (@Sendable () -> Void)? = nil) {
        queue.async { [self] in
            self.number = number
            sound_drop(sound)
            (self.plan, self.blend, leaving, voice, done, told) = (plan, blend, nil, nil, false, false)
            spans.withLock { $0.removeAll() }
            heard = plan.first?.key
            begin(plan.first, at: seconds)
            fill(to: 0.4)
            if let then { DispatchQueue.main.async(execute: then) }
            queue.async { self.fill(to: self.ahead) }
        }
    }

    /// What comes after the song that is heard now has changed, or how songs blend.
    func update(_ plan: [Item], blend: Double) {
        queue.async { [self] in
            guard !self.plan.isEmpty else { return }
            self.blend = blend
            replan(plan)
            fill(to: ahead)
        }
    }

    /// Empties everything.
    func stop() {
        queue.async { [self] in
            sound_drop(sound)
            (plan, voice, leaving, heard, done, told) = ([], nil, nil, nil, false, true)
            spans.withLock { $0.removeAll() }
        }
    }

    /// The clock tops up the ring and notices when the next song begins. It rests while nothing plays.
    func run(_ on: Bool, speed: Double) {
        queue.async { [self] in
            self.speed = speed
            if on, clock == nil {
                let t = DispatchSource.makeTimerSource(queue: queue)
                t.schedule(deadline: .now(), repeating: 0.25, leeway: .milliseconds(40))
                t.setEventHandler { [weak self] in self?.tick() }
                t.resume()
                clock = t
            } else if !on {
                clock?.cancel()
                clock = nil
            }
        }
    }

    /// The song that is heard now, and where in it.
    var place: Place? {
        let played = sound_played(sound)
        return spans.withLock { list in
            guard let s = list.last(where: { $0.start <= played }) ?? list.first else { return nil }
            return Place(key: s.item.key, seconds: s.seconds + Double(played >= s.start ? played - s.start : 0) / rate)
        }
    }

    func wait() { queue.sync {} }
    /// The clock's work, for tests that have no time.
    func pulse() { queue.sync { tick() } }

    // MARK: On the queue

    private func tell(_ what: @escaping (Stream, Int) -> Void) {
        let n = number
        DispatchQueue.main.async { what(self, n) }
    }

    private func tick() {
        notice()
        fill(to: ahead)
        if done, !told, sound_played(sound) >= sound_written(sound) {
            told = true
            tell { $0.onEnd?($1) }
        }
    }

    private func notice() {
        guard let now = place?.key else { return }
        if now != heard {
            heard = now
            tell { $0.onStart?(now, $1) }
        }
        // Come back exactly when the next one begins, not up to a quarter of a second later.
        let played = sound_played(sound)
        if let next = spans.withLock({ $0.first { $0.start > played } }), clock != nil {
            let wait = Double(next.start - played) / rate / speed
            if wait < 0.3 {
                turn += 1
                let mine = turn
                queue.asyncAfter(deadline: .now() + wait + 0.005) { [weak self] in
                    guard let self, mine == turn, clock != nil else { return }
                    notice()
                }
            }
        }
    }

    private func begin(_ item: Item?, at seconds: Double) {
        var item = item, seconds = seconds
        while let i = item {
            do {
                let v = try Voice(i.url, gain: i.gain, seconds: seconds, rate: rate)
                take(v, i, at: seconds)
                return
            } catch {
                tell { $0.onFail?(i.key, $1) }
                item = after(i.key, skipping: true)
                seconds = 0
            }
        }
        voice = nil
        done = true
    }

    private func take(_ v: Voice, _ item: Item, at seconds: Double) {
        voice = v
        voiceStart = sound_written(sound)
        v.follow = { [unowned self] reel, at in self.follow(reel, at) }
        mark(Span(item: item, start: voiceStart, seconds: seconds))
    }

    private func mark(_ s: Span) {
        let played = sound_played(sound)
        spans.withLock { list in
            // What was heard long ago is of no use to anybody.
            while list.count > 1, list[1].start <= played, list[1].start + UInt64(rate) < played { list.removeFirst() }
            list.append(s)
        }
    }

    private var last: Item? { spans.withLock { $0.last?.item } }

    /// The one in the plan after this one. A song that cannot be read is taken out of the plan.
    private func after(_ key: Item.Key, skipping: Bool = false) -> Item? {
        guard let i = plan.firstIndex(where: { $0.key == key }) else { return nil }
        let next = i + 1 < plan.count ? plan[i + 1] : nil
        if skipping { plan.remove(at: i) }
        return next
    }

    /// A reel has come to its end inside a voice: the next one runs on in the same voice when the two do not blend and have the same rate.
    private func follow(_ reel: Reel, _ at: Int64) -> Reel? {
        guard blend == 0 else { return nil }
        while let current = last, let next = after(current.key) {
            guard let r = try? Reel(next.url) else {
                tell { $0.onFail?(next.key, $1) }
                plan.removeAll { $0.key == next.key }
                continue
            }
            guard r.rate == reel.rate else { return nil }
            r.gain = next.gain
            mark(Span(item: next, start: voiceStart + UInt64(max(0, at)), seconds: 0))
            return r
        }
        return nil
    }

    private func fill(to seconds: Double) {
        let most = UInt64(seconds * rate)
        while !done, sound_written(sound) - min(sound_written(sound), sound_played(sound)) < most, sound_room(sound) >= UInt32(a.size) {
            let n = produce(a.size)
            if n > 0 { sound_write(sound, a.l, a.r, UInt32(n)) }
        }
    }

    /// How long this song and the next one overlap: never more than a third of either.
    private func overlap() -> Double {
        guard blend > 0, let current = last, let next = after(current.key), let r = try? Reel(next.url) else { return 0 }
        let mine = (try? Reel(current.url)).map { Double($0.length) / $0.rate } ?? 0
        return min(blend, Double(r.length) / r.rate / 3, mine / 3)
    }
    private var lap: (key: Item.Key, next: Item.Key?, blend: Double, seconds: Double)?
    private var currentOverlap: Double {
        guard blend > 0, let k = last?.key else { return 0 }
        let n = after(k)?.key
        if let lap, lap.key == k, lap.next == n, lap.blend == blend { return lap.seconds }
        let s = overlap()
        lap = (k, n, blend, s)
        return s
    }

    /// Makes up to `n` frames in `a`.
    private func produce(_ n: Int) -> Int {
        guard let v = voice else { done = true; return 0 }
        var want = n
        if leaving == nil, blend > 0 {
            let o = currentOverlap
            if o > 0 {
                let left = Int(((v.remaining - o) * rate).rounded(.down))
                if left <= 0 { return cross(o) }
                want = min(n, left)
            }
        }
        let got = v.read(a.l, a.r, want)
        if let old = leaving {
            // Equal power: together they are as loud as one.
            let total = Int(blendFrames), other = old.read(b.l, b.r, got)
            for i in 0..<got {
                let x = min(1, Float(blended + i) / Float(max(1, total))) * .pi / 2
                a.l[i] *= sin(x)
                a.r[i] *= sin(x)
                if i < other { a.l[i] += b.l[i] * cos(x); a.r[i] += b.r[i] * cos(x) }
            }
            blended += got
            if blended >= total || other < got { leaving = nil }
        }
        if got < want {
            // The voice is at its end. If there is a next one, it begins right here.
            let next = last.flatMap { after($0.key) }
            if got > 0 { sound_write(sound, a.l, a.r, UInt32(got)) }
            begin(next, at: 0)
            return 0
        }
        return got
    }
    private var blendFrames = 0.0

    /// The song that ends goes on underneath while the next one comes up.
    private func cross(_ seconds: Double) -> Int {
        let old = voice
        begin(last.flatMap { after($0.key) }, at: 0)
        if voice == nil { (voice, done) = (old, false) }   // the next one cannot be read after all: this one goes on to its end
        else { (leaving, blended, blendFrames) = (old, 0, seconds * rate) }
        return 0
    }

    private func replan(_ new: [Item]) {
        plan = new
        let played = sound_played(sound), list = spans.withLock { $0 }
        guard let c = list.lastIndex(where: { $0.start <= played }) ?? list.indices.first,
              let p = new.firstIndex(where: { $0.key == list[c].item.key }) else { return }
        var i = 1
        while c + i < list.count, p + i < new.count, list[c + i].item == new[p + i] { i += 1 }
        let written = sound_written(sound)
        if c + i < list.count {
            // Songs that nobody wants any more were decoded already.
            again(from: min(list[c + i].start, written), list, keep: c + i)
        } else if done, c + i == list.count, p + i < new.count {
            // It had come to the end of the plan, and now there is more.
            (done, told) = (false, false)
            begin(new[p + i], at: 0)
        }
    }

    /// Takes the ring back to this frame and goes on from there with the song that is there.
    private func again(from frame: UInt64, _ list: [Span], keep: Int) {
        guard sound_rewind(sound, frame) else { return }   // too late: it is heard, and whoever asked will be told so
        let s = list[keep - 1]
        spans.withLock { $0.removeAll { span in list[keep...].contains { $0.start == span.start && $0.item.key == span.item.key } } }
        (leaving, done, told, lap) = (nil, false, false, nil)
        guard let v = try? Voice(s.item.url, gain: s.item.gain, seconds: s.seconds + Double(frame - s.start) / rate, rate: rate) else {
            return begin(after(s.item.key), at: 0)
        }
        voice = v
        voiceStart = frame
        v.follow = { [unowned self] reel, at in self.follow(reel, at) }
    }
}
