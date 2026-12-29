import SwiftUI

/// The time of a song without jerks. The phone takes the music in blocks of about 20 ms; between them this goes on by the clock.
final class Smooth {
    private var at = 0.0, when = Date.distantPast
    func seconds(_ real: Double, now: Date, playing: Bool, speed: Double) -> Double {
        let dt = now.timeIntervalSince(when)
        when = now
        guard playing, dt > 0, dt < 0.25 else { at = real; return at }
        at += dt * speed
        let off = real - at
        at = abs(off) > 0.3 ? real : at + off * min(1, dt * 3)
        return at
    }
}

/// The vinyl around the label: grooves, two shines of light that stand still, and rings of bars that move with the music.
struct RecordView: View {
    let side: CGFloat, song: Song, skin: Skin, shown: Bool
    @Environment(Player.self) private var player
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var spectrum = Spectrum()

    static let disc: CGFloat = 0.86, label: CGFloat = 0.36

    var body: some View {
        let moving = shown && player.isPlaying && phase == .active, r = side * Self.disc / 2
        ZStack {
            if !still {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !moving)) { t in
                    Canvas { c, size in
                        let v = spectrum.step(player.engine.stream.sound, rate: player.engine.stream.rate, at: t.date, playing: player.isPlaying)
                        // Deep at the bottom, high at the top, the same on both sides.
                        let n = v.count, m = CGPoint(x: size.width / 2, y: size.height / 2)
                        var p = Path()
                        for i in 0..<(2 * n) {
                            let k = i < n ? i : 2 * n - 1 - i, a = .pi / 2 + (Double(i) + 0.5) / Double(2 * n) * 2 * .pi, long = 3 + CGFloat(v[k]) * side * 0.062
                            p.move(to: CGPoint(x: m.x + cos(a) * (r + 6), y: m.y + sin(a) * (r + 6)))
                            p.addLine(to: CGPoint(x: m.x + cos(a) * (r + 6 + long), y: m.y + sin(a) * (r + 6 + long)))
                        }
                        c.stroke(p, with: .color(skin.accent), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    }
                }
            }
            Canvas { c, size in
                let m = CGPoint(x: size.width / 2, y: size.height / 2)
                func ring(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: m.x - r, y: m.y - r, width: 2 * r, height: 2 * r)) }
                c.fill(ring(r), with: .color(Color(white: 0.075)))
                var g = r - 5
                var k = 0
                while g > r * Self.label / Self.disc + 7 {
                    c.stroke(ring(g), with: .color(Color(white: k % 9 == 8 ? 0.02 : 0.15)), lineWidth: k % 9 == 8 ? 1.8 : 0.6)
                    g -= 2.6
                    k += 1
                }
                c.fill(ring(r), with: .conicGradient(Gradient(stops: [.init(color: .white.opacity(0), location: 0.02), .init(color: .white.opacity(0.17), location: 0.11), .init(color: .white.opacity(0), location: 0.20), .init(color: .white.opacity(0), location: 0.52), .init(color: .white.opacity(0.17), location: 0.61), .init(color: .white.opacity(0), location: 0.70)]), center: m))
                c.stroke(ring(r - 0.5), with: .color(.white.opacity(0.14)), lineWidth: 1)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

/// The arm lies on the groove that is heard, so it also shows how far the song is.
struct Arm: View {
    let side: CGFloat, song: Song
    let skin: Skin
    @Environment(Player.self) private var player
    @Environment(\.scenePhase) private var phase
    var body: some View {
        let _ = player.jumps
        TimelineView(.animation(minimumInterval: 1 / 5, paused: !player.isPlaying || phase != .active)) { _ in
            let part = song.seconds > 0 ? min(1, max(0, player.seconds / song.seconds)) : 0
            // From the outermost groove to the label, as seen from the joint at the top right.
            let joint = CGPoint(x: side * 0.955, y: side * 0.075), long = side * 0.60
            let away = Double(hypot(joint.x - side / 2, joint.y - side / 2)), middle = atan2(Double(side / 2 - joint.y), Double(side / 2 - joint.x)), needle = Double(long + 7)
            /// The turn at which the needle is this far from the middle of the record.
            let at = { (r: CGFloat) -> Double in
                let c = (needle * needle + away * away - Double(r * r)) / (2 * needle * away)
                return (middle - acos(min(1, max(-1, c)))) * 180 / .pi
            }
            let edge = side * RecordView.disc / 2, resting = at(edge + 22), first = at(edge - 7), last = at(side * RecordView.label / 2 + 12)
            let turn = player.isPlaying || part > 0.001 ? first + (last - first) * part : resting
            ZStack(alignment: .topLeading) {
                ZStack {
                    Capsule().fill(LinearGradient(colors: [Color(white: 0.93), Color(white: 0.62)], startPoint: .top, endPoint: .bottom)).frame(width: long, height: 5).offset(x: long / 2)
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color(white: 0.86)).frame(width: 26, height: 13).offset(x: long)
                    RoundedRectangle(cornerRadius: 1.5).fill(skin.accent).frame(width: 7, height: 13).offset(x: long + 7)
                }
                .frame(width: 1, height: 1)
                .rotationEffect(.degrees(turn), anchor: .center)
                .shadow(color: .black.opacity(0.45), radius: 5, x: -2, y: 5)
                .position(joint)
                Circle().fill(Color(white: 0.80)).overlay { Circle().fill(Color(white: 0.45)).padding(8) }.frame(width: 30, height: 30).shadow(color: .black.opacity(0.4), radius: 4, y: 2).position(joint)
            }
            .frame(width: side, height: side)
            .animation(.easeInOut(duration: 0.5), value: turn)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Turns what it holds with the music, 33 and a third times in a minute.
struct Turning<Content: View>: View {
    let on: Bool, amount: Double
    @ViewBuilder let content: Content
    @Environment(Player.self) private var player
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var smooth = Smooth()
    var body: some View {
        if on, !still {
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !player.isPlaying || phase != .active)) { t in
                let s = smooth.seconds(player.seconds, now: t.date, playing: player.isPlaying, speed: Double(player.tone.on ? player.tone.speed : 1))
                // While it becomes a cover again it finds back to upright.
                let a = (s * 200).truncatingRemainder(dividingBy: 360), short = a > 180 ? a - 360 : a
                content.rotationEffect(.degrees(short * amount))
            }
        } else { content }
    }
}

/// On true black the cover lights the room around it, a little more with every deep note.
struct Glow: View {
    let cover: String?, side: CGFloat, on: Bool
    @Environment(Player.self) private var player
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var spectrum = Spectrum()
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !on || !player.isPlaying || phase != .active || still)) { t in
            let v = spectrum.step(player.engine.stream.sound, rate: player.engine.stream.rate, at: t.date, playing: player.isPlaying), deep = Double(v[2..<12].reduce(0, +) / 10)
            CoverView(id: cover)
                .frame(width: side, height: side)
                .clipShape(Circle())
                .blur(radius: 46)
                .frame(width: side + 280, height: side + 280)   // the light needs room to fade, or it ends in a hard edge
                .drawingGroup()
                .scaleEffect(1.12 + (still ? 0 : 0.14 * deep))
                .opacity(0.42 + (still ? 0 : 0.34 * deep))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
