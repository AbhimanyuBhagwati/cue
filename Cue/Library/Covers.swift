import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The colour of a cover, as the eye measures it (OKLCH): which hue, and how strong. The whole player takes its colours from it.
struct Tint: Codable, Equatable, Hashable {
    var hue: Double        // radians
    var strength: Double   // 0 grey, about 0.3 the strongest there is
    static let none = Tint(hue: 0, strength: 0)
}

enum OK {
    /// sRGB of a colour with this lightness, strength and hue. When the screen cannot show it that strong, it gets weaker, not another hue.
    static func rgb(_ l: Double, _ c: Double, _ h: Double) -> (Double, Double, Double) {
        var c = c
        while true {
            let v = linear(l, c, h)
            if c < 0.002 || [v.0, v.1, v.2].allSatisfy({ $0 > -0.0005 && $0 < 1.0005 }) { return (gamma(v.0), gamma(v.1), gamma(v.2)) }
            c *= 0.94
        }
    }
    private static func linear(_ L: Double, _ C: Double, _ h: Double) -> (Double, Double, Double) {
        let a = C * cos(h), b = C * sin(h)
        let l = pow(L + 0.3963377774 * a + 0.2158037573 * b, 3), m = pow(L - 0.1055613458 * a - 0.0638541728 * b, 3), s = pow(L - 0.0894841775 * a - 1.2914855480 * b, 3)
        return (4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s, -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s, -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
    }
    private static func gamma(_ x: Double) -> Double { let x = min(1, max(0, x)); return x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055 }
    static func flat(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
    static func lch(_ r: Double, _ g: Double, _ b: Double) -> (l: Double, c: Double, h: Double) {
        let (r, g, b) = (flat(r), flat(g), flat(b))
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b), m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b), s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s, y = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        return (L, hypot(a, y), atan2(y, a))
    }
    /// How far two colours stand apart, as the accessibility rules count it: 4.5 is enough for text.
    static func contrast(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        func y(_ c: (Double, Double, Double)) -> Double { 0.2126 * flat(c.0) + 0.7152 * flat(c.1) + 0.0722 * flat(c.2) }
        return (max(y(a), y(b)) + 0.05) / (min(y(a), y(b)) + 0.05)
    }
}

/// The covers on disk: each picture once, however many songs carry it, in two sizes. A song without a cover gets one that is drawn
/// from its name: the grooves of a record.
struct Covers: Sendable {
    let folder: URL
    static let large = 1200, small = 180

    init(_ folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    func file(_ id: String, small: Bool = false) -> URL { folder.appendingPathComponent(id + (small ? "-s" : "") + ".jpg") }

    /// Keeps a picture and gives its name and colour, or nil when the bytes are no picture.
    func keep(_ data: Data) -> (id: String, tint: Tint)? {
        let id = SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return store(id) { size in
            CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: size, kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
    }

    /// The drawn cover for a name.
    func draw(_ name: String) -> (id: String, tint: Tint)? {
        let bytes = Array(SHA256.hash(data: Data(name.lowercased().utf8)))
        return store("drawn2-" + bytes.prefix(8).map { String(format: "%02x", $0) }.joined()) { Self.record(bytes, size: $0) }
    }

    private func store(_ id: String, _ make: (Int) -> CGImage?) -> (id: String, tint: Tint)? {
        let big = file(id), little = file(id, small: true)
        if !FileManager.default.fileExists(atPath: big.path) || !FileManager.default.fileExists(atPath: little.path) {
            guard let a = make(Self.large), let b = make(Self.small), Self.write(a, big), Self.write(b, little) else { return nil }
        }
        guard let s = CGImageSourceCreateWithURL(little as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }
        return (id, Self.tint(of: i))
    }

    private static func write(_ image: CGImage, _ url: URL) -> Bool {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        return CGImageDestinationFinalize(d)
    }

    /// The colour one remembers a cover by: the hue that much of it has, strong colours counting more than weak ones.
    static func tint(of image: CGImage) -> Tint {
        let n = 48
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let c = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .none }
        c.interpolationQuality = .medium
        c.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        var weight = [Double](repeating: 0, count: 36), x = weight, y = weight, strong = weight
        for i in 0..<(n * n) {
            let v = OK.lch(Double(px[i * 4]) / 255, Double(px[i * 4 + 1]) / 255, Double(px[i * 4 + 2]) / 255)
            guard v.c > 0.025, v.l > 0.12, v.l < 0.97 else { continue }
            let k = Int((v.h + .pi) / (2 * .pi) * 36) % 36, w = v.c * v.c
            weight[k] += w; x[k] += cos(v.h) * w; y[k] += sin(v.h) * w; strong[k] += v.c * w
        }
        func around(_ a: [Double], _ k: Int) -> Double { a[(k + 35) % 36] + a[k] + a[(k + 1) % 36] }
        let best = (0..<36).max { around(weight, $0) < around(weight, $1) }!, w = around(weight, best)
        guard w > 0.02 * Double(n * n) * 0.01 else { return .none }
        return Tint(hue: atan2(around(y, best), around(x, best)), strength: around(strong, best) / w)
    }

    /// Grooves of a record, seen close: rings around a point near a corner, in two tones of one hue, and the label in another.
    static func record(_ b: [UInt8], size: Int) -> CGImage? {
        guard let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let s = CGFloat(size), hue = Double(b[0]) / 256 * 2 * .pi, up = 0.16 * pow(max(0, cos(hue - 1.75)), 2),   // yellow is only yellow when it is light
             other = hue + [2.2, 2.7, 3.4, 4.0][Int(b[1] % 4)]
        func fill(_ l: Double, _ k: Double, _ h: Double) { let v = OK.rgb(min(0.95, l), k, h); c.setFillColor(CGColor(srgbRed: v.0, green: v.1, blue: v.2, alpha: 1)) }
        fill(0.62 + up, 0.13, hue)
        c.fill(CGRect(x: 0, y: 0, width: s, height: s))
        let corner = [(0.12, 0.16), (0.88, 0.16), (0.14, 0.86), (0.86, 0.84)][Int(b[2] % 4)]
        let at = CGPoint(x: s * corner.0, y: s * corner.1), rings = 9 + Int(b[3] % 4), step = s * 1.16 / CGFloat(rings)
        for i in stride(from: rings, to: 1, by: -1) {
            let r = step * CGFloat(i)
            fill((i % 2 == 0 ? 0.70 - Double(i) * 0.012 : 0.58 - Double(i) * 0.010) + up, 0.13, hue + Double(i) * 0.02)
            c.fillEllipse(in: CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r))
        }
        fill(0.86, 0.12, other)
        let label = step * 1.72
        c.fillEllipse(in: CGRect(x: at.x - label, y: at.y - label, width: 2 * label, height: 2 * label))
        fill(0.36, 0.09, hue)
        let hole = step * 0.26
        c.fillEllipse(in: CGRect(x: at.x - hole, y: at.y - hole, width: 2 * hole, height: 2 * hole))
        return c.makeImage()
    }
}
