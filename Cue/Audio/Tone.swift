import Foundation

/// Everything one can play with: the ten bands of the equalizer and the effects beside it.
struct Tone: Codable, Equatable {
    var on = true
    var bands = [Float](repeating: 0, count: 10)   // dB, -12 to 12
    var bass: Float = 0        // 0 to 1
    var space: Float = 0       // 0 to 1: a hall around the music
    var width: Float = 1       // 0 to 2
    var around: Float = 0      // 0 to 1: the music circles the head
    var speed: Float = 1       // 0.5 to 2
    var pitch: Float = 0       // half tones, -12 to 12

    static let range: Float = 12
    static let frequencies = (0..<10).map { frequency($0) }
    private static func frequency(_ i: Int) -> Double { [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000][i] }

    var flat: Bool { bands.allSatisfy { $0 == 0 } }
    /// Whether anything changes the sound at all.
    var plain: Bool { !on || (flat && bass == 0 && space == 0 && width == 1 && around == 0 && speed == 1 && pitch == 0) }
    /// Whether the music runs through the part that changes its speed or its key.
    var bent: Bool { on && (speed != 1 || pitch != 0) }

    static let bassMost = 9.0
    var bassGain: Double { Double(bass) * Self.bassMost }

    /// The gains the filters need so that the sound goes through the points that were drawn. Neighbouring filters overlap; without
    /// this, ten faders at 6 dB would add up to 10.
    static func filters(for bands: [Float], rate: Double) -> [Float] {
        guard bands.contains(where: { $0 != 0 }) else { return bands }
        var gains = bands.map(Double.init)
        let wanted = gains
        for _ in 0..<12 {
            // How strong each filter is at each point, for 1 dB of its gain, near where it stands now.
            var m = (0..<10).map { row in (0..<10).map { col -> Double in
                let g = abs(gains[col]) < 1 ? (gains[col] < 0 ? -1 : 1) : gains[col]
                return sound_response(Int32(col), g, min(frequencies[row], rate * 0.45), rate) / g
            } }
            var y = wanted
            for i in 0..<10 {                       // Gauss, with the largest first
                let p = (i..<10).max { abs(m[$0][i]) < abs(m[$1][i]) }!
                m.swapAt(i, p)
                y.swapAt(i, p)
                for k in (i + 1)..<10 where m[k][i] != 0 {
                    let f = m[k][i] / m[i][i]
                    for j in i..<10 { m[k][j] -= f * m[i][j] }
                    y[k] -= f * y[i]
                }
            }
            var x = [Double](repeating: 0, count: 10)
            for i in (0..<10).reversed() { x[i] = (y[i] - ((i + 1)..<10).reduce(0) { $0 + m[i][$1] * x[$1] }) / m[i][i] }
            let step = zip(x, gains).map { abs($0 - $1) }.max()!
            gains = x.map { min(24, max(-24, $0)) }
            if step < 0.01 { break }
        }
        return gains.map(Float.init)
    }

    /// The whole curve in dB at these frequencies: what one hears, and what the picture shows.
    static func curve(_ filters: [Float], bass: Double, at frequencies: [Double], rate: Double) -> [Double] {
        frequencies.map { f in
            (0..<10).reduce(sound_response(10, bass, f, rate)) { $0 + sound_response(Int32($1), Double(filters[$1]), f, rate) }
        }
    }
    /// From 20 Hz to 20 kHz, evenly as the ear hears it.
    static let axis: [Double] = (0...160).map { 20 * pow(1000, Double($0) / 160) }

    /// What the sound core needs to know. The level goes down by as much as the curve goes up, so that nothing is ever cut off.
    func shape(rate: Double) -> SoundShape {
        var s = SoundShape()
        s.width = 1
        guard on else { return s }
        let f = Self.filters(for: bands, rate: rate)
        withUnsafeMutableBytes(of: &s.bands) { $0.copyBytes(from: f.withUnsafeBytes { Array($0) }) }
        s.bass = Float(bassGain)
        s.level = -Float(max(0, Self.curve(f, bass: bassGain, at: Self.axis.filter { $0 < rate * 0.45 }, rate: rate).max() ?? 0))
        s.width = width
        s.around = around
        return s
    }
}

/// A curve with a name.
struct Preset: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var bands: [Float]

    init(_ name: String, _ bands: [Float]) { (self.name, self.bands) = (name, bands) }

    //                              32  64 125 250 500  1k  2k  4k  8k 16k
    static let own: [Preset] = [
        Preset("Flat",             [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        Preset("Bass",             [6, 5.5, 4, 1.5, 0, 0, 0, 0, 0, 0]),
        Preset("Warm",             [2, 3, 3, 2, 1, 0, -1, -1.5, -2, -2]),
        Preset("Bright",           [0, 0, 0, -1, -1, 0, 1.5, 3, 4, 4.5]),
        Preset("Voice",            [-5, -4, -2, 0, 2, 3.5, 4, 3, 0.5, -1]),
        Preset("Strings",          [-2, -1, 1, 1.5, 0, 1, 2.5, 3, 2.5, 1.5]),
        Preset("Hip-hop",          [5, 5, 3, 0.5, -1, -0.5, 1, 1, 2, 2.5]),
        Preset("Electronic",       [5, 4, 1, -1, -2, 0, 1, 2.5, 4, 4.5]),
        Preset("Rock",             [4, 3, 1.5, -0.5, -1.5, -0.5, 1.5, 3, 3.5, 3.5]),
        Preset("Classical",        [2, 1.5, 0.5, 0, -0.5, -0.5, 0, 1, 2, 2.5]),
        Preset("Quiet night",      [5, 4, 2, 0, 0, 0.5, 1.5, 2.5, 3.5, 4]),
    ]
}
