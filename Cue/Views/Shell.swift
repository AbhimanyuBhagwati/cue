import SwiftUI

/// Where one is in the app, and the one sheet or question that can be up at a time.
@MainActor @Observable final class Shell {
    enum Place: Hashable { case album(String), artist(String), playlist(UUID) }
    enum Page: String, CaseIterable { case songs = "Songs", albums = "Albums", artists = "Artists", playlists = "Playlists" }
    enum Face { case cover, sound, queue }
    enum Sheet: Int, Identifiable { case add, look; var id: Int { rawValue } }
    enum Ask: Equatable { case delete([UUID]), playlist([UUID]), rename(UUID), preset }

    var page = Page.songs
    var path: [Place] = []
    var open = false
    var face = Face.cover
    var sheet: Sheet?
    var ask: Ask?
    var choosing = false
    var words = ""        // what is typed in a question

    /// How the app looks, and whether the player shows a record in place of the cover. Kept between starts.
    var look = Look(rawValue: UserDefaults.standard.string(forKey: "look") ?? "") ?? .cover {
        didSet { UserDefaults.standard.set(look.rawValue, forKey: "look"); dress() }
    }
    var record = UserDefaults.standard.bool(forKey: "record") { didSet { UserDefaults.standard.set(record, forKey: "record") } }

    /// As the iPhone itself is set, whatever the look of the app.
    var phoneIsDark: Bool { UIApplication.shared.connectedScenes.contains { ($0 as? UIWindowScene)?.traitCollection.userInterfaceStyle == .dark } }
    /// Menus, questions and the keyboard go with the look too.
    func dress() {
        for s in UIApplication.shared.connectedScenes { for w in (s as? UIWindowScene)?.windows ?? [] { w.overrideUserInterfaceStyle = look.dark.map { $0 ? .dark : .light } ?? .unspecified } }
    }

    func go(_ p: Place) {
        withAnimation(Move.sheet) { open = false }
        if path.last != p { path.append(p) }
    }
    func ask(_ a: Ask, words: String = "") { self.words = words; ask = a }
}

struct RootView: View {
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library
    @State private var shell = Shell()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let skin = Skin(player.song?.tint ?? .none, shell.look)
        @Bindable var shell = shell
        ZStack {
            NavigationStack(path: $shell.path) {
                HomeView()
                    .navigationDestination(for: Shell.Place.self) { p in
                        switch p {
                        case .album(let id): AlbumView(id: id)
                        case .artist(let id): ArtistView(id: id)
                        case .playlist(let id): PlaylistView(id: id)
                        }
                    }
            }
            PlayerSheet()
            NoticeView()
        }
        .environment(shell)
        .environment(\.skin, skin)
        .tint(skin.accent)
        .animation(.easeInOut(duration: 0.5), value: skin)
        .sheet(item: $shell.sheet) { s in
            Group { if s == .add { AddMusicView() } else { LookView() } }.environment(shell).environment(\.skin, skin).tint(skin.accent)
        }
        .fileImporter(isPresented: $shell.choosing, allowedContentTypes: AddMusicView.types, allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { bring(urls, play: false) }
        }
        .modifier(Questions(shell: shell))
        .onOpenURL { bring([$0], play: true) }
        .onChange(of: phase, initial: true) { _, now in
            if now == .active { library.look(); player.waves.everything(library.songs) }
            if now == .background { player.keepNow(); player.waves.everything(nil) }
        }
        .onChange(of: library.ready) { player.waves.everything(library.songs) }
        .onChange(of: library.songs.count) { if phase == .active { player.waves.everything(library.songs) } }
        .onAppear { shell.dress(); Demo.start(shell, player, library) }
    }

    private func bring(_ urls: [URL], play: Bool) {
        Task {
            let paths = await library.bring(urls)
            guard !paths.isEmpty else { return }
            Haptics.done()
            // It takes a moment until the songs are read.
            for _ in 0..<100 {
                if paths.allSatisfy({ library.song(at: $0) != nil }) || (library.work == nil && library.song(at: paths[0]) != nil) { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            let songs = paths.compactMap { library.song(at: $0)?.id }
            if play, !songs.isEmpty { player.play(songs, at: 0, source: "Opened files") } else { player.say(songs.isEmpty ? "Nothing new" : "\(count(songs.count, "song")) in your library") }
        }
    }
}

/// Questions and messages, one at a time.
private struct Questions: ViewModifier {
    let shell: Shell
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library

    private func when(_ test: @escaping (Shell.Ask) -> Bool) -> Binding<Bool> {
        Binding { shell.ask.map(test) ?? false } set: { if !$0 { shell.ask = nil } }
    }
    func body(content: Content) -> some View {
        @Bindable var shell = shell
        let ids: [UUID] = { if case .delete(let i) = shell.ask { i } else { [] } }()
        content
            .alert(ids.count == 1 ? "Delete “\(library.byID[ids[0]]?.title ?? "this song")”?" : "Delete \(ids.count) songs?", isPresented: when { if case .delete = $0 { true } else { false } }) {
                Button("Delete", role: .destructive) { library.delete(Set(ids)) }
                Button("Keep", role: .cancel) {}
            } message: { Text("The \(ids.count == 1 ? "file goes" : "files go") from this iPhone. This cannot be undone.") }
            .alert(title, isPresented: when { if case .delete = $0 { false } else { true } }) {
                TextField("Name", text: $shell.words)
                Button("Save") { named(shell.ask) }
                Button("Cancel", role: .cancel) {}
            }
            .alert("That did not work", isPresented: Binding { library.trouble != nil } set: { if !$0 { library.trouble = nil } }) { Button("OK") {} } message: { Text(library.trouble ?? "") }
    }
    private var title: String {
        switch shell.ask { case .rename: "Rename playlist"; case .preset: "Name this sound"; default: "New playlist" }
    }
    private func named(_ ask: Shell.Ask?) {
        let words = shell.words.trimmingCharacters(in: .whitespaces)
        switch ask {
        case .playlist(let songs):
            let p = library.makePlaylist(words, songs)
            player.say(songs.isEmpty ? "Made “\(p.name)”" : "Saved in “\(p.name)”")
        case .rename(let id): if !words.isEmpty { library.change(id) { $0.name = words } }
        case .preset: player.savePreset(words.isEmpty ? "My sound" : words)
        default: break
        }
    }
}

/// A line that says what just happened, and goes by itself.
struct NoticeView: View {
    @Environment(Player.self) private var player
    @Environment(Shell.self) private var shell
    @Environment(\.skin) private var skin
    var body: some View {
        VStack {
            if !shell.open { Spacer() }
            if let n = player.notice {
                HStack(spacing: 14) {
                    Text(n.words).lineLimit(2)
                    if n.undo { Button("Undo") { player.undo() }.fontWeight(.bold).foregroundStyle(skin.ground).padding(.vertical, 6) }
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(skin.ground)
                .padding(.horizontal, 18).padding(.vertical, 11)
                .background(skin.ink, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.horizontal, 24)
                .transition(.move(edge: shell.open ? .top : .bottom).combined(with: .opacity))
                .task(id: n.id) {
                    UIAccessibility.post(notification: .announcement, argument: n.words)
                    try? await Task.sleep(for: .seconds(n.undo ? 5 : 1.9))
                    if !Task.isCancelled, player.notice?.id == n.id { player.notice = nil }
                }
            }
            if shell.open { Spacer() }
        }
        .padding(.bottom, shell.open ? 0 : 76)
        .padding(.top, 4)
        .animation(Move.quick, value: player.notice)
        .allowsHitTesting(player.notice?.undo ?? false)
        .ignoresSafeArea(.keyboard)
    }
}

/// A starting point for tests and pictures, from launch arguments. Everything after that is tapped.
enum Demo {
    @MainActor static func start(_ shell: Shell, _ player: Player, _ library: Library) {
        let d = UserDefaults.standard
        guard let what = d.string(forKey: "demo") else { return }
        Task {
            while !library.ready { try? await Task.sleep(for: .milliseconds(50)) }
            for word in what.split(separator: ",") {
                switch word {
                case "play": if let a = library.albums.first(where: { $0.songs.count > 2 }) { player.play(a.songs, at: 0, source: a.name, album: true) }
                case "add": player.add(library.songs.suffix(2).map(\.id))
                case "seek": player.seek((player.song?.seconds ?? 0) * 0.4)
                case "open": shell.open = true
                case "queue": shell.face = .queue
                case "sound": shell.face = .sound
                case "record": shell.record = true
                case "cover": shell.record = false
                case "looks": shell.sheet = .look
                case let l where Look(rawValue: "\(l.dropFirst(5))") != nil && l.hasPrefix("look-"): shell.look = Look(rawValue: "\(l.dropFirst(5))")!
                case "albums": shell.page = .albums
                case "artists": shell.page = .artists
                case "playlists": shell.page = .playlists
                case "album": if let a = library.albums.first(where: { $0.songs.count > 2 }) { shell.path = [.album(a.id)] }
                case "bass": var t = player.tone; t.bands = Preset.own[6].bands; t.space = 0.4; t.speed = 1; player.set(t)
                default: break
                }
            }
        }
    }
}

/// While the player covers everything, the list behind it is hidden: VoiceOver does not visit a hidden view, and the iPhone does
/// not draw what nobody sees. The UI tests cannot check this, they list hidden things as well.
struct Curtain: UIViewRepresentable {
    let down: Bool
    final class Keeper { weak var list: UIView? }
    func makeCoordinator() -> Keeper { Keeper() }
    func makeUIView(context: Context) -> UIView { let v = UIView(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v: UIView, context: Context) {
        let down = down, keeper = context.coordinator
        func draw() {
            if keeper.list == nil { keeper.list = Self.stack(v.window?.rootViewController)?.view }
            keeper.list?.isHidden = down
        }
        // At the first moment it does not hang in a window yet.
        if v.window != nil { draw() } else { DispatchQueue.main.async { draw() } }
    }
    static func dismantleUIView(_ v: UIView, coordinator: Keeper) { coordinator.list?.isHidden = false }
    private static func stack(_ c: UIViewController?) -> UINavigationController? {
        guard let c else { return nil }
        if let n = c as? UINavigationController { return n }
        for k in c.children { if let n = stack(k) { return n } }
        return nil
    }
}
