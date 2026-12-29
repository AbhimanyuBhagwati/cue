import SwiftUI

@main struct CueApp: App {
    @State private var library: Library
    @State private var player: Player

    init() {
        // Tests begin with an empty queue and no playlists. Songs are never touched.
        if UserDefaults.standard.bool(forKey: "fresh") { for f in ["player.json", "playlists.json"] { try? FileManager.default.removeItem(at: Library.place.appending(path: f)) }; for k in ["look", "record", "order"] { UserDefaults.standard.removeObject(forKey: k) } }
        let l = Library()
        _library = State(initialValue: l)
        _player = State(initialValue: Player(l))
    }
    var body: some Scene {
        WindowGroup {
            RootView().environment(library).environment(player)
        }
    }
}
