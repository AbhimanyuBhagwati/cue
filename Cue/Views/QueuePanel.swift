import SwiftUI
import UIKit

/// What comes next. The handle moves a song, a tap plays it, a swipe takes it out.
struct QueuePanel: View {
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library
    @Environment(\.skin) private var skin
    var body: some View {
        let q = player.queue
        VStack(spacing: 0) {
            HStack {
                Text(q.ahead.isEmpty ? "Queue" : "Next, \(count(q.ahead.count, "song"))").font(.headline).foregroundStyle(skin.ink).contentTransition(.numericText()).accessibilityAddTraits(.isHeader)
                Spacer()
                if !q.ahead.isEmpty, !(q.mode == .all && q.ahead.count == 1) {
                    Button { Haptics.tap(); player.clear() } label: { Text("Clear").font(.subheadline.weight(.semibold)).foregroundStyle(skin.accent).padding(.horizontal, 6).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
                        .buttonStyle(Press())
                        .accessibilityLabel("Clear the queue")
                }
            }
            .frame(height: 44)
            .padding(.leading, 22).padding(.trailing, 16)
            if q.ahead.isEmpty {
                Quiet(symbol: "text.badge.plus", words: "Nothing comes after this", more: "The button beside every song in the library puts it here.")
            } else {
                QueueList(entries: q.ahead, mine: q.mine, source: q.source, skin: skin, library: library) { player.jump(to: $0) } remove: { player.remove($0) } arrange: { player.arrange($0, mine: $1) }
                    .mask { VStack(spacing: 0) { Rectangle(); LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 18) } }
            }
        }
    }
}

/// A list from UIKit: there the handles work at once, with the swipes, and the list moves along when a song is carried to its edge.
private struct QueueList: UIViewRepresentable {
    let entries: [Entry], mine: Int, source: String, skin: Skin
    let library: Library
    let play: (UUID) -> Void, remove: (UUID) -> Void, arrange: ([UUID], Int) -> Void

    enum Item: Hashable, Sendable { case entry(UUID), line }

    @MainActor final class Boss: NSObject, UICollectionViewDelegate {
        var view: QueueList
        var data: UICollectionViewDiffableDataSource<Int, Item>!
        var shown: [Item] = [], songs: [UUID: UUID] = [:]
        var look: (Skin, String)?
        init(_ v: QueueList) { view = v }

        func collectionView(_ c: UICollectionView, didSelectItemAt i: IndexPath) {
            c.deselectItem(at: i, animated: true)
            if case .entry(let id) = data.itemIdentifier(for: i) { Haptics.tap(); view.play(id) }
        }
        func collectionView(_ c: UICollectionView, shouldSelectItemAt i: IndexPath) -> Bool { data.itemIdentifier(for: i) != .line }
        func collectionView(_ c: UICollectionView, shouldHighlightItemAt i: IndexPath) -> Bool { data.itemIdentifier(for: i) != .line }
    }
    func makeCoordinator() -> Boss { Boss(self) }

    func makeUIView(context: Context) -> UICollectionView {
        let boss = context.coordinator
        var look = UICollectionLayoutListConfiguration(appearance: .plain)
        look.showsSeparators = false
        look.backgroundColor = .clear
        look.trailingSwipeActionsConfigurationProvider = { [weak boss] i in
            guard let boss, case .entry(let id) = boss.data.itemIdentifier(for: i) else { return nil }
            let a = UIContextualAction(style: .destructive, title: "Remove") { _, _, done in boss.view.remove(id); done(true) }
            return UISwipeActionsConfiguration(actions: [a])
        }
        let c = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: look))
        c.backgroundColor = .clear
        c.delegate = boss
        c.contentInset.bottom = 14
        c.accessibilityIdentifier = "queue"
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak boss] cell, _, item in
            guard let boss else { return }
            var ground = UIBackgroundConfiguration.clear()
            let skin = boss.view.skin
            ground.backgroundColorTransformer = nil
            cell.configurationUpdateHandler = { cell, state in
                ground.backgroundColor = state.cellDropState != .none || state.isHighlighted || state.cellDragState != .none ? UIColor(skin.raised) : .clear
                cell.backgroundConfiguration = ground
            }
            switch item {
            case .line:
                cell.contentConfiguration = UIHostingConfiguration {
                    Text(boss.view.source.isEmpty ? "After that" : "After that, from \(boss.view.source)").font(.subheadline.weight(.semibold)).foregroundStyle(skin.ink2).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }.margins(.horizontal, 22).margins(.top, 12).margins(.bottom, 4)
                cell.accessories = []
            case .entry(let id):
                let song = boss.songs[id].flatMap { boss.view.library.byID[$0] }
                cell.contentConfiguration = UIHostingConfiguration {
                    HStack(spacing: 12) {
                        CoverView(id: song?.cover).frame(width: 42, height: 42).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(song?.title ?? "").font(.body).foregroundStyle(skin.ink).lineLimit(1)
                            Text(song?.artistName ?? "").font(.footnote).foregroundStyle(skin.ink2).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .environment(boss.view.library).environment(\.skin, skin)
                }.margins(.leading, 22).margins(.trailing, 4).margins(.vertical, 6)
                cell.accessories = [.reorder(displayed: .always, options: .init(tintColor: UIColor(skin.ink2)))]
                cell.accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Remove from the queue") { [weak boss] _ in boss?.view.remove(id); return true }]
            }
        }
        boss.data = .init(collectionView: c) { c, i, item in c.dequeueConfiguredReusableCell(using: cell, for: i, item: item) }
        boss.data.reorderingHandlers.canReorderItem = { $0 != .line }
        boss.data.reorderingHandlers.didReorder = { [weak boss] t in
            guard let boss else { return }
            let items = t.finalSnapshot.itemIdentifiers, ids = items.compactMap { if case .entry(let id) = $0 { id } else { nil } }
            let line = items.firstIndex(of: .line)
            boss.shown = items
            Haptics.pick()
            boss.view.arrange(ids, line ?? 0)
        }
        return c
    }

    func updateUIView(_ c: UICollectionView, context: Context) {
        let boss = context.coordinator, first = boss.look == nil
        boss.view = self
        boss.songs = Dictionary(entries.map { ($0.id, $0.song) }, uniquingKeysWith: { a, _ in a })
        var items = entries.map { Item.entry($0.id) }
        if mine > 0, mine < items.count { items.insert(.line, at: mine) }
        let repaint = boss.look.map { $0.0 != skin || $0.1 != source } ?? false
        boss.look = (skin, source)
        guard items != boss.shown || repaint else { return }
        // A few changes move; a wholly new queue is simply there.
        let small = !first && abs(items.count - boss.shown.count) < 30 && items.count < 3000
        boss.shown = items
        var s = NSDiffableDataSourceSnapshot<Int, Item>()
        s.appendSections([0])
        s.appendItems(items)
        if repaint { s.reconfigureItems(items) }
        boss.data.apply(s, animatingDifferences: small)
    }
}
