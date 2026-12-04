import AVFoundation

/// Reads microphone loudness only. No audio is stored or sent anywhere.
final class VoiceMeter: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private(set) var running = false

    func start(onLevel: @escaping (Float) -> Void, onDenied: @escaping () -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            begin(onLevel)
        case .notDetermined:
            running = true // block duplicate requests while the prompt is up
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                DispatchQueue.main.async {
                    self.running = false
                    if ok { self.begin(onLevel) } else { onDenied() }
                }
            }
        default:
            onDenied()
        }
    }

    private func begin(_ onLevel: @escaping (Float) -> Void) {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { return }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let ch = buffer.floatChannelData?[0] else { return }
            let n = Int(buffer.frameLength)
            guard n > 0 else { return }
            var sum: Float = 0
            for i in 0..<n { sum += ch[i] * ch[i] }
            let rms = (sum / Float(n)).squareRoot()
            let db = 20 * log10(max(rms, 0.000_01))
            let norm = max(0, min(1, (db + 52) / 40)) // about -52 dB (room) to -12 dB (loud voice)
            DispatchQueue.main.async { onLevel(norm) }
        }
        do {
            try engine.start()
            running = true
        } catch {
            input.removeTap(onBus: 0)
            running = false
        }
    }

    func stop() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        running = false
    }
}
