import Foundation
import MediaPlayer
import Observation
import UIKit

/// The player: the queue, what is heard, and everything the lock screen, AirPods and the car ask of it.
@MainActor @Observable final class Player {
    private(set) var queue = PlayQueue()
    private(set) var isPlaying = false
    private(set) var tone = Tone()
    private(set) var blend = 0.0          // seconds in which songs overlap
    private(set) var even = false         // every song equally loud
    private(set) var presets: [Preset] = []
    private(set) var output = Engine.output
    private(set) var sleepAt: Date?
    private(set) var sleepAfterSong = false
    /// Counts the jumps, so that a screen at rest notices them.
    private(set) var jumps = 0
    /// A short word for the screen, with a way back when there is one.
    struct Notice: Equatable { let id = UUID(); let words: String; var undo = false }
    var notice: Notice?

    let library: Library
    let waves = Waves()
    @ObservationIgnored let engine = Engine()

    @ObservationIgnored private var round = 0
    @ObservationIgnored private var number = 0
    @ObservationIgnored private var held: Double?          // the place in the song while nothing is ready to be heard yet
    @ObservationIgnored private var before: PlayQueue?     // for "Undo"
    @ObservationIgnored private var stopped = false        // the phone stopped the music, not a person
    @ObservationIgnored private var sleeper: Task<Void, Never>?
    @ObservationIgnored private var saver: Task<Void, Never>?
    @ObservationIgnored private var art: (cover: String, picture: MPMediaItemArtwork)?
    @ObservationIgnored private var ready = false

    private struct Kept: Codable { var queue: PlayQueue; var seconds: Double; var tone: Tone; var blend: Double; var even: Bool; var presets: [Preset] }
    private static let file = Library.place.appending(path: "player.json")

    var song: Song? { queue.current.flatMap { library.byID[$0.song] } }

    init(_ library: Library) {
        self.library = library
        if let d = try? Data(contentsOf: Self.file), let k = try? JSONDecoder().decode(Kept.self, from: d) {
            (queue, held, tone, blend, even, presets) = (k.queue, k.seconds, k.tone, k.blend, k.even, k.presets)
        }
        engine.set(tone)
        engine.onStop = { [weak self] in
            guard let self, isPlaying else { return }
            stopped = true
            pause(fade: 0.03)
        }
        engine.onResume = { [weak self] in if let self, stopped { play() } }
        engine.onRebuild = { [weak self] place in
            guard let self else { return }
            let there = place.flatMap { $0.key.entry == self.queue.current?.id ? $0.seconds : nil }
            begin(at: held ?? there ?? lastSeconds, playing: isPlaying)
        }
        engine.onRoute = { [weak self] in if let self, output != Engine.output { output = Engine.output } }
        listen()
        library.onChange = { [weak self] in self?.libraryChanged() }
        waves.onDone = { [weak self] id in self?.waveDone(id) }
        commands()
        // What was playing last time is there again, at the same place, and waits.
        if song != nil { begin(at: held ?? 0, playing: false) }
        ready = true
    }

    private func listen() {
        engine.stream.onStart = { [weak self] key, n in MainActor.assumeIsolated { self?.started(key, n) } }
        engine.stream.onFail = { [weak self] key, n in MainActor.assumeIsolated { self?.failed(key, n) } }
        engine.stream.onEnd = { [weak self] n in MainActor.assumeIsolated { self?.ended(n) } }
    }

    // MARK: Where we are

    @ObservationIgnored private var lastSeconds = 0.0
    /// Seconds into the song. Not observed: whoever shows it asks as often as it needs to.
    var seconds: Double {
        if let held { return held }
        guard let p = engine.stream.place, p.key.entry == queue.current?.id else { return lastSeconds }
        lastSeconds = min(p.seconds, song?.seconds ?? p.seconds)
        return lastSeconds
    }

    // MARK: Playing

    func play(_ songs: [UUID], at index: Int?, source: String, album: Bool = false, shuffle: Bool? = nil) {
        guard !songs.isEmpty else { return }
        queue.play(songs, at: index, source: source, album: album, shuffle: shuffle)
        begin(at: 0, playing: true)
    }

    func toggle() { isPlaying ? pause() : play() }

    func play() {
        guard song != nil else {
            // The play button of the headphones with an empty queue: anything is better than silence.
            if !library.songs.isEmpty { play(library.songs.map(\.id), at: nil, source: "All songs", shuffle: true) }
            return
        }
        stopped = false
        guard engine.play() else { say("The iPhone does not allow music right now"); return }
        isPlaying = true
        center()
    }

    func pause(fade: Double = 0.16) {
        _ = seconds
        isPlaying = false
        engine.pause(fade: fade)
        center()
        keep()
        // While it fades the song still goes on a little. When it stands, the screens and what is kept look once more, or they
        // would show a second that is not the one where it goes on.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(fade + 0.15))
            guard let self, !isPlaying else { return }
            jumps += 1
            center()
            keep()
        }
    }

    func next() {
        guard queue.advance() else {
            if !queue.isEmpty { ended(number) }
            return
        }
        begin(at: 0, playing: true)
    }

    /// Back to the start of the song, or, right at its start, to the one before.
    func previous() {
        if seconds > 3 || !queue.back() { seek(0); if !isPlaying { play() } } else { begin(at: 0, playing: true) }
    }

    func seek(_ to: Double) {
        guard let song else { return }
        begin(at: min(max(0, to), max(0, song.seconds - 0.5)), playing: isPlaying)
    }

    func jump(to entry: UUID) {
        queue.jump(to: entry)
        begin(at: 0, playing: true)
    }

    private func begin(at seconds: Double, playing: Bool) {
        guard song != nil else { return }
        listen()
        round = 0
        number += 1
        held = seconds
        lastSeconds = seconds
        jumps += 1
        let mine = number
        waves.want(coming)
        engine.stream.start(plan(), at: seconds, blend: blend, number: number) { [weak self] in
            Task { @MainActor in if self?.number == mine { self?.held = nil } }
        }
        if playing { play() } else { center() }
        keep()
    }

    private var coming: [Song] { ([queue.current].compactMap { $0 } + Array(queue.ahead.prefix(3))).compactMap { library.byID[$0.song] } }

    /// What the decoder should prepare.
    private func plan() -> [Item] {
        var p = queue.plan(round: round)
        if sleepAfterSong { p = Array(p.prefix(1)) }
        return p.compactMap { e in
            library.byID[e.entry.song].map { Item(key: .init(entry: e.entry.id, round: e.round), url: library.url($0), gain: gain($0)) }
        }
    }

    /// The queue or how it is played has changed; the song that is heard goes on.
    private func changed() {
        if queue.isEmpty { return }
        engine.stream.update(plan(), blend: blend)
        waves.want(coming)
        center()
        keep()
    }

    // MARK: News from the decoder

    private func started(_ key: Item.Key, _ n: Int) {
        guard n == number else { return }
        if key.entry == queue.current?.id { round = key.round }
        else if key.entry == queue.ahead.first?.id { queue.advance(); round = 0 }
        else {
            // The queue changed in the last moment, too late for the decoder. The right song, then.
            queue.advance()
            return begin(at: 0, playing: isPlaying)
        }
        lastSeconds = 0
        changed()
    }

    private func failed(_ key: Item.Key, _ n: Int) {
        guard n == number, let e = ([queue.current] + queue.ahead).compactMap({ $0 }).first(where: { $0.id == key.entry }) else { return }
        say("“\(library.byID[e.song]?.title ?? "A song")” cannot be played")
        if e.id != queue.current?.id { queue.remove([e.id]); changed() }
    }

    private func ended(_ n: Int) {
        guard n == number else { return }
        if sleepAfterSong {
            sleepAfterSong = false
            if !queue.advance() { queue.rewind() }
        } else { queue.rewind() }
        isPlaying = false
        engine.pause(fade: 0.05)
        begin(at: 0, playing: false)
    }

    private func libraryChanged() {
        guard ready else { return }
        let was = queue.current
        queue.purge { library.byID[$0] != nil }
        if queue.current?.id != was?.id {
            if queue.isEmpty { isPlaying = false; engine.pause(); engine.stream.stop(); center() } else { begin(at: 0, playing: isPlaying) }
        } else { changed() }
    }

    // MARK: The queue

    func playNext(_ songs: [UUID]) {
        let first = queue.isEmpty
        queue.playNext(songs)
        said(songs, first ? "Playing" : "Plays next")
        first ? begin(at: 0, playing: true) : changed()
    }
    func add(_ songs: [UUID]) {
        let first = queue.isEmpty
        queue.add(songs)
        said(songs, first ? "Playing" : "Added to the queue")
        first ? begin(at: 0, playing: true) : changed()
    }
    private func said(_ songs: [UUID], _ what: String) {
        say(songs.count == 1 ? "\(what): \(library.byID[songs[0]]?.title ?? "")" : "\(what): \(songs.count) songs")
    }
    func remove(_ entry: UUID) { queue.remove([entry]); changed() }
    func arrange(_ ids: [UUID], mine: Int) { queue.arrange(ids, mine: mine); changed() }
    func clear() {
        before = queue
        queue.clear()
        say("Queue cleared", undo: true)
        changed()
    }
    func undo() {
        guard let b = before else { return }
        before = nil
        notice = nil
        // Only what was to come returns. The song that is heard now stays, even if it is another one by now.
        let same = b.current?.id == queue.current?.id
        queue = b
        same ? changed() : begin(at: 0, playing: isPlaying)
    }
    func setShuffle(_ on: Bool) { queue.setShuffle(on); changed() }
    func setMode(_ m: PlayQueue.Repeat) { queue.setMode(m); changed() }
    func nextMode() { setMode(queue.mode == .off ? .all : queue.mode == .all ? .one : .off) }

    func say(_ words: String, undo: Bool = false) { notice = Notice(words: words, undo: undo) }

    // MARK: The sound

    func set(_ t: Tone) {
        guard t != tone else { return }
        let speed = t.speed != tone.speed || t.on != tone.on
        tone = t
        engine.set(t)
        if speed { center() }
        keep()
    }
    func set(blend s: Double) { blend = s; changed() }
    func set(even on: Bool) {
        even = on
        // The song that is heard now changes at once too.
        if !queue.isEmpty { _ = seconds; let s = seconds; isPlaying ? begin(at: s, playing: true) : begin(at: s, playing: false) }
        if on { waves.want(coming) }
    }
    func savePreset(_ name: String) {
        presets.removeAll { $0.name == name }
        presets.append(Preset(name, tone.bands))
        keep()
    }
    func deletePreset(_ id: UUID) { presets.removeAll { $0.id == id }; keep() }

    /// How much louder or softer a song is played when all are to be equally loud: -16 LUFS, and never so loud that its peaks are cut off.
    private func gain(_ s: Song) -> Float {
        guard even else { return 1 }
        func one(_ s: Song) -> (loudness: Double, peak: Double)? {
            if let w = waves.wave(s.id), w.done, w.loudness > -70 { return (w.loudness, w.peak) }
            return s.gain.map { (-18 - $0, 1) }
        }
        var all = [one(s)].compactMap { $0 }
        // The songs of an album keep their distance from one another.
        if queue.isAlbum, !queue.shuffle, let k = s.albumKey { all = library.songs.filter { $0.albumKey == k }.compactMap(one) }
        guard !all.isEmpty else { return 1 }
        let mean = 10 * log10(all.reduce(0) { $0 + pow(10, $1.loudness / 10) } / Double(all.count))
        let db = min(-16 - mean, -20 * log10(max(0.01, all.map(\.peak).max()!)))
        return Float(pow(10, min(9, db) / 20))
    }
    private func waveDone(_ id: UUID) { if even, id != queue.current?.song { changed() } }

    // MARK: Sleep

    func sleep(minutes: Int?) {
        sleeper?.cancel()
        sleepAt = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
        if sleepAfterSong { sleepAfterSong = false; changed() }
        guard let minutes else { return }
        sleeper = Task { [weak self] in
            try? await Task.sleep(for: .seconds(minutes * 60))
            guard !Task.isCancelled, let self else { return }
            sleepAt = nil
            if isPlaying { pause(fade: 8) }
        }
    }
    func sleepAfterThisSong() {
        sleep(minutes: nil)
        sleepAfterSong = true
        changed()
    }

    // MARK: Keeping

    private func keep() {
        guard ready else { return }
        saver?.cancel()
        saver = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.6))
            if !Task.isCancelled { self?.keepNow() }
        }
    }
    func keepNow() {
        let k = Kept(queue: queue, seconds: seconds, tone: tone, blend: blend, even: even, presets: presets), u = Self.file
        if let d = try? JSONEncoder().encode(k) { try? d.write(to: u, options: .atomic) }
    }

    // MARK: Lock screen, AirPods, car

    private func commands() {
        let c = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ what: @escaping @MainActor (Player, MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
            command.isEnabled = true
            command.addTarget { [weak self] e in MainActor.assumeIsolated { self.map { what($0, e) } ?? .commandFailed } }
        }
        on(c.playCommand) { p, _ in p.play(); return p.isPlaying ? .success : .commandFailed }
        on(c.pauseCommand) { p, _ in p.pause(); return .success }
        on(c.stopCommand) { p, _ in p.pause(); return .success }
        on(c.togglePlayPauseCommand) { p, _ in p.toggle(); return .success }
        on(c.nextTrackCommand) { p, _ in guard !p.queue.isEmpty else { return .noSuchContent }; p.next(); return .success }
        on(c.previousTrackCommand) { p, _ in guard !p.queue.isEmpty else { return .noSuchContent }; p.previous(); return .success }
        on(c.changePlaybackPositionCommand) { p, e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            p.seek(e.positionTime)
            return .success
        }
        on(c.changeShuffleModeCommand) { p, e in p.setShuffle((e as? MPChangeShuffleModeCommandEvent)?.shuffleType != .off); return .success }
        on(c.changeRepeatModeCommand) { p, e in
            let t = (e as? MPChangeRepeatModeCommandEvent)?.repeatType ?? .off
            p.setMode(t == .one ? .one : t == .all ? .all : .off)
            return .success
        }
        for x in [c.skipForwardCommand, c.skipBackwardCommand, c.seekForwardCommand, c.seekBackwardCommand] { x.isEnabled = false }
    }

    private func center() {
        let c = MPNowPlayingInfoCenter.default()
        guard let song else { c.nowPlayingInfo = nil; return }
        var i: [String: Any] = [
            MPMediaItemPropertyTitle: song.title, MPMediaItemPropertyArtist: song.artistName, MPMediaItemPropertyPlaybackDuration: song.seconds,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: seconds, MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(tone.on ? tone.speed : 1) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0, MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        i[MPMediaItemPropertyAlbumTitle] = song.album
        i[MPMediaItemPropertyAlbumTrackNumber] = song.track
        if let cover = song.cover {
            if art?.cover != cover, let p = Self.picture(library.covers.file(cover)) { art = (cover, p) }
            if art?.cover == cover { i[MPMediaItemPropertyArtwork] = art?.picture }
        }
        c.nowPlayingInfo = i
        let r = MPRemoteCommandCenter.shared()
        r.changeShuffleModeCommand.currentShuffleType = queue.shuffle ? .items : .off
        r.changeRepeatModeCommand.currentRepeatType = queue.mode == .one ? .one : queue.mode == .all ? .all : .off
    }
    /// Made outside of the main actor: the phone asks for the picture on a thread of its own.
    private nonisolated static func picture(_ url: URL) -> MPMediaItemArtwork? {
        guard let i = UIImage(contentsOfFile: url.path) else { return nil }
        return MPMediaItemArtwork(boundsSize: i.size) { _ in i }
    }
}
