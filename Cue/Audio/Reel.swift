import AVFAudio

/// One song, open for reading: stereo, at the song's own rate, from any place in it.
final class Reel {
    let rate: Double
    let length: Int64
    private let file: AVAudioFile
    private let raw: AVAudioPCMBuffer
    private(set) var position: Int64 = 0
    var gain: Float = 1

    init(_ url: URL, at start: Int64 = 0, block: UInt32 = 8192) throws {
        file = try AVAudioFile(forReading: url)
        rate = file.processingFormat.sampleRate
        length = file.length
        guard length > 0, rate > 0, let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: block) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        raw = b
        if start > 0 {
            position = min(start, length)
            if position < length { file.framePosition = position }
        }
    }

    /// Reads up to `n` frames into two channels. 0 at the end, and also where a damaged file cannot be read any further.
    func read(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) -> Int {
        guard position < length, n > 0 else { return 0 }
        do { try file.read(into: raw, frameCount: UInt32(min(n, Int(raw.frameCapacity)))) } catch { position = length; return 0 }
        let got = Int(raw.frameLength)
        guard got > 0, let from = raw.floatChannelData else { position = length; return 0 }
        position += Int64(got)
        let channels = Int(raw.format.channelCount)
        switch channels {
        case 1: for i in 0..<got { l[i] = from[0][i] * gain; r[i] = l[i] }
        case 2: for i in 0..<got { l[i] = from[0][i] * gain; r[i] = from[1][i] * gain }
        default:
            // Left, right, middle, deep, then left and right behind: the usual order. The deep channel is left out, as films on two speakers do.
            let k = gain / (channels >= 5 ? 2.414 : 1.707)
            for i in 0..<got {
                let middle = from[2][i] * 0.707
                var a = from[0][i] + middle, b = from[1][i] + middle
                if channels == 4 { a = from[0][i] + from[2][i] * 0.707; b = from[1][i] + from[3][i] * 0.707 }
                if channels == 5 { a += from[3][i] * 0.707; b += from[4][i] * 0.707 }
                if channels >= 6 { a += from[4][i] * 0.707; b += from[5][i] * 0.707 }
                l[i] = a * k
                r[i] = b * k
            }
        }
        return got
    }
}

/// Two channels of floats that are used again and again.
final class Pair {
    let l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>, size: Int
    init(_ size: Int) {
        self.size = size
        l = .allocate(capacity: size)
        r = .allocate(capacity: size)
        l.initialize(repeating: 0, count: size)
        r.initialize(repeating: 0, count: size)
    }
    deinit { l.deallocate(); r.deallocate() }
}

/// Plays reels one after the other at the rate of the output. Reels with the same rate share one converter, so that music which
/// runs on from one song into the next runs on through the converter too.
final class Voice {
    private var reel: Reel
    private let out: Double
    private let converter: AVAudioConverter?
    private let source: AVAudioPCMBuffer?
    private var target: AVAudioPCMBuffer?
    private var taken: Int64 = 0        // frames of files handed to the converter
    private var made: Int64 = 0         // frames that came out of it, those to throw away included
    private var toss: Int64 = 0, tossAll: Int64 = 0
    private var ended = false
    private static let block: UInt32 = 4096

    /// Asked at the end of a reel for the one that follows at once, or nil. The number is the frame of this voice's output where it begins.
    var follow: ((_ after: Reel, _ at: Int64) -> Reel?)?
    private(set) var given: Int64 = 0   // frames of output handed out

    init(_ url: URL, gain: Float, seconds: Double, rate out: Double) throws {
        self.out = out
        let probe = try Reel(url)
        let start = max(0, Int64((seconds * probe.rate).rounded()))
        if probe.rate == out {
            reel = start == 0 ? probe : try Reel(url, at: start)
            (converter, source) = (nil, nil)
        } else {
            guard let from = AVAudioFormat(standardFormatWithSampleRate: probe.rate, channels: 2), let to = AVAudioFormat(standardFormatWithSampleRate: out, channels: 2),
                  let c = AVAudioConverter(from: from, to: to), let a = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: Self.block) else { throw CocoaError(.fileReadUnsupportedScheme) }
            c.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
            c.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            (converter, source) = (c, a)
            // The converter begins a little earlier, to run warm, and at a place where a frame of the one rate falls exactly on a
            // frame of the other. What comes out before the place that was asked for is thrown away.
            var (x, y) = (Int64(probe.rate), Int64(out))
            while y != 0 { (x, y) = (y, x % y) }
            let step = Int64(probe.rate) / max(1, x), early = max(0, start - 4096) / step * step
            reel = early == 0 ? probe : try Reel(url, at: early)
            toss = max(0, Int64((seconds * out).rounded()) - early * Int64(out) / Int64(probe.rate))
            tossAll = toss
        }
        reel.gain = gain
    }

    var fileRate: Double { reel.rate }
    /// Seconds of the reel that is being read now that are still to come out of this voice.
    var remaining: Double {
        guard converter != nil else { return Double(reel.length - reel.position) / out }
        let end = Double(taken + reel.length - reel.position) * out / reel.rate
        return max(0, end - Double(made)) / out
    }

    /// Fills up to `n` frames. Fewer only at the very end.
    func read(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) -> Int {
        var filled = 0
        while filled < n, !ended {
            let got = converter == nil ? straight(l + filled, r + filled, n - filled) : converted(l + filled, r + filled, n - filled)
            filled += got
            given += Int64(got)
        }
        return filled
    }

    private func straight(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) -> Int {
        let got = reel.read(l, r, n)
        if got == 0 {
            if let next = follow?(reel, given), next.rate == out { reel = next } else { ended = true }
        }
        return got
    }

    private func converted(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) -> Int {
        guard let converter, let source else { ended = true; return 0 }
        // Never more than was asked for, or the rest would have to be kept somewhere.
        let want = min(UInt32(n), Self.block)
        if target?.frameCapacity != want { target = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: want) }
        guard let target else { ended = true; return 0 }
        var problem: NSError?
        let state = converter.convert(to: target, error: &problem) { [unowned self] asked, status in
            let most = min(Int(asked), Int(source.frameCapacity))
            while true {
                let got = reel.read(source.floatChannelData![0], source.floatChannelData![1], most)
                if got > 0 {
                    taken += Int64(got)
                    source.frameLength = UInt32(got)
                    status.pointee = .haveData
                    return source
                }
                let at = Int64((Double(taken) * out / reel.rate).rounded()) - tossAll
                guard let next = follow?(reel, at), next.rate == reel.rate else { status.pointee = .endOfStream; return nil }
                reel = next
            }
        }
        var got = Int(target.frameLength), from = 0
        if state == .error || (got == 0 && state != .haveData) { ended = true }
        made += Int64(got)
        if toss > 0 {
            from = min(got, Int(toss))
            toss -= Int64(from)
            got -= from
        }
        if got > 0, let data = target.floatChannelData {
            l.update(from: data[0] + from, count: got)
            r.update(from: data[1] + from, count: got)
        }
        return got
    }
}
