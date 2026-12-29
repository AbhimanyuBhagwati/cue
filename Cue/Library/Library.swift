import Foundation
import Observation

struct Album: Identifiable, Equatable, Hashable {
    let id: String, name: String, artist: String
    let year: Int?, cover: String?, tint: Tint
    let songs: [UUID]
}
struct Artist: Identifiable, Equatable, Hashable {
    let id: String, name: String, cover: String?
    let songs: [UUID], albums: [String]
}
struct Playlist: Codable, Identifiable, Equatable, Hashable {
    var id = UUID()
    var name: String
    var songs: [UUID] = []
}

/// All music in the app's folder, which is also the folder "Cue" in the Files app. What lies in it is the library; nothing has to be told twice.
@MainActor @Observable final class Library {
    private(set) var songs: [Song] = []
    private(set) var byID: [UUID: Song] = [:]
    private(set) var albums: [Album] = []
    private(set) var artists: [Artist] = []
    private(set) var playlists: [Playlist] = []
    private(set) var unreadable: [String] = []
    /// Looked through the folder at least once since the start.
    private(set) var ready = false

    struct Work: Equatable { var words: String; var done: Int; var of: Int }
    private(set) var work: Work?
    /// What went wrong with the last copying, for a person to read.
    var trouble: String?

    /// The library is another one now.
    @ObservationIgnored var onChange: (() -> Void)?

    nonisolated static let music = URL.documentsDirectory
    nonisolated static let place: URL = {
        let u = URL.applicationSupportDirectory.appending(path: "Cue", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    let covers = Covers(Library.place.appending(path: "Covers", directoryHint: .isDirectory))

    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var looking = false
    @ObservationIgnored private var watch: DispatchSourceFileSystemObject?

    private struct Kept: Codable { var songs: [Song]; var unreadable: [String: Date] = [:] }
    @ObservationIgnored private var bad: [String: Date] = [:]

    init() {
        if let d = try? Data(contentsOf: Self.place.appending(path: "library.json")), let k = try? JSONDecoder().decode(Kept.self, from: d) {
            bad = k.unreadable
            arrange(k.songs)
        }
        if let d = try? Data(contentsOf: Self.place.appending(path: "playlists.json")), let p = try? JSONDecoder().decode([Playlist].self, from: d) { playlists = p }
        // Whoever puts files into the folder from the Mac or the Files app sees them arrive.
        let fd = open(Self.music.path, O_EVTONLY)
        if fd >= 0 {
            let w = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
            w.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.look() } }
            w.setCancelHandler { close(fd) }
            w.resume()
            watch = w
        }
    }

    func url(_ s: Song) -> URL { Self.music.appending(path: s.path) }

    // MARK: Looking through the folder

    /// Looks what is new, changed or gone. Asked while it is looking, it looks once more afterwards.
    func look() {
        asked += 1
        guard !looking else { return }
        looking = true
        Task {
            while true {
                let turn = asked
                let young = await once()
                if young {
                    // A file that is still being copied. Again in a moment.
                    try? await Task.sleep(for: .seconds(1.5))
                    continue
                }
                if turn == asked { break }
            }
            looking = false
        }
    }

    private func once() async -> Bool {
        let known = songs, covers = covers, oldBad = bad
        let found = await Task.detached(priority: .userInitiated) { Finder.list(Library.music) }.value
        let byPath = Dictionary(known.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var kept: [Song] = [], fresh: [Finder.Found] = [], nowBad: [String: Date] = [:], young = false
        for f in found {
            if let s = byPath[f.path], s.size == f.size, abs(s.changed.timeIntervalSince(f.changed)) < 1 { kept.append(s) }
            else if let d = oldBad[f.path], abs(d.timeIntervalSince(f.changed)) < 1 { nowBad[f.path] = d }
            else { fresh.append(f) }
        }
        let there = Set(found.map(\.path))
        var gone = known.filter { !there.contains($0.path) }
        if fresh.count > 3 { work = Work(words: "Reading your music", done: 0, of: fresh.count) }

        // Several at a time, and what is ready is shown at once.
        var done = 0, shown = Date()
        await withTaskGroup(of: (Finder.Found, Song?).self) { group in
            var rest = fresh.makeIterator()
            func next() {
                guard let f = rest.next() else { return }
                group.addTask(priority: .userInitiated) { (f, try? Song.read(Library.music.appending(path: f.path), path: f.path, covers: covers)) }
            }
            for _ in 0..<4 { next() }
            for await (f, song) in group {
                done += 1
                if var s = song {
                    // The same song in another folder or with new words in it stays the same song for queues and playlists.
                    if let old = byPath[f.path] { (s.id, s.added) = (old.id, old.added) }
                    else if let i = gone.firstIndex(where: { $0.size == s.size && $0.title == s.title && abs($0.seconds - s.seconds) < 0.01 }) { let old = gone.remove(at: i); (s.id, s.added) = (old.id, old.added) }
                    kept.append(s)
                } else if Date().timeIntervalSince(f.changed) < 20 { young = true } else { nowBad[f.path] = f.changed }
                if work != nil { work?.done = done }
                if Date().timeIntervalSince(shown) > 0.7 { shown = Date(); arrange(kept + gone) }
                next()
            }
        }
        // A file that grew while it was read is read again.
        let after = await Task.detached { Dictionary(Finder.list(Library.music).map { ($0.path, $0.size) }, uniquingKeysWith: { a, _ in a }) }.value
        if fresh.contains(where: { f in after[f.path].map { $0 != f.size } ?? false }) { young = true }
        bad = nowBad
        unreadable = nowBad.keys.map { ($0 as NSString).lastPathComponent }.sorted()
        if !fresh.isEmpty || kept.count != known.count { arrange(kept); save() }
        work = nil
        ready = true
        return young
    }

    private func save() {
        let k = Kept(songs: songs, unreadable: bad), u = Self.place.appending(path: "library.json")
        Task.detached(priority: .utility) { try? JSONEncoder().encode(k).write(to: u, options: .atomic) }
    }

    /// Sorts everything into songs, albums and artists.
    private func arrange(_ all: [Song]) {
        func before(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
        songs = all.sorted { $0.title == $1.title ? before($0.path, $1.path) : before($0.title, $1.title) }
        byID = Dictionary(songs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        albums = Dictionary(grouping: songs.filter { $0.albumKey != nil }) { $0.albumKey! }.map { key, list in
            let inOrder = list.sorted { ($0.disc ?? 1, $0.track ?? 9999, $0.path) < ($1.disc ?? 1, $1.track ?? 9999, $1.path) }, one = inOrder[0]
            let names = Set(inOrder.map(\.artistName))
            return Album(id: key, name: one.album ?? "", artist: one.compilation ? "Various artists" : one.albumArtist ?? (names.count == 1 ? names.first! : "Various artists"), year: inOrder.compactMap(\.year).min(), cover: one.cover, tint: one.tint, songs: inOrder.map(\.id))
        }.sorted { before($0.name, $1.name) }
        artists = Dictionary(grouping: songs) { ($0.albumArtist ?? $0.artistName).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }.map { key, list in
            let mine = albums.filter { a in list.contains { $0.albumKey == a.id } }
            return Artist(id: key, name: list[0].albumArtist ?? list[0].artistName, cover: mine.first?.cover ?? list[0].cover, songs: mine.flatMap(\.songs).filter { id in list.contains { $0.id == id } } + list.filter { $0.albumKey == nil }.map(\.id), albums: mine.map(\.id))
        }.sorted { before($0.name, $1.name) }
        onChange?()
    }

    func search(_ words: String) -> [Song] {
        let parts = words.split(separator: " ").map(String.init)
        guard !parts.isEmpty else { return [] }
        return songs.filter { s in
            let all = [s.title, s.artist, s.albumArtist, s.album].compactMap { $0 }.joined(separator: " ")
            return parts.allSatisfy { all.localizedStandardContains($0) }
        }
    }

    // MARK: Bringing music in, and taking it out

    /// Copies files and folders into the library. Gives the paths of the songs that came.
    @discardableResult func bring(_ urls: [URL]) async -> [String] {
        work = Work(words: "Copying", done: 0, of: 0)
        let result = await Task.detached(priority: .userInitiated) { await Finder.copy(urls, to: Library.music) { d, n in await MainActor.run { self.work = Work(words: "Copying", done: d, of: n) } } }.value
        work = nil
        trouble = result.trouble
        look()
        return result.paths
    }

    func song(at path: String) -> Song? { songs.first { $0.path == path } }

    /// Throws the files away.
    func delete(_ ids: Set<UUID>) {
        for s in songs where ids.contains(s.id) { try? FileManager.default.removeItem(at: url(s)) }
        arrange(songs.filter { !ids.contains($0.id) })
        save()
        for i in playlists.indices { playlists[i].songs.removeAll { ids.contains($0) } }
        savePlaylists()
    }

    // MARK: Playlists

    @discardableResult func makePlaylist(_ name: String, _ songs: [UUID] = []) -> Playlist {
        let p = Playlist(name: name.trimmingCharacters(in: .whitespaces).isEmpty ? "New playlist" : name, songs: songs)
        playlists.insert(p, at: 0)
        savePlaylists()
        return p
    }
    func change(_ id: UUID, _ how: (inout Playlist) -> Void) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        how(&playlists[i])
        savePlaylists()
    }
    func deletePlaylist(_ id: UUID) {
        playlists.removeAll { $0.id == id }
        savePlaylists()
    }
    private func savePlaylists() {
        let p = playlists, u = Self.place.appending(path: "playlists.json")
        Task.detached(priority: .utility) { try? JSONEncoder().encode(p).write(to: u, options: .atomic) }
    }
}

/// Work with files, away from the screen.
enum Finder {
    struct Found: Sendable { let path: String, size: Int, changed: Date }

    static func list(_ root: URL) -> [Found] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        // The folder has two names, one through a link.
        let base = root.resolvingSymlinksInPath().path + "/"
        var out: [Found] = []
        for case let u as URL in all where Song.endings.contains(u.pathExtension.lowercased()) {
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true, let n = v.fileSize, n > 0 else { continue }
            let p = u.resolvingSymlinksInPath().path
            guard p.hasPrefix(base) else { continue }
            out.append(Found(path: String(p.dropFirst(base.count)), size: n, changed: v.contentModificationDate ?? .distantPast))
        }
        return out
    }

    static func copy(_ urls: [URL], to root: URL, progress: (Int, Int) async -> Void) async -> (paths: [String], trouble: String?) {
        let files = FileManager.default
        var jobs: [(from: URL, to: String, door: URL)] = []
        for u in urls {
            let opened = u.startAccessingSecurityScopedResource()
            defer { if opened { u.stopAccessingSecurityScopedResource() } }
            var folder: ObjCBool = false
            guard files.fileExists(atPath: u.path, isDirectory: &folder) else { jobs.append((u, u.lastPathComponent, u)); continue }
            if folder.boolValue {
                let base = u.standardizedFileURL.path + "/"
                for case let f as URL in files.enumerator(at: u, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) ?? .init() where Song.endings.union(Song.pictures).contains(f.pathExtension.lowercased()) {
                    let p = f.standardizedFileURL.path
                    if p.hasPrefix(base) { jobs.append((f, u.lastPathComponent + "/" + p.dropFirst(base.count), u)) }
                }
            } else { jobs.append((u, u.lastPathComponent, u)) }
        }
        var paths: [String] = [], failed: [String] = [], why: String?
        for (i, j) in jobs.enumerated() {
            await progress(i, jobs.count)
            let opened = j.door.startAccessingSecurityScopedResource()
            defer { if opened { j.door.stopAccessingSecurityScopedResource() } }
            do {
                let size = (try? j.from.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                let target = free(root.appending(path: j.to), size: size)
                if let target {
                    try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    var problem: NSError?, inner: Error?
                    // The file may still have to come down from iCloud.
                    NSFileCoordinator().coordinate(readingItemAt: j.from, options: .withoutChanges, error: &problem) { real in
                        do { try files.copyItem(at: real, to: target) } catch { inner = error }
                    }
                    if let e = problem ?? inner { throw e }
                }
                if Song.endings.contains(j.from.pathExtension.lowercased()) {
                    let base = root.standardizedFileURL.path + "/", p = (target ?? root.appending(path: j.to)).standardizedFileURL.path
                    paths.append(p.hasPrefix(base) ? String(p.dropFirst(base.count)) : j.to)
                }
            } catch {
                failed.append(j.from.lastPathComponent)
                why = (error as NSError).code == NSFileWriteOutOfSpaceError ? "The iPhone is full." : error.localizedDescription
                if (error as NSError).code == NSFileWriteOutOfSpaceError { break }
            }
        }
        if jobs.isEmpty { return ([], "There is no music in there that Cue can play.") }
        return (paths, failed.isEmpty ? nil : (failed.count == 1 ? "“\(failed[0])” could not be copied. " : "\(failed.count) files could not be copied. ") + (why ?? ""))
    }

    /// Where a file can go: nil when the same one is there already, and with a number behind its name when another has that name.
    private static func free(_ u: URL, size: Int) -> URL? {
        var t = u, n = 2
        while let there = try? t.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            if there == size { return nil }
            t = u.deletingLastPathComponent().appending(path: "\(u.deletingPathExtension().lastPathComponent) \(n).\(u.pathExtension)")
            n += 1
        }
        return t
    }
}

/// The shapes and the loudness of the songs, worked out in the background: first what is about to be played, then everything else.
@MainActor @Observable final class Waves {
    private(set) var known: [UUID: Wave] = [:]
    @ObservationIgnored private var first: [Song] = []
    @ObservationIgnored private var rest: [Song] = []
    @ObservationIgnored private var busy: (song: UUID, task: Task<Void, Never>)?
    @ObservationIgnored private var hopeless: Set<UUID> = []
    @ObservationIgnored var onDone: ((UUID) -> Void)?
    @ObservationIgnored private let folder: URL = {
        let u = Library.place.appending(path: "Waves", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    private func file(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".plist") }

    /// What is known of a song, perhaps from an earlier day.
    func wave(_ id: UUID) -> Wave? {
        if let w = known[id] { return w }
        guard let d = try? Data(contentsOf: file(id)), let w = try? PropertyListDecoder().decode(Wave.self, from: d) else { return nil }
        known[id] = w
        return w
    }

    func want(_ songs: [Song]) {
        first = songs.filter { !(wave($0.id)?.done ?? false) && !hopeless.contains($0.id) }
        // What somebody is waiting for goes before what can wait.
        if let b = busy, let f = first.first, b.song != f.id, !first.contains(where: { $0.id == b.song }) { b.task.cancel(); busy = nil }
        go()
    }
    /// All the others, one after the other, only while the app is open.
    func everything(_ songs: [Song]?) {
        rest = songs ?? []
        go()
    }

    private func go() {
        guard busy == nil else { return }
        var next: Song?, urgent = true
        while next == nil {
            if !first.isEmpty { next = first.removeFirst() }
            else if !rest.isEmpty { (next, urgent) = (rest.removeFirst(), false) } else { return }
            if let n = next, hopeless.contains(n.id) || known[n.id]?.done == true || FileManager.default.fileExists(atPath: file(n.id).path) { next = nil }
        }
        guard let song = next else { return }
        let id = song.id, url = Library.music.appending(path: song.path), file = file(id)
        let task = Task.detached(priority: urgent ? .userInitiated : .utility) { [weak self] in
            let w = Wave.listen(url) { part in
                if urgent { Task { @MainActor in if self?.busy?.song == id { self?.known[id] = part } } }
                return !Task.isCancelled
            }
            if let w, let d = try? PropertyListEncoder().encode(w) { try? d.write(to: file, options: .atomic) }
            let stopped = Task.isCancelled
            await self?.finished(id, w, stopped)
        }
        busy = (id, task)
    }
    private func finished(_ id: UUID, _ w: Wave?, _ stopped: Bool) {
        if let w { known[id] = w } else if !stopped { hopeless.insert(id) }
        if busy?.song == id { busy = nil }
        if w != nil { onDone?(id) }
        go()
    }
}
