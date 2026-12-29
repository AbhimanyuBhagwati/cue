import Accelerate
import SwiftUI

/// Everything one can play with: a curve to draw with the finger, ready-made sounds, and tiles to push.
struct SoundPanel: View {
    @Environment(Player.self) private var player
    @Environment(Shell.self) private var shell
    @Environment(\.skin) private var skin
    @State private var hint = ""

    var body: some View {
        let tone = player.tone
        VStack(spacing: 10) {
            chips(tone)
            Equalizer(tone: tone, rate: player.engine.stream.rate, playing: player.isPlaying, skin: skin) { player.set($0) }
                .frame(maxHeight: 230)
                .padding(.horizontal, 14)
            tiles(tone)
        }
        .padding(.bottom, 4)
        .frame(maxHeight: .infinity)
    }

    // MARK: Ready-made

    private func chips(_ tone: Tone) -> some View {
        HStack(spacing: 0) {
            Button { Haptics.pick(); change { $0.on.toggle() } } label: {
                Image(systemName: "power").font(.system(size: 15, weight: .bold)).foregroundStyle(tone.on ? skin.onAccent : skin.ink2).frame(width: 36, height: 36).background(tone.on ? skin.accent : skin.raised, in: Circle()).frame(width: 46, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(Press())
            .accessibilityLabel("Sound effects").accessibilityValue(tone.on ? "On" : "Off")
            .padding(.leading, 17)
            ScrollViewReader { s in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        let all = Preset.own + player.presets, now = all.first { $0.bands == tone.bands }
                        if now == nil { chip("Save…", on: true, symbol: "plus") { shell.ask(.preset) }.id("save") }
                        ForEach(all) { p in
                            chip(p.name, on: tone.on && p.id == now?.id) { change { $0.bands = p.bands; $0.on = true } }
                                .contextMenu { if player.presets.contains(p) { Button("Delete “\(p.name)”", systemImage: "trash", role: .destructive) { player.deletePreset(p.id) } } }
                                .id(p.name)
                        }
                    }
                    .padding(.leading, 12).padding(.trailing, 22)
                }
                .mask { HStack(spacing: 0) { LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 14); Rectangle() } }
                .onAppear { if let n = (Preset.own + player.presets).first(where: { $0.bands == tone.bands }) { s.scrollTo(n.name, anchor: .center) } }
                .onChange(of: tone.bands) { if !(Preset.own + player.presets).contains(where: { $0.bands == player.tone.bands }) { withAnimation { s.scrollTo("save", anchor: .leading) } } }
            }
        }
        .frame(height: 44)
    }
    private func chip(_ name: String, on: Bool, symbol: String? = nil, _ act: @escaping () -> Void) -> some View {
        Button { Haptics.pick(); act() } label: {
            HStack(spacing: 5) { if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .bold)) }; Text(name) }
                .font(.subheadline.weight(.semibold)).foregroundStyle(on ? skin.onAccent : skin.ink).padding(.horizontal, 14).frame(height: 36).background(on ? skin.accent : skin.raised, in: Capsule()).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: To push

    private func change(_ how: (inout Tone) -> Void) { var t = player.tone; how(&t); player.set(t) }
    /// Whoever moves a tile wants to hear it, also when the effects were off.
    private func turn(_ how: (inout Tone) -> Void) { change { $0.on = true; how(&$0) } }

    private func tiles(_ t: Tone) -> some View {
        VStack(spacing: 7) {
            Grid(horizontalSpacing: 7, verticalSpacing: 7) {
                GridRow {
                    tile("Bass", Double(t.bass), 0...1, rest: 0, tap: 0.6, t.bass == 0 ? "Off" : "+\(Int((t.bassGain).rounded())) dB", "More weight at the bottom") { v in turn { $0.bass = Float(v) } }
                    tile("Space", Double(t.space), 0...1, rest: 0, tap: 0.4, t.space == 0 ? "Off" : "\(Int((t.space * 100).rounded())) %", "The music plays in a large hall") { v in turn { $0.space = Float(v) } }
                    tile("Around", Double(t.around), 0...1, rest: 0, tap: 0.8, t.around == 0 ? "Off" : "\(Int((t.around * 100).rounded())) %", "Circles your head, best with headphones") { v in turn { $0.around = Float(v) } }
                }
                GridRow {
                    tile("Speed", log2(Double(t.speed)), -1...1, rest: 0, tap: log2(0.85), String(format: "%.2f×", t.speed), "Slower or faster, in the same key") { v in turn { $0.speed = Float((pow(2, v) * 20).rounded() / 20) } }
                    tile("Pitch", Double(t.pitch), -12...12, rest: 0, tap: -2, t.pitch == 0 ? "0" : String(format: "%+d", Int(t.pitch)), "Lower or higher, in half tones") { v in turn { $0.pitch = Float(v.rounded()) } }
                    tile("Width", Double(t.width), 0...2, rest: 1, tap: 1.6, t.width < 0.01 ? "Mono" : "\(Int((t.width * 100).rounded())) %", "From the middle out to both sides") { v in turn { $0.width = Float(v) } }
                }
                GridRow {
                    tile("Crossfade", player.blend, 0...12, rest: 0, tap: 5, player.blend == 0 ? "Off" : "\(Int(player.blend)) s", "One song flows into the next") { v in player.set(blend: v.rounded()) }
                    tile("Even volume", player.even ? 1 : 0, 0...1, rest: 0, tap: 1, player.even ? "On" : "Off", "Every song equally loud", steps: true) { v in if (v > 0.5) != player.even { player.set(even: v > 0.5) } }
                    Button {
                        Haptics.done()
                        player.set(Tone())
                        hint = "Everything as it was recorded"
                    } label: {
                        Text("Reset").font(.subheadline.weight(.semibold)).foregroundStyle(t == Tone() ? skin.ink2 : skin.accent).frame(maxWidth: .infinity).frame(height: 50).contentShape(Rectangle())
                    }
                    .buttonStyle(Press())
                    .disabled(t == Tone())
                    .accessibilityLabel("Reset the sound")
                }
            }
            Text(hint.isEmpty ? "Draw on the curve. Tap a tile, or push it sideways." : hint).font(.footnote).foregroundStyle(skin.ink2).lineLimit(1).minimumScaleFactor(0.8).frame(height: 18).contentTransition(.opacity).animation(Move.quick, value: hint)
        }
        .padding(.horizontal, 20)
    }
    private func tile(_ name: String, _ value: Double, _ range: ClosedRange<Double>, rest: Double, tap: Double, _ words: String, _ means: String, steps: Bool = false, _ set: @escaping (Double) -> Void) -> some View {
        Tile(name: name, value: value, range: range, rest: rest, typical: tap, words: words, steps: steps, dim: !player.tone.on && name != "Crossfade" && name != "Even volume", skin: skin) { v in hint = "\(name): \(means.prefix(1).lowercased() + means.dropFirst())"; set(v) }
    }
}

/// A tile that is a slider: pushed sideways it changes, tapped it goes on or off.
private struct Tile: View {
    let name: String, value: Double, range: ClosedRange<Double>, rest: Double, typical: Double, words: String, steps: Bool, dim: Bool, skin: Skin
    let set: (Double) -> Void
    @State private var from: Double?
    @State private var atRest = true
    @State private var pushed = Date.distantPast

    var body: some View {
        let part = { (v: Double) in (v - range.lowerBound) / (range.upperBound - range.lowerBound) }
        let a = part(min(value, rest)), b = part(max(value, rest)), on = abs(value - rest) > 0.001
        GeometryReader { g in
            ZStack(alignment: .leading) {
                skin.raised
                Rectangle().fill(skin.accent.opacity(dim ? 0.12 : 0.36)).frame(width: max(0, (b - a) * g.size.width)).offset(x: a * g.size.width)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(skin.ink)
                    Text(words).font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(on ? skin.ink : skin.ink2)
                }
                .lineLimit(1).minimumScaleFactor(0.75)
                .padding(.horizontal, 11)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 6)
                .onChanged { v in
                    if from == nil { from = value; atRest = !on }
                    pushed = .now
                    // The first points of the way are how one knows it is a push; they do not count.
                    let d = v.translation.width - (v.translation.width > 0 ? 6 : -6)
                    var to = min(range.upperBound, max(range.lowerBound, from! + d / g.size.width * (range.upperBound - range.lowerBound)))
                    if abs(to - rest) < (range.upperBound - range.lowerBound) * 0.03 { to = rest }
                    if (to == rest) != atRest { atRest = to == rest; Haptics.pick() }
                    set(to)
                }
                .onEnded { _ in from = nil })
            // iOS takes a short push for a tap as well, which would put it straight back.
            .simultaneousGesture(TapGesture().onEnded { if pushed.timeIntervalSinceNow < -0.4 { Haptics.pick(); set(on ? rest : typical) } })
        }
        .frame(height: 50)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue(words)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { set(on ? rest : typical) }
        .accessibilityAdjustableAction { d in set(min(range.upperBound, max(range.lowerBound, value + (d == .increment ? 1 : -1) * (range.upperBound - range.lowerBound) / (steps ? 1 : 12)))) }
    }
}

// MARK: The curve

struct Equalizer: View {
    let tone: Tone, rate: Double, playing: Bool, skin: Skin
    let set: (Tone) -> Void
    @Environment(Player.self) private var player
    @Environment(\.scenePhase) private var phase
    @State private var held: Int?
    @State private var spectrum = Spectrum()

    private static let names = ["32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
    private let foot: CGFloat = 18, reach: Double = 15

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height - foot
            ZStack {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing || phase != .active)) { t in
                    Canvas { c, size in
                        let bars = spectrum.step(player.engine.stream.sound, rate: rate, at: t.date, playing: playing)
                        let n = bars.count, step = w / CGFloat(n)
                        var p = Path()
                        for (i, v) in bars.enumerated() { let y = h * CGFloat(v) * 0.94; p.addRoundedRect(in: CGRect(x: CGFloat(i) * step + 1, y: h - y, width: step - 2, height: y), cornerSize: CGSize(width: 1.5, height: 1.5)) }
                        c.fill(p, with: .color(skin.ink.opacity(0.10)))
                    }
                }
                Canvas { c, size in draw(c, w, h) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in move(v.location, w, h) }.onEnded { _ in held = nil })
        }
        .accessibilityElement()
        .accessibilityLabel("Equalizer")
        .accessibilityChildren {
            ForEach(0..<10, id: \.self) { i in
                Rectangle().accessibilityLabel("\(Self.names[i].replacingOccurrences(of: "k", with: " kilo"))hertz").accessibilityValue("\(String(format: "%+.1f", tone.bands[i])) decibel")
                    .accessibilityAdjustableAction { d in var t = tone; t.on = true; t.bands[i] = min(12, max(-12, t.bands[i] + (d == .increment ? 1 : -1))); set(t) }
            }
        }
        .accessibilityIdentifier("equalizer")
    }

    private func x(_ band: Double, _ w: CGFloat) -> CGFloat { let pad = w * 0.055; return pad + (w - 2 * pad) * band / 9 }
    private func y(_ db: Double, _ h: CGFloat) -> CGFloat { h / 2 - h / 2 * db / reach }

    private func draw(_ c: GraphicsContext, _ w: CGFloat, _ h: CGFloat) {
        for db in [-12.0, -6, 0, 6, 12] {
            var l = Path(); l.move(to: CGPoint(x: x(0, w), y: y(db, h))); l.addLine(to: CGPoint(x: x(9, w), y: y(db, h)))
            c.stroke(l, with: .color(skin.ink.opacity(db == 0 ? 0.28 : 0.09)), lineWidth: 1)
        }
        let ink = tone.on ? skin.accent : skin.ink2
        // What one really hears, worked out from the filters themselves, and not only a line through the dots.
        let filters = Tone.filters(for: tone.bands, rate: rate), steps = 120, bands = (0...steps).map { -0.5 + 10 * Double($0) / Double(steps) }
        let curve = Tone.curve(filters, bass: tone.bassGain, at: bands.map { min(rate * 0.45, 32 * pow(2, $0 * log2(500) / 9)) }, rate: rate)
        var line = Path()
        for (i, b) in bands.enumerated() { let p = CGPoint(x: x(b, w), y: y(min(reach, max(-reach, curve[i])), h)); i == 0 ? line.move(to: p) : line.addLine(to: p) }
        var area = line
        area.addLine(to: CGPoint(x: x(9.5, w), y: y(0, h)))
        area.addLine(to: CGPoint(x: x(-0.5, w), y: y(0, h)))
        area.closeSubpath()
        c.fill(area, with: .color(ink.opacity(0.20)))
        c.stroke(line, with: .color(ink), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        for i in 0..<10 {
            let at = CGPoint(x: x(Double(i), w), y: y(Double(tone.bands[i]), h)), r: CGFloat = held == i ? 11 : 6.5
            c.fill(Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r)), with: .color(ink))
            c.fill(Path(ellipseIn: CGRect(x: at.x - r + 2.5, y: at.y - r + 2.5, width: 2 * r - 5, height: 2 * r - 5)), with: .color(skin.ground))
            c.draw(Text(Self.names[i]).font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(held == i ? skin.ink : skin.ink2), at: CGPoint(x: at.x, y: h + foot / 2 + 1))
            if held == i {
                let up = at.y > 44
                c.draw(Text(String(format: "%+.1f dB", tone.bands[i])).font(.system(size: 14, weight: .bold).monospacedDigit()).foregroundStyle(skin.ink), at: CGPoint(x: min(w - 34, max(34, at.x)), y: up ? at.y - 24 : at.y + 26))
            }
        }
    }

    private func move(_ p: CGPoint, _ w: CGFloat, _ h: CGFloat) {
        let pad = w * 0.055, at = Double((p.x - pad) / (w - 2 * pad)) * 9, near = min(9, max(0, Int(at.rounded())))
        // A finger that goes up and down stays with its dot, even when it trembles; one that goes across draws.
        var band = held ?? near
        if let old = held, abs(at - Double(old)) > 0.68 { band = near }
        var db = Float(-(Double(p.y) - Double(h) / 2) / (Double(h) / 2) * reach)
        db = min(Tone.range, max(-Tone.range, (db * 2).rounded() / 2))
        if abs(db) < 0.8 { db = 0 }
        var t = tone
        t.on = true
        if t.bands[band] != 0, db == 0 { Haptics.pick() }
        if let old = held, abs(band - old) > 1 {
            for k in min(band, old)...max(band, old) where k != old { let part = Float(k - old) / Float(band - old); t.bands[k] = ((t.bands[old] + (db - t.bands[old]) * part) * 2).rounded() / 2 }
        }
        t.bands[band] = db
        if held != band { held = band; Haptics.pick() }
        if t != tone { set(t) }
    }
}

/// What the ear gets at this moment, from deep to high.
final class Spectrum {
    private let n = 2048, count = 44
    private var level: [Float], last = Date.distantPast
    private let fft = vDSP.FFT(log2n: 11, radix: .radix2, ofType: DSPSplitComplex.self)!
    private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: 2048, isHalfWindow: false)
    init() { level = .init(repeating: 0, count: 44) }

    func step(_ sound: OpaquePointer, rate: Double, at now: Date, playing: Bool) -> [Float] {
        let dt = Float(min(0.1, max(0.001, now.timeIntervalSince(last))))
        guard dt > 0.004 else { return level }
        last = now
        var x = [Float](repeating: 0, count: n)
        if playing { sound_scope(sound, &x, UInt32(n)) }
        vDSP.multiply(x, window, result: &x)
        var re = [Float](repeating: 0, count: n / 2), im = re, power = re
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
            var s = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
            x.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &s, 1, vDSP_Length(n / 2)) }
            fft.forward(input: s, output: &s)
            vDSP.squareMagnitudes(s, result: &power)
        } }
        for k in 0..<count {
            func bin(_ q: Double) -> Double { 32 * pow(2, (-0.5 + 10 * q / Double(count)) * log2(500) / 9) / rate * Double(n) }
            let a = max(1, Int(bin(Double(k)))), b = min(n / 2, max(a + 1, Int(bin(Double(k + 1)))))
            guard a < b else { level[k] = 0; continue }
            let p = power[a..<b].max()! / Float(n * n) * 4
            // Music is weaker the higher it gets; 3 dB for every octave makes the picture even.
            let db = 10 * log10(p + 1e-12) + 3 * Float(k) * 10 / Float(count) - 8
            let v = min(1, max(0, (db + 62) / 58))
            level[k] += (v - level[k]) * (v > level[k] ? min(1, dt * 28) : min(1, dt * 7))
        }
        return level
    }
}
