import AVFoundation

/// Reads microphone loudness only. No audio is stored or sent anywhere.
/// Main thread only, apart from the tap, which hops back to main with each level.
final class VoiceMeter: @unchecked Sendable {
    private var engine = AVAudioEngine()
    private var wanted = false
    private var running = false
    private var configObserver: NSObjectProtocol?

    /// Called on the main thread with a 0...1 loudness.
    var onLevel: ((Float) -> Void)?

    /// Asks for microphone access if it hasn't been decided yet. Calls back on the main thread.
    func requestAccess(_ done: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: done(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { done(ok) } }
        default: done(false)
        }
    }

    /// Turns metering on or off. Safe to call repeatedly; a late permission answer never
    /// starts the meter once it is no longer wanted.
    func setWanted(_ want: Bool, onDenied: @escaping () -> Void) {
        wanted = want
        guard want else { stop(); return }
        guard !running else { return }
        requestAccess { [weak self] ok in
            guard let self else { return }
            if !ok { onDenied(); return }
            if self.wanted, !self.running { self.start() }
        }
    }

    private func start() {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let ch = buffer.floatChannelData?[0] else { return }
            let n = Int(buffer.frameLength)
            guard n > 0 else { return }
            var sum: Float = 0
            for i in 0..<n { sum += ch[i] * ch[i] }
            let rms = (sum / Float(n)).squareRoot()
            let db = 20 * log10(max(rms, 0.000_01))
            let norm = max(0, min(1, (db + 52) / 40)) // about -52 dB (room) to -12 dB (loud voice)
            DispatchQueue.main.async { self?.onLevel?(norm) }
        }
        do {
            try engine.start()
            running = true
        } catch {
            input.removeTap(onBus: 0)
            running = false
            return
        }
        // The engine stops itself when the input device changes (AirPods, a USB mic).
        // Start again on the new device instead of going quiet.
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            guard let self, self.running else { return }
            self.stop()
            self.engine = AVAudioEngine()
            if self.wanted { self.start() }
        }
    }

    private func stop() {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        running = false
    }
}
