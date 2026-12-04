import AVFoundation

/// Soft interface sounds, synthesised once at launch so there are no audio files to ship.
/// Bell tones are a few decaying partials; ticks are short filtered clicks with a small body.
final class SoundFX: @unchecked Sendable {
    static let shared = SoundFX()

    enum Cue: CaseIterable { case tick, go, pause, resume, end }

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var buffers: [Cue: AVAudioPCMBuffer] = [:]
    private var idleStop: DispatchWorkItem?

    /// Overall level; kept low because a call's microphone can pick it up.
    var volume: Float = 0.55

    private init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        buffers[.tick] = render(0.16) { t in
            Self.click(t, freq: 1_850, decay: 70) * 0.55 + Self.bell(t, freq: 880, decay: 22) * 0.25
        }
        buffers[.go] = render(0.9) { t in
            Self.bell(t, freq: 784, decay: 5.5) * 0.5 + Self.bell(t - 0.09, freq: 1_175, decay: 4.5) * 0.55
        }
        buffers[.pause] = render(0.14) { t in
            Self.click(t, freq: 900, decay: 60) * 0.5 + Self.bell(t, freq: 523, decay: 30) * 0.3
        }
        buffers[.resume] = render(0.14) { t in
            Self.click(t, freq: 1_400, decay: 60) * 0.5 + Self.bell(t, freq: 784, decay: 30) * 0.3
        }
        buffers[.end] = render(1.4) { t in
            Self.bell(t, freq: 1_047, decay: 3.6) * 0.45 + Self.bell(t - 0.16, freq: 784, decay: 3.0) * 0.5
        }
    }

    /// Main thread only. The engine runs just long enough to play the sound, then stops,
    /// so the audio hardware isn't kept awake between cues.
    func play(_ cue: Cue) {
        guard let buffer = buffers[cue] else { return }
        idleStop?.cancel()
        if !engine.isRunning {
            do { try engine.start() } catch { return }
        }
        player.volume = volume
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !player.isPlaying { player.play() }
        let seconds = Double(buffer.frameLength) / format.sampleRate
        let work = DispatchWorkItem { [weak self] in
            self?.player.stop()
            self?.engine.stop()
        }
        idleStop = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 2, execute: work)
    }

    #if NOTCHCUE_TEST
    var debugState: String { "engine=\(engine.isRunning) player=\(player.isPlaying)" }
    #endif

    // MARK: Synthesis

    private func render(_ seconds: Double, _ wave: (Double) -> Double) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(seconds * format.sampleRate)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let ch = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = frames
        let sr = format.sampleRate
        for i in 0..<Int(frames) {
            let t = Double(i) / sr
            // 3 ms fade in and a short fade out so nothing pops
            let fadeIn = min(1, t / 0.003)
            let fadeOut = min(1, (seconds - t) / 0.02)
            ch[i] = Float(wave(t) * fadeIn * fadeOut)
        }
        return buf
    }

    /// A struck bell: fundamental plus two quiet inharmonic partials, exponential decay.
    private static func bell(_ t: Double, freq: Double, decay: Double) -> Double {
        guard t >= 0 else { return 0 }
        let env = exp(-decay * t) * min(1, t / 0.004)
        let w = 2 * Double.pi * freq * t
        return env * (sin(w) + 0.28 * sin(w * 2.76) + 0.12 * sin(w * 5.4))
    }

    /// A short click with a pitched core, like a soft key press.
    private static func click(_ t: Double, freq: Double, decay: Double) -> Double {
        guard t >= 0 else { return 0 }
        let env = exp(-decay * t)
        return env * sin(2 * Double.pi * freq * t * (1 - 0.35 * t))
    }
}
