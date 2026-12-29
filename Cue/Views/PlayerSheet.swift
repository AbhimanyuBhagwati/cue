import AVKit
import SwiftUI

/// The player. Small, it is a bar at the bottom; a tap or a pull makes it the whole screen. One cover moves through all of it.
struct PlayerSheet: View {
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library
    @Environment(Shell.self) private var shell
    @Environment(\.skin) private var skin
    @State private var pull: CGFloat = 0      // how far a finger has pulled the open player down
    @State private var slide: CGFloat = 0     // or the cover to a side
    @State private var way: Axis?

    var body: some View {
        GeometryReader { g in
            if let song = player.song {
                let safe = g.safeAreaInsets, size = CGSize(width: g.size.width, height: g.size.height + safe.top + safe.bottom)
                SheetBody(p: shell.open ? 1 - min(1, max(0, pull / size.height)) : 0, f: shell.face == .cover ? 0 : 1, r: shell.record ? 1 : 0, song: song, face: shell.face, playing: player.isPlaying, size: size, top: safe.top, bottom: max(10, safe.bottom), slide: slide, skin: skin, drag: AnyGesture(drag(size).map { _ in }))
                    .frame(width: size.width, height: size.height)
                    .offset(y: -safe.top)
            }
        }
        .ignoresSafeArea(.keyboard)
        .transition(.move(edge: .bottom))
        .animation(Move.sheet, value: player.song == nil)
        .onChange(of: shell.open) { if !shell.open { pull = 0 } }
    }

    /// Down closes, up opens, to the side is another song.
    private func drag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { v in
                if way == nil { way = abs(v.translation.width) > abs(v.translation.height) ? .horizontal : .vertical }
                if way == .vertical, shell.open { pull = max(0, v.translation.height - 12) }
                if way == .horizontal { slide = v.translation.width }
            }
            .onEnded { v in
                defer { way = nil }
                if way == .vertical {
                    let far = v.predictedEndTranslation.height
                    withAnimation(Move.sheet) {
                        if shell.open { if far > size.height * 0.28 { shell.open = false } } else if far < -40 { shell.open = true }
                        pull = 0
                    }
                } else if way == .horizontal {
                    let far = v.predictedEndTranslation.width
                    if abs(far) > 130 { Haptics.tap(); far < 0 ? player.next() : (player.queue.past.isEmpty ? player.seek(0) : back()) }
                    withAnimation(Move.quick) { slide = 0 }
                }
            }
    }
    private func back() { player.seek(0); player.previous() }
}

/// Everything that depends on how far the player is open (`p`), whether the cover is large or small (`f`), and whether it is a record (`r`).
private struct SheetBody: View, Animatable {
    var p: Double, f: Double, r: Double
    let song: Song, face: Shell.Face, playing: Bool
    let size: CGSize, top: CGFloat, bottom: CGFloat
    var slide: CGFloat
    let skin: Skin
    let drag: AnyGesture<Void>
    @Environment(Shell.self) private var shell

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, CGFloat>> {
        get { .init(.init(p, r), .init(f, slide)) }
        set { (p, r, f, slide) = (newValue.first.first, newValue.first.second, newValue.second.first, newValue.second.second) }
    }
    static let bar: CGFloat = 60, controls: CGFloat = 226, title: CGFloat = 98, head: CGFloat = 48, small: CGFloat = 56

    var body: some View {
        let q = min(1.02, max(0, p))
        let mini = CGRect(x: 10, y: size.height - bottom - Self.bar + (bottom > 12 ? 8 : 0), width: size.width - 20, height: Self.bar)
        let box = mix(mini, CGRect(origin: .zero, size: size), q)
        let area = size.height - top - Self.head - Self.controls - Self.title - bottom, side = max(80, min(size.width - 48, area - 20))
        let big = CGRect(x: (size.width - side) / 2, y: top + Self.head + (area - side) / 2, width: side, height: side)
        let art = mix(CGRect(x: 8, y: 8, width: 44, height: 44), mix(big, CGRect(x: 22, y: top + Self.head + 2, width: Self.small, height: Self.small), f), q)
        // How much of a record it is: only when the player is open and the cover large.
        let k = min(1, max(0, r)) * (1 - min(1, max(0, f))) * min(1, max(0, (q - 0.4) / 0.6)), label = art.width * lerp(1, RecordView.label, k)
        let shown = p >= 1 && f < 0.5, along = slide * (q > 0.5 ? 1 - f * 0.8 : 0.35)
        let shape = RoundedRectangle(cornerRadius: q >= 1 ? 0 : lerp(Self.bar / 2, 54, min(1, q * 2)), style: .continuous)

        ZStack(alignment: .topLeading) {
            Curtain(down: p >= 1).allowsHitTesting(false).accessibilityHidden(true)
            // The list fades out beneath the bar, so that no half letters look out from under it.
            LinearGradient(colors: [skin.ground.opacity(0), skin.ground.opacity(0.94)], startPoint: .top, endPoint: .init(x: 0.5, y: 0.62))
                .frame(height: size.height - mini.minY + 26)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .opacity(1 - q)
                .allowsHitTesting(false)
            Color.black.opacity(0.35 * q).allowsHitTesting(q > 0.5)
            ZStack(alignment: .topLeading) {
                if q < 1 { Color.clear.glassEffect(.regular.tint(skin.ground.opacity(0.72)), in: shape) }
                skin.ground.opacity(min(1, q * 5))
                if skin.look.glows, q > 0.5, f < 1 {
                    Glow(cover: song.cover, side: side * (1 - 0.14 * k), on: shown)
                        .frame(width: side, height: side)
                        .offset(x: big.minX + along, y: big.minY)
                        .opacity((q - 0.5) * 2 * (1 - f))
                }
                if q > 0 {
                    FullPlayer(song: song, face: face, skin: skin, top: top, bottom: bottom, drag: drag)
                        .equatable()
                        .frame(width: size.width, height: size.height)
                        .opacity(min(1, max(0, (q - 0.35) / 0.5)))
                        .allowsHitTesting(q > 0.95)
                }
                if q < 0.5 {
                    MiniPlayer(song: song, playing: playing, skin: skin).equatable()
                        .frame(width: mini.width, height: mini.height)
                        .offset(x: q == 0 ? slide * 0.35 : 0)
                        .opacity(1 - q * 5)
                        .contentShape(Rectangle())
                        .onTapGesture { Haptics.tap(); withAnimation(Move.sheet) { shell.open = true } }
                        .gesture(drag)
                        .allowsHitTesting(q < 0.05)
                }
                if k > 0 {
                    RecordView(side: side, song: song, skin: skin, shown: shown)
                        .scaleEffect(0.8 + 0.2 * k)
                        .opacity(min(1, k * 1.6))
                        .offset(x: art.midX - side / 2 + along, y: art.midY - side / 2)
                        .allowsHitTesting(false)
                }
                Turning(on: k > 0, amount: k) {
                    CoverView(id: song.cover, large: true)
                        .overlay { if k > 0 { Circle().fill(skin.ground).frame(width: 9, height: 9).opacity(k) } }
                        .frame(width: label, height: label)
                        .clipShape(RoundedRectangle(cornerRadius: lerp(lerp(22, lerp(18, 10, f), q), label / 2, k), style: k > 0.5 ? .circular : .continuous))
                }
                .shadow(color: .black.opacity(0.22 * q * (1 - f) * (1 - k)), radius: 24, y: 12)
                .offset(x: art.midX - label / 2 + along, y: art.midY - label / 2)
                .allowsHitTesting(false)
                if k > 0 {
                    Arm(side: side, song: song, skin: skin)
                        .opacity(max(0, k * 2 - 1))
                        .offset(x: art.midX - side / 2 + along, y: art.midY - side / 2)
                }
            }
            .frame(width: box.width, height: box.height, alignment: .topLeading)
            .clipShape(shape)
            .offset(x: box.minX, y: box.minY)
        }
    }
    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat { a + (b - a) * t }
    private func mix(_ a: CGRect, _ b: CGRect, _ t: Double) -> CGRect { CGRect(x: lerp(a.minX, b.minX, t), y: lerp(a.minY, b.minY, t), width: lerp(a.width, b.width, t), height: lerp(a.height, b.height, t)) }
}

private struct MiniPlayer: View, Equatable {
    let song: Song, playing: Bool, skin: Skin
    @Environment(Player.self) private var player
    @Environment(Shell.self) private var shell
    static func == (a: MiniPlayer, b: MiniPlayer) -> Bool { a.song == b.song && a.playing == b.playing && a.skin == b.skin }
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title).font(.subheadline.weight(.semibold)).foregroundStyle(skin.ink).lineLimit(1)
                Text(song.artistName).font(.footnote).foregroundStyle(skin.ink2).lineLimit(1)
            }
            .padding(.leading, 64)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(song.title), \(song.artistName)")
            .accessibilityHint("Opens the player")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("mini")
            Spacer(minLength: 4)
            Button { Haptics.tap(); player.toggle() } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 21)).foregroundStyle(skin.ink).contentTransition(.symbolEffect(.replace)).frame(width: 50, height: 58).contentShape(Rectangle())
            }
            .accessibilityLabel(playing ? "Pause" : "Play")
            Button { Haptics.tap(); player.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 18)).foregroundStyle(skin.ink).frame(width: 50, height: 58).contentShape(Rectangle())
            }
            .accessibilityLabel("Next song")
            .padding(.trailing, 6)
        }
        .buttonStyle(Press())
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

private struct FullPlayer: View, Equatable {
    let song: Song, face: Shell.Face, skin: Skin
    let top: CGFloat, bottom: CGFloat
    let drag: AnyGesture<Void>
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library
    @Environment(Shell.self) private var shell
    static func == (a: FullPlayer, b: FullPlayer) -> Bool { a.song == b.song && a.face == b.face && a.skin == b.skin && a.top == b.top && a.bottom == b.bottom }

    var body: some View {
        VStack(spacing: 0) {
            head.frame(height: SheetBody.head)
            ZStack(alignment: .top) {
                if face == .cover { cover.transition(.opacity) }
                else {
                    VStack(spacing: 10) {
                        compact
                        if face == .queue { QueuePanel() } else { SoundPanel() }
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxHeight: .infinity)
            VStack(spacing: 0) {
                Scrubber(song: song, skin: skin).frame(height: 72)
                Transport(skin: skin).frame(height: 88)
                Switcher(face: face, skin: skin).frame(height: 66)
            }
            .frame(height: SheetBody.controls)
        }
        .padding(.top, top)
        .padding(.bottom, bottom)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .contain)     // without it the next line has nothing to stand on
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { withAnimation(Move.sheet) { shell.open = false } }
    }

    private var head: some View {
        HStack {
            Button { Haptics.tap(); withAnimation(Move.sheet) { shell.open = false } } label: {
                Image(systemName: "chevron.down").font(.system(size: 19, weight: .semibold)).foregroundStyle(skin.ink).frame(width: 52, height: 48).contentShape(Rectangle())
            }
            .accessibilityLabel("Close the player")
            Spacer()
            Text(player.sleepAt != nil || player.sleepAfterSong ? "Stops \(player.sleepAt.map { "at " + $0.formatted(date: .omitted, time: .shortened) } ?? "after this song")" : player.queue.source).font(.subheadline.weight(.medium)).foregroundStyle(skin.ink2).lineLimit(1)
            Spacer()
            PlayerMenu(song: song, skin: skin).equatable()
        }
        .buttonStyle(Press())
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .gesture(drag)
    }

    private var cover: some View {
        VStack(spacing: 0) {
            Color.clear.contentShape(Rectangle())
                .onTapGesture { Haptics.pick(); withAnimation(Move.sheet) { shell.record.toggle() } }
                .gesture(drag)
                .accessibilityElement()
                .accessibilityLabel(shell.record ? "Record" : "Cover")
                .accessibilityHint(shell.record ? "Shows the cover" : "Shows a record")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("cover")
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.title).font(.title2.weight(.bold)).foregroundStyle(skin.ink).lineLimit(2).minimumScaleFactor(0.8).accessibilityIdentifier("title")
                    Button { if let a = library.artists.first(where: { $0.songs.contains(song.id) }) { shell.go(.artist(a.id)) } } label: { Text(song.artistName).font(.body).foregroundStyle(skin.accent).lineLimit(1) }.buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 14)
            .frame(height: SheetBody.title, alignment: .bottom)
        }
    }

    private var compact: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(song.title).font(.headline).foregroundStyle(skin.ink).lineLimit(1).accessibilityIdentifier("title")
            Text(song.artistName).font(.subheadline).foregroundStyle(skin.ink2).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: SheetBody.small + 4, alignment: .leading)
        .padding(.leading, 22 + SheetBody.small + 14)
        .padding(.trailing, 22)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(Move.sheet) { shell.face = .cover } }
        .gesture(drag)
    }
}

private struct PlayerMenu: View, Equatable {
    let song: Song, skin: Skin
    @Environment(Player.self) private var player
    @Environment(Shell.self) private var shell
    static func == (a: PlayerMenu, b: PlayerMenu) -> Bool { a.song.id == b.song.id && a.skin == b.skin }
    var body: some View {
        Menu {
            Menu("Sleep timer", systemImage: "moon.zzz") {
                Button("After this song") { player.sleepAfterThisSong(); player.say("Stops after this song") }
                ForEach([15, 30, 45, 60, 90], id: \.self) { m in Button("In \(m) minutes") { player.sleep(minutes: m); player.say("Stops in \(m) minutes") } }
                Button("Off") { player.sleep(minutes: nil); player.say("Sleep timer off") }
            }
            Button("Save the queue as a playlist…", systemImage: "music.note.list") { shell.ask(.playlist(([player.queue.current] + player.queue.ahead).compactMap { $0?.song })) }
            Divider()
            SongMenu(songs: [song.id], album: song.albumKey, artist: song)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 19, weight: .semibold)).foregroundStyle(skin.ink).frame(width: 52, height: 48).contentShape(Rectangle())
        }
        .accessibilityLabel("More")
    }
}

// MARK: The song as a picture

/// The shape of the whole song. A finger on it goes to any place.
struct Scrubber: View {
    let song: Song, skin: Skin
    @Environment(Player.self) private var player
    @Environment(\.scenePhase) private var phase
    @State private var finger: Double?

    var body: some View {
        let wave = player.waves.known[song.id], _ = player.jumps
        // Four times a second is enough: the time changes once a second, a bar less often. At 15 it took most of what the open player costs.
        TimelineView(.animation(minimumInterval: 1 / 4, paused: !player.isPlaying || finger != nil || phase != .active)) { _ in
            let s = finger ?? player.seconds, part = song.seconds > 0 ? min(1, s / song.seconds) : 0
            VStack(spacing: 5) {
                GeometryReader { g in
                    Bars(wave: wave, part: part, lifted: finger != nil, skin: skin)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                if finger == nil { Haptics.pick() }
                                finger = min(1, max(0, v.location.x / g.size.width)) * song.seconds
                            }
                            .onEnded { v in
                                player.seek(min(1, max(0, v.location.x / g.size.width)) * song.seconds)
                                finger = nil
                            })
                }
                .frame(height: 46)
                HStack {
                    Text(clock(s)).frame(width: 76, alignment: .leading).foregroundStyle(finger == nil ? skin.ink2 : skin.ink)
                    Spacer(minLength: 0)
                    Text(song.format).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Text("-" + clock(song.seconds - s)).frame(width: 76, alignment: .trailing)
                }
                .font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(skin.ink2)
            }
            // In here, so that the time read aloud goes on with the song.
            .accessibilityElement()
            .accessibilityLabel("Place in the song")
            .accessibilityValue("\(clock(s)) of \(clock(song.seconds))")
            .accessibilityAdjustableAction { d in player.seek(player.seconds + (d == .increment ? 15 : -15)) }
            .accessibilityIdentifier("scrubber")
        }
        .padding(.horizontal, 24)
    }
}

private struct Bars: View {
    let wave: Wave?, part: Double, lifted: Bool, skin: Skin
    var body: some View {
        Canvas { c, size in
            let step: CGFloat = 5, n = Int((size.width + 2) / step), left = (size.width - CGFloat(n) * step + 2) / 2
            var played = Path(), rest = Path()
            for i in 0..<n {
                var v = 0.0
                if let w = wave, !w.bars.isEmpty {
                    let a = i * w.bars.count / n, b = max(a + 1, (i + 1) * w.bars.count / n)
                    v = w.bars[a..<b].reduce(0) { $0 + Double($1) } / Double(b - a) / 255
                }
                let h = max(3, size.height * (lifted ? 1 : 0.86) * v), r = CGRect(x: left + CGFloat(i) * step, y: (size.height - h) / 2, width: 3, height: h)
                if (Double(i) + 0.5) / Double(n) <= part { played.addRoundedRect(in: r, cornerSize: CGSize(width: 1.5, height: 1.5)) } else { rest.addRoundedRect(in: r, cornerSize: CGSize(width: 1.5, height: 1.5)) }
            }
            c.fill(rest, with: .color(skin.ink.opacity(0.22)))
            c.fill(played, with: .color(skin.accent))
            if lifted { c.fill(Path(roundedRect: CGRect(x: min(size.width - 3, size.width * part), y: 0, width: 3, height: size.height), cornerRadius: 1.5), with: .color(skin.ink)) }
        }
    }
}

// MARK: The buttons that never move

private struct Transport: View {
    let skin: Skin
    @Environment(Player.self) private var player
    var body: some View {
        let mode = player.queue.mode, shuffle = player.queue.shuffle, playing = player.isPlaying
        HStack(spacing: 0) {
            small("shuffle", on: shuffle, "Shuffle") { player.setShuffle(!shuffle) }
            Spacer(minLength: 0)
            large("backward.fill", 27, "Back") { player.previous() }
            Spacer(minLength: 0)
            Button { Haptics.tap(); player.toggle() } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 31)).foregroundStyle(skin.onAccent).contentTransition(.symbolEffect(.replace))
                    .offset(x: playing ? 0 : 2).frame(width: 76, height: 76).background(skin.accent, in: Circle()).contentShape(Circle().inset(by: -4))
            }
            .accessibilityLabel(playing ? "Pause" : "Play")
            .accessibilityIdentifier("play")
            Spacer(minLength: 0)
            large("forward.fill", 27, "Next song") { player.next() }
            Spacer(minLength: 0)
            small(mode == .one ? "repeat.1" : "repeat", on: mode != .off, "Repeat") { player.nextMode() }
                .accessibilityValue(mode == .off ? "Off" : mode == .all ? "All" : "This song")
        }
        .buttonStyle(Press())
        .padding(.horizontal, 14)
    }
    private func large(_ symbol: String, _ size: CGFloat, _ name: String, _ act: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); act() } label: { Image(systemName: symbol).font(.system(size: size)).foregroundStyle(skin.ink).frame(width: 66, height: 66).contentShape(Rectangle()) }.accessibilityLabel(name)
    }
    private func small(_ symbol: String, on: Bool, _ name: String, _ act: @escaping () -> Void) -> some View {
        Button { Haptics.pick(); act() } label: {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(on ? skin.accent : skin.ink2)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 52, height: 60)
                .overlay(alignment: .bottom) { Circle().fill(skin.accent).frame(width: 5, height: 5).opacity(on ? 1 : 0).padding(.bottom, 7) }
                .contentShape(Rectangle())
        }
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Sound, where it comes out, and the queue.
private struct Switcher: View {
    let face: Shell.Face, skin: Skin
    @Environment(Player.self) private var player
    @Environment(Shell.self) private var shell
    var body: some View {
        HStack(spacing: 8) {
            tab(.sound, "slider.vertical.3", "Sound")
            ZStack {
                label(player.output.symbol, player.output.name, on: false)
                RoutePicker().accessibilityLabel("Plays on \(player.output.name). Choose another")
            }
            .frame(maxWidth: .infinity)
            tab(.queue, "list.bullet", "Queue")
        }
        .padding(.horizontal, 20)
    }
    private func tab(_ f: Shell.Face, _ symbol: String, _ name: String) -> some View {
        Button { Haptics.pick(); withAnimation(Move.sheet) { shell.face = face == f ? .cover : f } } label: { label(symbol, name, on: face == f) }
            .buttonStyle(Press())
            .frame(maxWidth: .infinity)
            .accessibilityLabel(name)
            .accessibilityAddTraits(face == f ? .isSelected : [])
    }
    private func label(_ symbol: String, _ name: String, on: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 19, weight: .medium)).frame(height: 22)
            Text(name).font(.caption.weight(.medium)).lineLimit(1)
        }
        .foregroundStyle(on ? skin.accent : skin.ink2)
        .frame(maxWidth: .infinity, minHeight: 54)
        .background(on ? skin.raised : .clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// Apple's own list of AirPods, loudspeakers and televisions, behind a button that looks like the others.
private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        (v.tintColor, v.activeTintColor, v.prioritizesVideoDevices) = (.clear, .clear, false)
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}
