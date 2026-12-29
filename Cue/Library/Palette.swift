import Foundation

/// How the whole app looks. In most of them the cover of the song still gives the colour.
enum Look: String, CaseIterable, Identifiable, Codable {
    case cover, day, night, dark, black, mono, hifi
    var id: String { rawValue }
    var name: String {
        switch self { case .cover: "Cover"; case .black: "Black"; case .night: "Night"; case .dark: "Dark"; case .day: "Day"; case .mono: "Mono"; case .hifi: "Hi-fi" }
    }
    var words: String {
        switch self {
        case .cover: "Colours of the cover, light or dark with the iPhone"
        case .black: "True black, lit by the cover"
        case .night: "Deep colours of the cover, always dark"
        case .dark: "Calm dark grey, always dark"
        case .day: "Pale colours of the cover, always light"
        case .mono: "Black and white, only the covers in colour"
        case .hifi: "Black and amber, like an old amplifier"
        }
    }
    /// nil goes with the iPhone.
    var dark: Bool? { switch self { case .cover: nil; case .day: false; default: true } }
    /// On true black the cover shines.
    var glows: Bool { [.black, .hifi, .mono].contains(self) }
}

/// The colours of a screen, made from the colour of a cover: a ground, letters, and one accent. Worked out so that letters can always be read.
enum Palette {
    typealias RGB = (Double, Double, Double)
    struct Numbers { let ground, raised, line, ink, ink2, accent, onAccent: RGB }

    static func numbers(_ t: Tint, look: Look, dark: Bool) -> Numbers {
        switch look {
        case .cover: return dark ? night(t) : day(t)
        case .night: return night(t)
        case .day: return day(t)
        case .dark: return grey(t)
        case .black: return black(t)
        case .mono: return black(.none)
        case .hifi:
            let h = 1.22, raised = OK.rgb(0.20, 0.022, h)       // the glow of a lamp behind a dial
            return Numbers(ground: OK.rgb(0.10, 0.008, h), raised: raised, line: OK.rgb(0.30, 0.03, h), ink: OK.rgb(0.93, 0.045, h),
                           ink2: OK.rgb(0.74, 0.06, h), accent: OK.rgb(0.80, 0.16, h), onAccent: OK.rgb(0.16, 0.02, h))
        }
    }

    private static func black(_ t: Tint) -> Numbers {
        let c = t.strength < 0.03 ? 0 : t.strength, h = t.hue, ground = (0.0, 0.0, 0.0), raised = OK.rgb(0.215, min(c * 0.18, 0.02), h)
        return Numbers(ground: ground, raised: raised, line: OK.rgb(0.32, min(c * 0.2, 0.025), h), ink: (1, 1, 1),
                       ink2: reach(raised, from: 0.72, by: 0.01) { OK.rgb($0, min(c * 0.1, 0.018), h) },
                       accent: reach(raised, from: c == 0 ? 1 : 0.79, by: 0.01) { OK.rgb($0, min(c * 1.25, 0.18), h) }, onAccent: (0, 0, 0))
    }
    /// A grey without any colour of its own. Only the accent comes from the cover.
    private static func grey(_ t: Tint) -> Numbers {
        let c = t.strength < 0.03 ? 0 : t.strength, h = t.hue
        let ground = OK.rgb(0.205, 0, 0), raised = OK.rgb(0.285, 0, 0)
        return Numbers(ground: ground, raised: raised, line: OK.rgb(0.36, 0, 0), ink: OK.rgb(0.965, 0, 0),
                       ink2: reach(raised, from: 0.76, by: 0.01) { OK.rgb($0, 0, 0) },
                       accent: reach(ground, from: c == 0 ? 0.93 : 0.80, by: 0.01) { OK.rgb($0, min(c * 1.1, 0.15), h) }, onAccent: OK.rgb(0.18, 0, 0))
    }
    private static func night(_ t: Tint) -> Numbers {
        let c = t.strength < 0.03 ? 0 : t.strength, h = t.hue
        let ground = OK.rgb(0.205, min(c * 0.3, 0.038), h), raised = OK.rgb(0.285, min(c * 0.32, 0.045), h)
        return Numbers(ground: ground, raised: raised, line: OK.rgb(0.36, min(c * 0.3, 0.04), h), ink: OK.rgb(0.965, min(c * 0.05, 0.012), h),
                       ink2: reach(raised, from: 0.76, by: 0.01) { OK.rgb($0, min(c * 0.15, 0.03), h) },
                       accent: reach(ground, from: c == 0 ? 0.93 : 0.80, by: 0.01) { OK.rgb($0, min(c * 1.1, 0.15), h) }, onAccent: OK.rgb(0.20, min(c * 0.3, 0.04), h))
    }
    private static func day(_ t: Tint) -> Numbers {
        let c = t.strength < 0.03 ? 0 : t.strength, h = t.hue
        let ground = OK.rgb(0.965, min(c * 0.12, 0.02), h), raised = OK.rgb(0.915, min(c * 0.2, 0.034), h), white = (1.0, 1.0, 1.0)
        return Numbers(ground: ground, raised: raised, line: OK.rgb(0.86, min(c * 0.2, 0.035), h), ink: OK.rgb(0.22, min(c * 0.2, 0.035), h),
                       ink2: reach(raised, from: 0.47, by: -0.01) { OK.rgb($0, min(c * 0.2, 0.04), h) },
                       accent: reach(ground, from: c == 0 ? 0.25 : 0.53, by: -0.01) { OK.rgb($0, min(c * 1.1, 0.17), h) }, onAccent: white)
    }
    /// Moves the lightness until the colour stands out from its ground by 4.7 to 1.
    private static func reach(_ ground: RGB, from l: Double, by step: Double, _ make: (Double) -> RGB) -> RGB {
        var l = l
        while OK.contrast(make(l), ground) < 4.7, l > 0.05, l < 1 { l += step }
        return make(l)
    }
}
