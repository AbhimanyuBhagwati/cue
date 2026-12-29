import SwiftUI
import UniformTypeIdentifiers

/// The library on one screen: a field to search, four words to choose from, and the music.
struct HomeView: View {
    @Environment(Library.self) private var library
    @Environment(Shell.self) private var shell
    @Environment(\.skin) private var skin
    @State private var words = ""
    @FocusState private var typing: Bool

    var body: some View {
        // Not a Group: it would hang the header on each page anew, and the keyboard would go away after the first letter.
        ZStack {
            if library.songs.isEmpty, library.ready || library.work == nil { EmptyLibrary() }
            else if !words.isEmpty { Results(words: words) }
            else {
                switch shell.page {
                case .songs: SongsPage()
                case .albums: AlbumsPage()
                case .artists: ArtistsPage()
                case .playlists: PlaylistsPage()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(skin.ground.ignoresSafeArea())
        .safeAreaBar(edge: .top, spacing: 0) { header }
        .toolbar(.hidden, for: .navigationBar)
        .navigationTitle("Music")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(skin.ink2)
                    TextField("", text: $words, prompt: Text(library.songs.isEmpty ? "Search" : "Search \(count(library.songs.count, "song"))").foregroundStyle(skin.ink2))
                        .focused($typing)
                        .submitLabel(.done)
                        .autocorrectionDisabled()
                        .foregroundStyle(skin.ink)
                        .accessibilityIdentifier("search")
                    if !words.isEmpty || typing {
                        Button {
                            words = ""
                            typing = false
                            // iOS 26 sometimes misses the line above when the words change with it, and the keyboard stays.
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(skin.ink2).frame(width: 40, height: 44).contentShape(Rectangle()) }
                            .accessibilityLabel("End search")
                    }
                }
                .padding(.leading, 14).padding(.trailing, words.isEmpty && !typing ? 14 : 2)
                .frame(minHeight: 46)
                .background(skin.raised, in: Capsule())
                .contentShape(Capsule())
                .onTapGesture { typing = true }
                round("circle.lefthalf.filled", "Look") { typing = false; shell.sheet = .look }
                round("plus", "Add music") { typing = false; shell.sheet = .add }
            }
            .padding(.horizontal, 16)
            if words.isEmpty, !library.songs.isEmpty { pages }
            if let w = library.work { WorkLine(work: w).padding(.horizontal, 20) }
        }
        .padding(.top, 4)
        .padding(.bottom, 4)
        .animation(Move.quick, value: library.work == nil)
    }

    private func round(_ symbol: String, _ name: String, _ act: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); act() } label: {
            Image(systemName: symbol).font(.system(size: 19, weight: .semibold)).foregroundStyle(skin.ink).frame(width: 46, height: 46).background(skin.raised, in: Circle()).contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .accessibilityLabel(name)
    }

    private var pages: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 20) {
                ForEach(Shell.Page.allCases, id: \.self) { p in
                    let on = shell.page == p
                    Button { Haptics.pick(); shell.page = p } label: {
                        Text(p.rawValue).font(.title2.weight(.bold)).foregroundStyle(on ? skin.ink : skin.ink2.opacity(0.75)).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }
}

struct WorkLine: View {
    let work: Library.Work
    @Environment(\.skin) private var skin
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(work.of > 0 ? "\(work.words), \(min(work.done + 1, work.of)) of \(work.of)" : "\(work.words)…").font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(skin.ink2)
            ProgressView(value: Double(work.done), total: Double(max(1, work.of))).tint(skin.accent)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Songs

/// A song in a list. The button at its end puts it in the queue: one tap, from anywhere.
struct SongRow: View, Equatable {
    let song: Song
    var number: Int?
    var numbered = false
    var current = false
    var playing = false
    var skin: Skin
    let play: () -> Void
    static func == (a: SongRow, b: SongRow) -> Bool { a.song == b.song && a.number == b.number && a.current == b.current && a.playing == b.playing && a.skin == b.skin && a.numbered == b.numbered }

    var body: some View {
        HStack(spacing: 0) {
            Button { Haptics.tap(); play() } label: {
                HStack(spacing: 12) {
                    if numbered {
                        ZStack {
                            if current { Playing(on: playing).colorMultiply(skin.accent) } else { Text(number.map(String.init) ?? "·").font(.body.monospacedDigit()).foregroundStyle(skin.ink2) }
                        }
                        .frame(minWidth: 28)
                    } else {
                        CoverView(id: song.cover).frame(width: 48, height: 48)
                            .overlay { if current { ZStack { Color.black.opacity(0.45); Playing(on: playing) } } }
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).font(.body.weight(current ? .semibold : .regular)).foregroundStyle(current ? skin.accent : skin.ink).lineLimit(1)
                        Text(numbered ? clock(song.seconds) : [song.artist, song.album].compactMap { $0 }.joined(separator: " · ").isEmpty ? song.artistName : [song.artist, song.album].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline).monospacedDigit().foregroundStyle(skin.ink2).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 60)
            }
            .buttonStyle(RowPress())
            .accessibilityLabel("\(song.title), \(song.artistName)\(current ? ", playing now" : "")")
            QueueButton(id: song.id, title: song.title, skin: skin)
        }
        .padding(.leading, 16).padding(.trailing, 6)
    }
}

struct QueueButton: View {
    let id: UUID, title: String, skin: Skin
    @Environment(Player.self) private var player
    @State private var added = 0
    @State private var fresh = false
    var body: some View {
        Button {
            Haptics.tap()
            player.add([id])
            added += 1
            fresh = true
        } label: {
            Image(systemName: fresh ? "checkmark" : "text.badge.plus")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(fresh ? skin.accent : skin.ink2)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 48, height: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .accessibilityLabel("Add \(title) to the queue")
        .task(id: added) {
            guard added > 0 else { return }
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { withAnimation { fresh = false } }
        }
    }
}

/// Rows of songs that play as one list.
struct SongRows: View {
    let songs: [Song]
    let source: String
    var album = false
    var numbered = false
    /// The whole list, when these are only a part of it.
    var all: [UUID]?
    var playlist: UUID?
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library
    @Environment(\.skin) private var skin

    var body: some View {
        let current = player.song?.id, playing = player.isPlaying
        ForEach(Array(songs.enumerated()), id: \.offset) { i, s in
            SongRow(song: s, number: album ? s.track : i + 1, numbered: numbered, current: s.id == current, playing: s.id == current && playing, skin: skin) {
                let list = all ?? songs.map(\.id)
                player.play(list, at: all == nil ? i : list.firstIndex(of: s.id) ?? 0, source: source, album: album, shuffle: false)
            }
            .equatable()
            .contextMenu { SongMenu(songs: [s.id], album: album ? nil : s.albumKey, artist: s, playlist: playlist) } preview: {
                // iOS shows this outside the app's own views, where nothing of theirs is known.
                CoverView(id: s.cover, large: true).frame(width: 260, height: 260).environment(library).environment(\.skin, skin)
            }
            .swipeActions(edge: .leading) { Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") { player.playNext([s.id]) }.tint(skin.accent) }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }
}

struct SongMenu: View {
    let songs: [UUID]
    var album: String?
    var artist: Song?
    var playlist: UUID?
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library
    @Environment(Shell.self) private var shell

    var body: some View {
        Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") { player.playNext(songs) }
        Button("Add to the queue", systemImage: "text.badge.plus") { player.add(songs) }
        Menu("Add to a playlist", systemImage: "music.note.list") {
            Button("New playlist…", systemImage: "plus") { shell.ask(.playlist(songs)) }
            ForEach(library.playlists) { p in Button(p.name) { library.change(p.id) { $0.songs += songs }; player.say("Saved in “\(p.name)”") } }
        }
        if album != nil || artist != nil {
            Divider()
            if let album { Button("Go to the album", systemImage: "square.stack") { shell.go(.album(album)) } }
            if let a = artist, let found = library.artists.first(where: { $0.songs.contains(a.id) }) { Button("Go to \(found.name)", systemImage: "music.microphone") { shell.go(.artist(found.id)) } }
        }
        Divider()
        if let playlist { Button("Take out of this playlist", systemImage: "minus.circle") { library.change(playlist) { p in p.songs.removeAll { songs.contains($0) } } } }
        Button("Delete from this iPhone…", systemImage: "trash", role: .destructive) { shell.ask(.delete(songs)) }
    }
}

private struct Room: ViewModifier {
    @Environment(Player.self) private var player
    func body(content: Content) -> some View { content.contentMargins(.bottom, player.song == nil ? 16 : 84, for: .scrollContent) }
}
extension View {
    /// Leaves room for the player at the bottom, and gives a list the ground of the moment.
    func overPlayer(_ skin: Skin) -> some View {
        modifier(Room()).scrollContentBackground(.hidden).background(skin.ground.ignoresSafeArea()).environment(\.defaultMinListRowHeight, 1)
    }
}

private struct SongsPage: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.skin) private var skin
    @AppStorage("order") private var newest = false

    var body: some View {
        let songs = library.songs, ids = songs.map(\.id)
        let groups = newest || songs.count < 40 ? [] : letters(songs)
        List {
            StartButtons { player.play(newest ? recent(songs).map(\.id) : ids, at: 0, source: "All songs", shuffle: false) } shuffle: { player.play(ids, at: nil, source: "All songs", shuffle: true) }
                .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 4)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            HStack {
                Text(count(songs.count, "song") + ", " + length(songs.reduce(0) { $0 + $1.seconds })).font(.subheadline).foregroundStyle(skin.ink2)
                Spacer()
                Button { Haptics.pick(); newest.toggle() } label: {
                    Label(newest ? "Newest first" : "A to Z", systemImage: "arrow.up.arrow.down").font(.subheadline.weight(.medium)).foregroundStyle(skin.accent).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Changes the order")
            }
            .padding(.horizontal, 20)
            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            if groups.isEmpty { SongRows(songs: newest ? recent(songs) : songs, source: "All songs") }
            else {
                ForEach(groups, id: \.0) { g in
                    Section { SongRows(songs: g.1, source: "All songs", all: ids) }.sectionIndexLabel(g.0).listSectionSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
        .listSectionSpacing(0)
        .listSectionIndexVisibility(groups.isEmpty ? .hidden : .visible)
        .overPlayer(skin)
    }
    private func recent(_ s: [Song]) -> [Song] { s.sorted { $0.added > $1.added } }
    private func letters(_ songs: [Song]) -> [(String, [Song])] {
        var out: [(String, [Song])] = []
        for s in songs {
            let c = s.title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).first.map { $0.isLetter ? String($0).uppercased() : "#" } ?? "#"
            if out.last?.0 == c { out[out.count - 1].1.append(s) }
            else if let i = out.firstIndex(where: { $0.0 == c }) { out[i].1.append(s) }
            else { out.append((c, [s])) }
        }
        return out
    }
}

// MARK: Albums, artists, playlists

struct AlbumGrid: View {
    let albums: [Album]
    @Environment(Shell.self) private var shell
    @Environment(\.skin) private var skin
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], alignment: .leading, spacing: 20) {
            ForEach(albums) { a in
                Button { shell.go(.album(a.id)) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        CoverView(id: a.cover, large: true).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).padding(.bottom, 5)
                        Text(a.name).font(.body.weight(.medium)).foregroundStyle(skin.ink).lineLimit(1)
                        Text(a.artist).font(.subheadline).foregroundStyle(skin.ink2).lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(Press(scale: 0.97))
                .contextMenu { SongMenu(songs: a.songs) }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 20)
    }
}

private struct AlbumsPage: View {
    @Environment(Library.self) private var library
    @Environment(\.skin) private var skin
    var body: some View {
        if library.albums.isEmpty { Quiet(symbol: "square.stack", words: "No albums yet", more: "Songs that name an album in their file are gathered here.") }
        else { ScrollView { AlbumGrid(albums: library.albums).padding(.top, 8) }.overPlayer(skin) }
    }
}

private struct ArtistsPage: View {
    @Environment(Library.self) private var library
    @Environment(\.skin) private var skin
    var body: some View {
        List(library.artists) { ArtistRow(artist: $0).plainRow() }.listStyle(.plain).overPlayer(skin)
    }
}
struct ArtistRow: View {
    let artist: Artist
    @Environment(Shell.self) private var shell
    @Environment(\.skin) private var skin
    var body: some View {
        Button { shell.go(.artist(artist.id)) } label: {
            HStack(spacing: 14) {
                CoverView(id: artist.cover).frame(width: 52, height: 52).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(artist.name).font(.body).foregroundStyle(skin.ink).lineLimit(1)
                    Text((artist.albums.isEmpty ? "" : count(artist.albums.count, "album") + ", ") + count(artist.songs.count, "song")).font(.subheadline).foregroundStyle(skin.ink2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(skin.ink2)
            }
            .frame(minHeight: 66)
            .padding(.horizontal, 20)
        }
        .buttonStyle(RowPress())
    }
}

private struct PlaylistsPage: View {
    @Environment(Library.self) private var library
    @Environment(Shell.self) private var shell
    @Environment(\.skin) private var skin
    var body: some View {
        List {
            Button { shell.ask(.playlist([])) } label: {
                HStack(spacing: 14) {
                    Image(systemName: "plus").font(.title3.weight(.semibold)).foregroundStyle(skin.accent).frame(width: 52, height: 52).background(skin.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Text("New playlist").foregroundStyle(skin.accent)
                    Spacer()
                }
                .frame(minHeight: 66).padding(.horizontal, 20)
            }
            .buttonStyle(RowPress())
            .plainRow()
            ForEach(library.playlists) { p in
                Button { shell.go(.playlist(p.id)) } label: {
                    HStack(spacing: 14) {
                        Quad(covers: covers(p)).frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).font(.body).foregroundStyle(skin.ink).lineLimit(1)
                            Text(count(p.songs.count, "song")).font(.subheadline).foregroundStyle(skin.ink2)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(skin.ink2)
                    }
                    .frame(minHeight: 66).padding(.horizontal, 20)
                }
                .buttonStyle(RowPress())
                .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { library.deletePlaylist(p.id) } }
                .plainRow()
            }
        }
        .listStyle(.plain)
        .overPlayer(skin)
    }
    private func covers(_ p: Playlist) -> [String] { Quad.pick(p.songs.compactMap { library.byID[$0]?.cover }) }
}

/// Up to four covers as one picture.
struct Quad: View {
    let covers: [String]
    var large = false
    @Environment(\.skin) private var skin
    static func pick(_ all: [String]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for c in all where seen.insert(c).inserted { out.append(c); if out.count == 4 { break } }
        return out.count == 4 ? out : Array(out.prefix(1))
    }
    var body: some View {
        if covers.count == 4 {
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow { CoverView(id: covers[0], large: large); CoverView(id: covers[1], large: large) }
                GridRow { CoverView(id: covers[2], large: large); CoverView(id: covers[3], large: large) }
            }
        } else if let c = covers.first { CoverView(id: c, large: large) }
        else { ZStack { skin.raised; Image(systemName: "music.note.list").foregroundStyle(skin.ink2) }.aspectRatio(1, contentMode: .fit) }
    }
}

extension View {
    func plainRow() -> some View { listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden) }
}

private struct Results: View {
    let words: String
    @Environment(Library.self) private var library
    @Environment(\.skin) private var skin
    var body: some View {
        let songs = library.search(words)
        let albums = library.albums.filter { $0.name.localizedStandardContains(words) }.prefix(4), artists = library.artists.filter { $0.name.localizedStandardContains(words) }.prefix(3)
        if songs.isEmpty, albums.isEmpty, artists.isEmpty { Quiet(symbol: "magnifyingglass", words: "Nothing found", more: "No song, album or artist has “\(words)” in its name.") }
        else {
            List {
                ForEach(artists) { ArtistRow(artist: $0).plainRow() }
                if !albums.isEmpty { AlbumGrid(albums: Array(albums)).padding(.vertical, 10).plainRow() }
                SongRows(songs: Array(songs.prefix(300)), source: "Search for “\(words)”")
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.immediately)
            .overPlayer(skin)
        }
    }
}

struct Quiet: View {
    let symbol: String, words: String, more: String
    @Environment(\.skin) private var skin
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 34, weight: .medium)).foregroundStyle(skin.ink2).padding(.bottom, 4)
            Text(words).font(.title3.weight(.semibold)).foregroundStyle(skin.ink)
            Text(more).font(.subheadline).foregroundStyle(skin.ink2).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 44)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: The pages behind

struct AlbumView: View {
    let id: String
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(Shell.self) private var shell
    @Environment(\.skin) private var skin
    var body: some View {
        if let a = library.albums.first(where: { $0.id == id }) {
            let songs = a.songs.compactMap { library.byID[$0] }
            List {
                VStack(spacing: 14) {
                    CoverView(id: a.cover, large: true).frame(maxWidth: 250).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    VStack(spacing: 4) {
                        Text(a.name).font(.title2.weight(.bold)).foregroundStyle(skin.ink).multilineTextAlignment(.center)
                        Button { if let f = library.artists.first(where: { $0.albums.contains(a.id) }) { shell.go(.artist(f.id)) } } label: { Text(a.artist).font(.body.weight(.medium)).foregroundStyle(skin.accent) }.buttonStyle(.plain)
                        Text([a.year.map(String.init), songs.first?.format.replacingOccurrences(of: "  ", with: " "), length(songs.reduce(0) { $0 + $1.seconds })].compactMap { $0 }.joined(separator: ", ")).font(.subheadline).foregroundStyle(skin.ink2)
                    }
                    StartButtons { player.play(a.songs, at: 0, source: a.name, album: true, shuffle: false) } shuffle: { player.play(a.songs, at: nil, source: a.name, album: true, shuffle: true) }
                }
                .padding(.horizontal, 20).padding(.bottom, 10).frame(maxWidth: .infinity).plainRow()
                let discs = Set(songs.map { $0.disc ?? 1 }).sorted()
                if discs.count > 1 {
                    ForEach(discs, id: \.self) { d in
                        Text("Disc \(d)").font(.subheadline.weight(.semibold)).foregroundStyle(skin.ink2).padding(.horizontal, 20).padding(.top, 12).plainRow()
                        SongRows(songs: songs.filter { ($0.disc ?? 1) == d }, source: a.name, album: true, numbered: true, all: a.songs)
                    }
                } else { SongRows(songs: songs, source: a.name, album: true, numbered: true) }
            }
            .listStyle(.plain)
            .overPlayer(skin)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Menu("More", systemImage: "ellipsis") { SongMenu(songs: a.songs) } } }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
        } else { Gone() }
    }
}

struct ArtistView: View {
    let id: String
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.skin) private var skin
    var body: some View {
        if let a = library.artists.first(where: { $0.id == id }) {
            let loose = a.songs.compactMap { library.byID[$0] }.filter { $0.albumKey == nil }
            List {
                VStack(alignment: .leading, spacing: 14) {
                    Text(a.name).font(.largeTitle.weight(.bold)).foregroundStyle(skin.ink).accessibilityAddTraits(.isHeader)
                    StartButtons { player.play(a.songs, at: 0, source: a.name, shuffle: false) } shuffle: { player.play(a.songs, at: nil, source: a.name, shuffle: true) }
                }
                .padding(.horizontal, 20).padding(.bottom, 14).plainRow()
                if !a.albums.isEmpty { AlbumGrid(albums: library.albums.filter { a.albums.contains($0.id) }).padding(.bottom, 14).plainRow() }
                SongRows(songs: loose, source: a.name)
            }
            .listStyle(.plain)
            .overPlayer(skin)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
        } else { Gone() }
    }
}

struct PlaylistView: View {
    let id: UUID
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(Shell.self) private var shell
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss
    @State private var editing = EditMode.inactive
    var body: some View {
        if let p = library.playlists.first(where: { $0.id == id }) {
            let songs = p.songs.compactMap { library.byID[$0] }
            List {
                VStack(spacing: 14) {
                    if editing == .inactive { Quad(covers: Quad.pick(songs.compactMap(\.cover)), large: true).frame(maxWidth: 210).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)) }
                    VStack(spacing: 4) {
                        Text(p.name).font(.title2.weight(.bold)).foregroundStyle(skin.ink).multilineTextAlignment(.center)
                        Text(songs.isEmpty ? "Hold a song and choose “Add to a playlist”" : count(songs.count, "song") + ", " + length(songs.reduce(0) { $0 + $1.seconds })).font(.subheadline).foregroundStyle(skin.ink2)
                    }
                    if !songs.isEmpty { StartButtons { player.play(p.songs, at: 0, source: p.name, shuffle: false) } shuffle: { player.play(p.songs, at: nil, source: p.name, shuffle: true) } }
                }
                .padding(.horizontal, 20).padding(.bottom, 10).frame(maxWidth: .infinity).plainRow()
                if editing == .active {
                    ForEach(Array(songs.enumerated()), id: \.offset) { _, s in Text(s.title).foregroundStyle(skin.ink).lineLimit(1).listRowBackground(Color.clear) }
                        .onMove { from, to in library.change(id) { $0.songs.move(fromOffsets: from, toOffset: to) } }
                        .onDelete { at in library.change(id) { $0.songs.remove(atOffsets: at) } }
                } else { SongRows(songs: songs, source: p.name, playlist: id) }
            }
            .environment(\.editMode, $editing)
            .listStyle(.plain)
            .overPlayer(skin)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if editing == .active { Button("Done") { withAnimation { editing = .inactive } } }
                    else {
                        Menu("More", systemImage: "ellipsis") {
                            if !songs.isEmpty {
                                Button("Add all to the queue", systemImage: "text.badge.plus") { player.add(p.songs) }
                                Button("Change the order", systemImage: "arrow.up.arrow.down") { withAnimation { editing = .active } }
                            }
                            Button("Rename…", systemImage: "pencil") { shell.ask(.rename(id), words: p.name) }
                            Button("Delete playlist", systemImage: "trash", role: .destructive) { dismiss(); library.deletePlaylist(id) }
                        }
                    }
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
        } else { Gone() }
    }
}

private struct Gone: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.skin) private var skin
    var body: some View { Quiet(symbol: "questionmark", words: "No longer here", more: "Its songs were taken out of the library.").background(skin.ground.ignoresSafeArea()) }
}

// MARK: Bringing music in

private struct EmptyLibrary: View {
    @Environment(Shell.self) private var shell
    @Environment(\.skin) private var skin
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Bring your music").font(.largeTitle.weight(.bold)).foregroundStyle(skin.ink).padding(.top, 30)
                Ways()
            }
            .padding(.horizontal, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// The ways music gets into the app.
struct Ways: View {
    @Environment(Shell.self) private var shell
    @Environment(\.skin) private var skin
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Button {
                Haptics.tap()
                // First the sheet goes, then the files come: two at once do not get along.
                let up = shell.sheet != nil
                shell.sheet = nil
                Task { if up { try? await Task.sleep(for: .milliseconds(550)) }; shell.choosing = true }
            } label: {
                Label("Choose files or a folder", systemImage: "folder").font(.headline).foregroundStyle(skin.onAccent).frame(maxWidth: .infinity, minHeight: 52).background(skin.accent, in: Capsule()).contentShape(Capsule())
            }
            .buttonStyle(Press(scale: 0.97))
            way("laptopcomputer", "From your Mac", "Open “Cue for iPhone” on the Mac and drop songs or whole folders on it.")
            way("dot.radiowaves.left.and.right", "With AirDrop", "Send songs to this iPhone and open them with Cue.")
            way("folder.badge.plus", "In the Files app", "Put songs in the folder “Cue” under On My iPhone. They appear here by themselves.")
            Text("Plays MP3, FLAC, AAC, ALAC, WAV and AIFF. Songs with copy protection from a music service cannot be played.").font(.footnote).foregroundStyle(skin.ink2)
        }
    }
    private func way(_ symbol: String, _ title: String, _ words: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 19, weight: .medium)).foregroundStyle(skin.accent).frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(skin.ink)
                Text(words).font(.subheadline).foregroundStyle(skin.ink2)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct AddMusicView: View {
    static let types: [UTType] = [.audio, .folder, UTType("org.xiph.flac"), UTType(filenameExtension: "opus"), UTType(filenameExtension: "ogg")].compactMap { $0 }
    @Environment(Shell.self) private var shell
    @Environment(Library.self) private var library
    @Environment(\.skin) private var skin
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Add music").font(.title2.weight(.bold)).foregroundStyle(skin.ink).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { shell.sheet = nil } label: { Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(skin.ink2).frame(width: 44, height: 44).background(skin.raised, in: Circle()).contentShape(Rectangle()) }.buttonStyle(Press()).accessibilityLabel("Close")
                }
                Ways()
                if !library.unreadable.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(library.unreadable.count == 1 ? "1 file cannot be played" : "\(library.unreadable.count) files cannot be played").font(.body.weight(.semibold)).foregroundStyle(skin.ink)
                        Text(library.unreadable.prefix(8).joined(separator: "\n")).font(.footnote).foregroundStyle(skin.ink2)
                    }
                }
            }
            .padding(22)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationBackground(skin.ground)
        .presentationDragIndicator(.visible)
    }
}
