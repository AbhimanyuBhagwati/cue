import SwiftUI
import UniformTypeIdentifiers

/// "Cue for iPhone": drop songs or folders on it and they are on the iPhone. One button gives the app its seven days again.
/// It runs Tools/phone.sh and says in plain words how far that is.
@MainActor @Observable final class Post {
    enum State: Equatable { case idle, busy(String, Double?), done(String), trouble(String) }
    var state = State.idle
    private(set) var until: Date?
    init() { readUntil() }
    /// Tools/phone.sh writes the date down whenever it puts the app on the iPhone.
    private func readUntil() { until = (try? String(contentsOfFile: project + "/build/until", encoding: .utf8)).flatMap { ISO8601DateFormatter().date(from: $0.trimmingCharacters(in: .whitespacesAndNewlines)) } }
    var ask: (urls: [URL], words: String)?
    private let project = Bundle.main.object(forInfoDictionaryKey: "CueProject") as? String ?? ""
    var busy: Bool { if case .busy = state { true } else { false } }

    private func run(_ arguments: [String], _ line: @escaping @MainActor (String) -> Void) async -> (Int32, [String]) {
        let script = project + "/Tools/phone.sh"
        guard FileManager.default.fileExists(atPath: script) else { return (1, ["The Cue folder is no longer at \(project). Make this app again with Tools/make-mac-app.sh from where it is now."]) }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [script] + arguments
        (p.standardOutput, p.standardError) = (out, out)
        do { try p.run() } catch { return (1, [error.localizedDescription]) }
        var said: [String] = []
        do { for try await l in out.fileHandleForReading.bytes.lines { said.append(l); line(l) } } catch {}
        await Task.detached { p.waitUntilExit() }.value
        return (p.terminationStatus, said)
    }
    private func trouble(_ said: [String]) -> State {
        let missing = said.filter { $0.hasPrefix("MISSING: ") }.map { String($0.dropFirst(9)) }
        if !missing.isEmpty { return .trouble(missing.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: "\n")) }
        if said.contains(where: { $0.hasPrefix("NOTHING") }) { return .trouble("There are no songs in that. Cue plays MP3, FLAC, AAC, ALAC, WAV and AIFF.") }
        return .trouble(said.last { $0.hasPrefix("FAILED") } ?? said.last ?? "It stopped without saying why.")
    }

    /// First it is counted. A lot is asked about, so that nobody sends a whole disk by accident.
    func send(_ urls: [URL]) {
        guard !busy, !urls.isEmpty else { return }
        state = .busy("Looking for the iPhone…", nil)
        Task {
            let (code, said) = await run(["send", "--count"] + urls.map(\.path)) { _ in }
            guard code == 0, let n = said.last(where: { $0.hasPrefix("COUNT ") })?.split(separator: " ").compactMap({ Int64($0) }), n.count == 3 else { return state = trouble(said) }
            if n[0] > 500 || n[1] > 4_000_000_000 {
                state = .idle
                ask = (urls, "\(n[0].formatted()) songs, \(n[1].formatted(.byteCount(style: .file)))")
            } else { await go(urls) }
        }
    }
    func sendAnyway() { guard let a = ask else { return }; ask = nil; state = .busy("Sending…", nil); Task { await go(a.urls) } }
    private func go(_ urls: [URL]) async {
        let (code, said) = await run(["send"] + urls.map(\.path)) { l in
            let w = l.split(separator: " ", maxSplits: 3).map(String.init)
            if w.first == "SENDING", w.count == 4, let done = Double(w[1]), let all = Double(w[2]) { self.state = .busy("Sending \(w[3])", max(0.03, done / max(1, all))) }
        }
        state = code == 0 ? .done((said.last { $0.hasPrefix("Sent") } ?? "Sent.") + "\nOpen Cue on the iPhone and look under Songs.") : trouble(said)
    }

    func renew() {
        guard !busy else { return }
        state = .busy("Looking for the iPhone…", 0.03)
        Task {
            let (code, said) = await run(["renew"]) { l in
                if l.hasPrefix("Building") { self.state = .busy("Preparing the app…", 0.25) }
                if l.hasPrefix("Installing") { self.state = .busy("Putting it on the iPhone. Your music stays where it is…", 0.85) }
            }
            guard code == 0 else { return state = trouble(said) }
            readUntil()
            state = .done("Cue is on your iPhone, and opens for seven more days.")
        }
    }
}

struct Window: View {
    let post: Post
    @State private var over = false
    @State private var choosing = false
    private let yellow = Color(red: 0.98, green: 0.78, blue: 0.25), ink = Color(red: 0.13, green: 0.11, blue: 0.08)

    var body: some View {
        VStack(spacing: 16) {
            Button { choosing = true } label: {
                VStack(spacing: 14) {
                    switch post.state {
                    case .busy(let words, let share):
                        ProgressView(value: share).progressViewStyle(.linear).tint(yellow).frame(width: 260)
                        Text(words).font(.body).lineLimit(2).multilineTextAlignment(.center)
                    default:
                        Image(systemName: over ? "arrow.down" : icon).font(.system(size: 40, weight: .medium)).foregroundStyle(yellow).contentTransition(.symbolEffect(.replace))
                        Text(title).font(.title2.weight(.semibold))
                        Text(words).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(yellow.opacity(over ? 0.22 : 0.08)) }
                .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(yellow.opacity(over ? 1 : 0.55), style: StrokeStyle(lineWidth: 2, dash: over ? [] : [7, 6])) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(post.busy)
            .dropDestination(for: URL.self) { urls, _ in post.send(urls); return true } isTargeted: { over = $0 }
            HStack {
                Text(post.until.map { $0 > .now ? "Cue opens until \($0.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()))." : "The seven days are over. Click Renew." } ?? "Apple lets the app open for seven days at a time.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Renew") { post.renew() }.controlSize(.large).disabled(post.busy)
            }
        }
        .padding(20)
        .frame(width: 480, height: 380)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.audio, .folder] + [UTType(filenameExtension: "flac")].compactMap { $0 }, allowsMultipleSelection: true) { r in if case .success(let u) = r { post.send(u) } }
        .confirmationDialog("Send \(post.ask?.words ?? "") to the iPhone?", isPresented: Binding { post.ask != nil } set: { if !$0 { post.ask = nil } }) {
            Button("Send") { post.sendAnyway() }
        }
        .onOpenURL { post.send([$0]) }
    }
    private var icon: String { switch post.state { case .done: "checkmark"; case .trouble: "exclamationmark"; default: "music.note" } }
    private var title: String { switch post.state { case .done: "Done"; case .trouble: "That did not work"; default: over ? "Let go" : "Drop songs or folders here" } }
    private var words: String { switch post.state { case .done(let w), .trouble(let w): w; default: "Or click to choose. They go straight to Cue on your iPhone." } }
}

@MainActor final class Keeper: NSObject, NSApplicationDelegate {
    let post = Post()
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    /// Songs dropped on the icon.
    func application(_ a: NSApplication, open urls: [URL]) { post.send(urls) }
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply { post.busy ? .terminateCancel : .terminateNow }
}
@main struct CueForIPhone: App {
    @NSApplicationDelegateAdaptor private var keeper: Keeper
    var body: some Scene { SwiftUI.Window("Cue for iPhone", id: "main") { Window(post: keeper.post) }.windowResizability(.contentSize) }
}
