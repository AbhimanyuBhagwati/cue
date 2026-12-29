import Foundation

/// One place in the queue. The same song can stand in it more than once.
struct Entry: Codable, Hashable, Identifiable {
    let id: UUID
    let song: UUID
    init(_ song: UUID) { (id, self.song) = (UUID(), song) }
}

/// What plays now and what comes after it. First everything that was put in the queue by hand, then the rest of the album or the
/// list the music was started from.
struct PlayQueue: Codable, Equatable {
    enum Repeat: String, Codable { case off, all, one }

    private(set) var source = ""            // the name of the album or list, for the screen
    private(set) var isAlbum = false
    private(set) var past: [Entry] = []
    private(set) var current: Entry?
    private(set) var ahead: [Entry] = []
    private(set) var mine = 0               // so many of `ahead`, from the front, were put there by hand
    private(set) var shuffle = false
    private(set) var mode = Repeat.off
    private var order: [Entry] = []         // the album or list as it is, for when shuffling ends
    private var before: [Entry] = []        // the same, from before the list began anew
    private var wrapped = false             // the rest of `ahead` is already the next round of a list that repeats

    var isEmpty: Bool { current == nil }

    // MARK: Starting something

    /// Plays these songs from the one at `index`. What was queued by hand stays, and comes next.
    mutating func play(_ songs: [UUID], at index: Int?, source: String, album: Bool = false, shuffle: Bool? = nil) {
        guard !songs.isEmpty else { return }
        if let shuffle { self.shuffle = shuffle }
        keep(current)
        order = songs.map(Entry.init)
        (self.source, isAlbum, wrapped, before) = (source, album, false, [])
        let i = index.map { min(max(0, $0), songs.count - 1) } ?? (self.shuffle ? Int.random(in: songs.indices) : 0)
        current = order[i]
        var rest = Array(order[(i + 1)...])
        if self.shuffle { rest = (order[..<i] + order[(i + 1)...]).shuffled() }
        ahead = ahead[..<mine] + rest
        refill()
    }

    // MARK: Going on

    /// The next song, by itself at the end of one or by a tap. False when there is none.
    @discardableResult mutating func advance() -> Bool {
        guard !ahead.isEmpty else { return false }
        keep(current)
        current = ahead.removeFirst()
        if mine > 0 { mine -= 1 } else { wrapped = false }
        refill()
        return true
    }

    @discardableResult mutating func back() -> Bool {
        guard var last = past.popLast() else { return false }
        if ahead.contains(where: { $0.id == last.id }) || current?.id == last.id { last = Entry(last.song) }
        if let c = current {
            ahead.insert(c, at: 0)
            if mine > 0 { mine += 1 }
        }
        current = last
        refill()
        return true
    }

    /// Plays a place in the queue now. Of its own part, everything before it is skipped; what was queued by hand waits if the place lies behind it.
    mutating func jump(to id: UUID) {
        guard let i = ahead.firstIndex(where: { $0.id == id }) else { return }
        keep(current)
        current = ahead[i]
        if i < mine {
            ahead.removeFirst(i + 1)
            mine -= i + 1
        } else {
            ahead[mine..<i].forEach { keep($0) }
            ahead.removeSubrange(mine...i)
            wrapped = false
        }
        refill()
    }

    /// Everything has been heard: back to the start of the list, ready to be played again.
    mutating func rewind() {
        if order.isEmpty { order = [current].compactMap { $0 } }
        guard !order.isEmpty else { return }
        order = order.map { Entry($0.song) }
        let first = order[0]
        keep(current)
        current = first
        ahead = shuffle ? order.dropFirst().shuffled() : Array(order.dropFirst())
        mine = 0
        refill()
    }

    // MARK: Changing it

    mutating func playNext(_ songs: [UUID]) { insert(songs, at: 0) }
    mutating func add(_ songs: [UUID]) { insert(songs, at: mine) }

    private mutating func insert(_ songs: [UUID], at i: Int) {
        guard !songs.isEmpty else { return }
        ahead.insert(contentsOf: songs.map(Entry.init), at: i)
        mine += songs.count
        if current == nil { advance() }
    }

    mutating func remove(_ ids: Set<UUID>) {
        mine -= ahead[..<mine].filter { ids.contains($0.id) }.count
        ahead.removeAll { ids.contains($0.id) }
        // In the list that repeats these are another round of the same songs, and there too they are not wanted.
        order.removeAll { ids.contains($0.id) }
        refill()
    }

    mutating func clear() {
        (ahead, mine, wrapped) = ([], 0, false)
        order = current.map { [$0] } ?? []
        before = []
        refill()
    }

    /// The new order after a drag. `mine` tells how many of them stand above the line.
    mutating func arrange(_ ids: [UUID], mine count: Int) {
        let place = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        // A song may have ended during the drag, and others may have come: those keep their part.
        let known = ahead.filter { place[$0.id] != nil }.sorted { place[$0.id]! < place[$1.id]! }
        let new = ahead.enumerated().filter { place[$1.id] == nil }
        let above = known.filter { place[$0.id]! < count } + new.filter { $0.offset < mine }.map(\.element)
        ahead = above + known.filter { place[$0.id]! >= count } + new.filter { $0.offset >= mine }.map(\.element)
        mine = above.count
        refill()
    }

    mutating func setShuffle(_ on: Bool) {
        guard on != shuffle else { return }
        shuffle = on
        let rest = ahead[mine...]
        if on { ahead = ahead[..<mine] + rest.shuffled(); return }
        // Back to the order of the list, from the last of its songs that was heard. What was put behind the line by hand comes at the end.
        let listed = Set(order.map(\.id)), extra = rest.filter { !listed.contains($0.id) }
        var natural: [Entry] = []
        if wrapped {
            let left = Set(rest.map(\.id))
            natural = order.filter { left.contains($0.id) }
        } else {
            let at = ([current].compactMap { $0 } + past.reversed()).lazy.compactMap { [order] e in order.firstIndex { $0.id == e.id } }.first
            let above = Set(ahead[..<mine].map(\.id)), heard = Set(past.map(\.id))
            for i in (at.map { $0 + 1 } ?? 0)..<order.count where !above.contains(order[i].id) {
                // A song that was heard while shuffling and comes again is a new place in the queue.
                if heard.contains(order[i].id) { order[i] = Entry(order[i].song) }
                natural.append(order[i])
            }
        }
        ahead = ahead[..<mine] + natural + extra
        refill()
    }

    mutating func setMode(_ m: Repeat) {
        guard m != mode else { return }
        mode = m
        if m == .off, wrapped {
            let next = Set(order.map(\.id))
            ahead.removeAll { next.contains($0.id) }
            mine = min(mine, ahead.count)
            (order, wrapped) = (before, false)
        }
        refill()
    }

    /// Takes songs out that are no longer there.
    mutating func purge(_ there: (UUID) -> Bool) {
        mine = ahead[..<mine].filter { there($0.song) }.count
        ahead.removeAll { !there($0.song) }
        order.removeAll { !there($0.song) }
        before.removeAll { !there($0.song) }
        past.removeAll { !there($0.song) }
        if let c = current, !there(c.song) {
            current = nil
            guard advance() else {
                (self.past, order, before, source) = ([], [], [], "")
                return
            }
        }
        refill()
    }

    // MARK: Inside

    private mutating func keep(_ e: Entry?) {
        guard let e else { return }
        past.append(e)
        if past.count > 200 { past.removeFirst(past.count - 200) }
    }

    /// A list that repeats begins anew before its last song is over, so that one always sees and hears what follows.
    private mutating func refill() {
        guard mode == .all, ahead.count == mine, let current else { return }
        if order.isEmpty { order = [current] }
        before = order
        order = order.map { Entry($0.song) }
        var round = shuffle ? order.shuffled() : order
        if round.count > 1, round[0].song == (ahead.last ?? current).song, shuffle { round.swapAt(0, Int.random(in: 1..<round.count)) }
        ahead += round
        wrapped = true
    }

    /// What the decoder should have ready.
    func plan(round: Int, count: Int = 4) -> [(entry: Entry, round: Int)] {
        guard let current else { return [] }
        if mode == .one { return (0..<count).map { (current, round + $0) } }
        return [(current, round)] + ahead.prefix(count - 1).map { ($0, 0) }
    }
}
