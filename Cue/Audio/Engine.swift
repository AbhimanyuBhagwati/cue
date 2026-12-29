import AVFAudio
import os

/// The way from the decoded music to the ears: the sound core, then speed and key, then the hall, then a guard against overload.
/// It follows the phone: headphones that come and go, calls, other apps.
@MainActor final class Engine {
    private(set) var stream: Stream
    private var graph: Graph
    private var engine: AVAudioEngine { graph.engine }
    private(set) var tone = Tone()
    private(set) var on = false
    private var resting: Task<Void, Never>?
    private var gliding: Task<Void, Never>?
    private let log = Logger(subsystem: "app.cueplayer.Cue", category: "engine")

    /// The output went away or a call came in: stop. Later perhaps: go on.
    var onStop: (() -> Void)?
    var onResume: (() -> Void)?
    /// The output changed so much that the music has to be prepared anew.
    var onRebuild: ((Stream.Place?) -> Void)?
    var onRoute: (() -> Void)?

    /// Tests run without a sound.
    static let quiet = UserDefaults.standard.bool(forKey: "silent")

    init() {
        let session = AVAudioSession.sharedInstance()
        // As a player of long music the app is offered every kind of loudspeaker, and headphones hand over to it by themselves.
        do { try session.setCategory(.playback, mode: .default, policy: .longFormAudio) } catch { try? session.setCategory(.playback) }
        let rate = Engine.outputRate
        stream = Stream(rate: rate)
        graph = Graph(stream)
        prepare()
        let c = NotificationCenter.default
        c.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] n in
            let from = n.object as? AVAudioEngine
            MainActor.assumeIsolated { if from === self?.engine { self?.changed() } }
        }
        c.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] n in
            let kind = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = AVAudioSession.InterruptionOptions(rawValue: n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated {
                if kind == .began { self?.onStop?() } else if options.contains(.shouldResume) { self?.onResume?() }
            }
        }
        c.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] n in
            let why = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            MainActor.assumeIsolated {
                // Headphones out: the music must never go on by itself from the loudspeaker.
                if why == .oldDeviceUnavailable { self?.onStop?() }
                self?.onRoute?()
            }
        }
        c.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.on = false
                try? session.setCategory(.playback, mode: .default, policy: .longFormAudio)
                self.rebuild()
                self.onStop?()
            }
        }
    }

    private static var outputRate: Double {
        let r = AVAudioSession.sharedInstance().sampleRate
        return r >= 8000 ? r : 48000
    }

    private func prepare() {
        engine.mainMixerNode.outputVolume = Engine.quiet ? 0 : 1
        set(tone)
        engine.prepare()
    }

    private func rebuild() {
        let place = stream.place
        sound_live(stream.sound, false)
        engine.stop()
        stream.run(false, speed: 1)
        let old = stream
        stream = Stream(rate: Engine.outputRate)
        (stream.onStart, stream.onFail, stream.onEnd) = (old.onStart, old.onFail, old.onEnd)
        graph = Graph(stream)
        prepare()
        onRebuild?(place)
    }

    /// iOS stopped the engine because the output is another one now.
    private func changed() {
        sound_live(stream.sound, engine.isRunning)
        if Engine.outputRate != stream.rate { rebuild() }
        if on { start() }
        onRoute?()
    }

    func set(_ t: Tone) {
        tone = t
        graph.set(t, on: stream)
        if gliding == nil {
            gliding = Task { [weak self] in
                while let self, self.graph.step() { try? await Task.sleep(for: .milliseconds(5)) }
                self?.gliding = nil
            }
        }
        stream.run(on, speed: Double(t.on ? t.speed : 1))
    }

    /// Lets the music be heard. False when the phone does not allow it now, as during a call.
    @discardableResult func play() -> Bool {
        resting?.cancel()
        resting = nil
        on = true
        do { try AVAudioSession.sharedInstance().setActive(true) } catch {
            log.error("session: \(error.localizedDescription)")
            on = false
            return false
        }
        if Engine.outputRate != stream.rate { rebuild() }
        return start()
    }

    @discardableResult private func start() -> Bool {
        if !engine.isRunning {
            if !tone.bent { graph.bend.bypass = true }
            do { try engine.start() } catch {
                log.error("engine: \(error.localizedDescription)")
                on = false
                onStop?()
                return false
            }
        }
        sound_live(stream.sound, true)
        sound_play(stream.sound, true, 0.05)
        stream.run(true, speed: Double(tone.on ? tone.speed : 1))
        onRoute?()
        return true
    }

    /// Fades out, and lets the phone rest a moment later.
    func pause(fade: Double = 0.16) {
        on = false
        sound_play(stream.sound, false, fade)
        resting?.cancel()
        resting = Task { [weak self] in
            // The hall may ring on.
            try? await Task.sleep(for: .seconds(fade + 0.25 + (self?.tone.space ?? 0 > 0 ? 1.8 : 0)))
            guard !Task.isCancelled, let self, !self.on else { return }
            self.stream.run(false, speed: 1)
            self.engine.pause()
            sound_live(self.stream.sound, false)
        }
    }

    /// Where the music comes out now, and a picture for it.
    static var output: (name: String, symbol: String) {
        guard let p = AVAudioSession.sharedInstance().currentRoute.outputs.first else { return ("iPhone", "iphone") }
        let n = p.portName.lowercased()
        switch p.portType {
        case .builtInSpeaker, .builtInReceiver: return ("iPhone", "iphone")
        case .headphones, .usbAudio: return (p.portName, "headphones")
        case .airPlay: return (p.portName, "airplay.audio")
        case .carAudio: return (p.portName, "car")
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP:
            if n.contains("airpods max") { return (p.portName, "airpods.max") }
            if n.contains("airpods pro") { return (p.portName, "airpods.pro") }
            if n.contains("airpods") { return (p.portName, "airpods") }
            if n.contains("beats") { return (p.portName, "beats.headphones") }
            return (p.portName, "headphones")
        default: return (p.portName, "hifispeaker")
        }
    }
}
