import AVFAudio

/// The machines the music runs through after the sound core: speed and key, the hall, and a guard against overload. At rest the
/// guard passes the music on unchanged (measured: to 7 digits) and always stays where it is: switched in and out in the middle of a
/// song it would click, because it holds the music back for 2 ms. The one for speed and key disturbs the first moment after a start,
/// so it is switched in only when somebody needs it, and out again at the next start.
final class Graph {
    let engine = AVAudioEngine()
    let bend = AVAudioUnitTimePitch(), hall = AVAudioUnitReverb()
    let guardian = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))

    init(_ stream: Stream) {
        hall.loadFactoryPreset(.largeHall2)
        hall.wetDryMix = 0
        hall.bypass = true
        bend.bypass = true
        let format = AVAudioFormat(standardFormatWithSampleRate: stream.rate, channels: 2)!
        let source = Graph.source(stream, format)
        for n in [source, bend, hall, guardian] { engine.attach(n) }
        engine.connect(source, to: bend, format: format)
        engine.connect(bend, to: hall, format: format)
        engine.connect(hall, to: guardian, format: format)
        engine.connect(guardian, to: engine.mainMixerNode, format: format)
    }

    /// The block belongs to the audio thread.
    private static func source(_ stream: Stream, _ format: AVAudioFormat) -> AVAudioSourceNode {
        let sound = stream.sound
        return AVAudioSourceNode(format: format) { [stream] _, _, frames, list in
            _ = stream   // lives as long as the engine does
            let b = UnsafeMutableAudioBufferListPointer(list)
            guard b.count >= 2, let l = b[0].mData, let r = b[1].mData else { return noErr }
            sound_render(sound, l.assumingMemoryBound(to: Float.self), r.assumingMemoryBound(to: Float.self), frames)
            return noErr
        }
    }

    /// The hall jumps to a new strength, which one would hear. So it goes there in small steps, 200 in a second. When it is empty it
    /// is switched off, or it would go on counting for nothing and use the battery. False when it has arrived.
    private(set) var wet: Float = 0
    func step() -> Bool {
        let d = wet - hall.wetDryMix
        guard d != 0 else {
            if wet == 0 { hall.bypass = true }
            return false
        }
        hall.wetDryMix = abs(d) < 1 ? wet : hall.wetDryMix + (d > 0 ? 1 : -1)
        return true
    }

    func set(_ t: Tone, on stream: Stream) {
        var s = t.shape(rate: stream.rate)
        sound_shape(stream.sound, &s)
        if t.bent { bend.bypass = false }
        bend.rate = t.on ? t.speed : 1
        bend.pitch = t.on ? t.pitch * 100 : 0
        wet = t.on ? t.space * 48 : 0
        if wet > 0 { hall.bypass = false }
    }
}
