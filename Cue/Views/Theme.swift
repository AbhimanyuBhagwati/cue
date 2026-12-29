import SwiftUI

/// The colours of the moment. They come from the cover of the song that plays.
struct Skin: Equatable {
    let tint: Tint, look: Look
    init(_ tint: Tint, _ look: Look = .cover) { (self.tint, self.look) = (tint, look) }

    var ground: Color { color(\.ground) }
    var raised: Color { color(\.raised) }
    var line: Color { color(\.line) }
    var ink: Color { color(\.ink) }
    var ink2: Color { color(\.ink2) }
    var accent: Color { color(\.accent) }
    var onAccent: Color { color(\.onAccent) }

    private func color(_ which: KeyPath<Palette.Numbers, Palette.RGB>) -> Color {
        let l = Palette.numbers(tint, look: look, dark: false)[keyPath: which], d = Palette.numbers(tint, look: look, dark: true)[keyPath: which]
        return Color(uiColor: UIColor { t in let c = t.userInterfaceStyle == .dark ? d : l; return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1) })
    }
}
extension EnvironmentValues { @Entry var skin = Skin(.none) }

enum Move {
    static let sheet = Animation.spring(response: 0.42, dampingFraction: 0.88)
    static let quick = Animation.spring(response: 0.28, dampingFraction: 0.86)
}
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func pick() { UISelectionFeedbackGenerator().selectionChanged() }
    static func done() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

func clock(_ s: Double) -> String {
    let t = Int(max(0, s.isFinite ? s : 0))
    return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
}
func length(_ s: Double) -> String {
    let m = Int((s / 60).rounded())
    return m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(max(1, m)) min"
}
func count(_ n: Int, _ one: String) -> String { n == 1 ? "1 \(one)" : "\(n.formatted()) \(one)s" }

/// Covers in memory. What was shown a moment ago is there at once, without a flash.
final class Pictures: @unchecked Sendable {
    static let shared = Pictures()
    private let cache: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.totalCostLimit = 60_000_000; return c }()
    func now(_ url: URL) -> UIImage? { cache.object(forKey: url.path as NSString) }
    func load(_ url: URL) async -> UIImage? {
        if let i = now(url) { return i }
        guard let i = await Task.detached(priority: .userInitiated, operation: { UIImage(contentsOfFile: url.path)?.preparingForDisplay() }).value else { return nil }
        cache.setObject(i, forKey: url.path as NSString, cost: Int(i.size.width * i.size.height * i.scale * i.scale * 4))
        return i
    }
}

struct CoverView: View {
    let id: String?
    var large = false
    @Environment(Library.self) private var library
    @Environment(\.skin) private var skin
    @State private var shown: (id: String, image: UIImage)?

    var body: some View {
        let url = id.map { library.covers.file($0, small: !large) }
        let small = id.flatMap { large ? Pictures.shared.now(library.covers.file($0, small: true)) : nil }
        let ready = url.flatMap { Pictures.shared.now($0) } ?? (shown?.id == id ? shown?.image : nil) ?? small ?? shown?.image
        ZStack {
            Rectangle().fill(skin.raised)
            if let ready { Image(uiImage: ready).resizable().aspectRatio(contentMode: .fill) }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipped()
        .task(id: id) {
            guard let id, let url, let i = await Pictures.shared.load(url), !Task.isCancelled else { return }
            shown = (id, i)
        }
        .accessibilityHidden(true)
    }
}

/// Three bars that move while music plays, over the cover of the song that is heard.
struct Playing: View {
    let on: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !on)) { t in
            let s = t.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<3, id: \.self) { i in
                    Capsule().frame(width: 3, height: on ? 6 + 10 * abs(sin(s * [2.7, 3.9, 3.2][i] + Double(i) * 1.3)) : 4)
                }
            }
            .frame(width: 20, height: 18)
        }
        .foregroundStyle(.white)
        .accessibilityHidden(true)
    }
}

/// Buttons answer the finger at once.
struct Press: ButtonStyle {
    var scale = 0.92
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: 0.13), value: configuration.isPressed)
    }
}
struct RowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).opacity(configuration.isPressed ? 0.5 : 1).animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The two ways to start a list.
struct StartButtons: View {
    let play: () -> Void, shuffle: () -> Void
    @Environment(\.skin) private var skin
    var body: some View {
        HStack(spacing: 10) {
            button("Play", "play.fill", skin.accent, skin.onAccent, play)
            button("Shuffle", "shuffle", skin.raised, skin.ink, shuffle)
        }
    }
    private func button(_ name: String, _ symbol: String, _ ground: Color, _ ink: Color, _ act: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); act() } label: {
            Label(name, systemImage: symbol).font(.headline).foregroundStyle(ink).frame(maxWidth: .infinity, minHeight: 48).background(ground, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(Press(scale: 0.97))
    }
}
