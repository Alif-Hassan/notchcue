import AppKit
import SwiftUI
import Combine
import QuartzCore

/// The teleprompter's state: the script, reading settings and the scroll position.
/// All mutation happens on the main thread.
final class Prompter: ObservableObject {
    static let shared = Prompter()

    /// Each text colour carries a two-tone glow: analogous hues so the gradient stays quiet.
    struct Ink { let name: String; let color: Color; let glow: [Color] }
    static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }
    static let inks: [Ink] = [
        Ink(name: "White", color: .white, glow: [rgb(0xC9DDFF), rgb(0xFFE4CF)]),
        Ink(name: "Warm", color: rgb(0xFFE7B8), glow: [rgb(0xFFD08A), rgb(0xFF9E7E)]),
        Ink(name: "Mint", color: rgb(0xC9F2D8), glow: [rgb(0x9EEFC2), rgb(0x8ED6EE)]),
        Ink(name: "Sky", color: rgb(0xCDE4FF), glow: [rgb(0x96CCFF), rgb(0x9FE3E6)]),
    ]
    var ink: Ink { Self.inks[min(max(0, inkIndex), Self.inks.count - 1)] }

    enum Status { case ready, countdown, live, holding, paused, finished }

    private enum K {
        static let script = "script", wpm = "wpm", size = "fontSize", width = "width"
        static let lines = "lines", ink = "ink", hide = "hideFromSharing", voice = "voiceLevel"
        static let glow = "glow", display = "displayID", countdown = "countdownSeconds", sounds = "sounds"
    }
    private let d = UserDefaults.standard

    // Settings (persisted)
    @Published var script: String { didSet { d.set(script, forKey: K.script); wordCount = Self.countWords(script) } }
    @Published var wpm: Double { didSet { d.set(wpm, forKey: K.wpm) } }
    @Published var fontSize: Double { didSet { d.set(fontSize, forKey: K.size) } }
    @Published var width: Double { didSet { d.set(width, forKey: K.width) } }
    @Published var lines: Double { didSet { d.set(lines, forKey: K.lines) } }
    @Published var inkIndex: Int { didSet { d.set(inkIndex, forKey: K.ink) } }
    @Published var hideFromSharing: Bool { didSet { d.set(hideFromSharing, forKey: K.hide) } }
    @Published var voiceLevel: Bool { didSet { d.set(voiceLevel, forKey: K.voice); updateMeter() } }
    @Published var glow: Bool { didSet { d.set(glow, forKey: K.glow) } }
    /// CGDirectDisplayID of the chosen screen; 0 means automatic.
    @Published var displayID: UInt32 { didSet { d.set(Int(displayID), forKey: K.display) } }
    /// Seconds to count down before scrolling from the top; 0 turns it off.
    @Published var countdownSeconds: Int { didSet { d.set(countdownSeconds, forKey: K.countdown) } }
    /// The number currently shown while counting down, nil otherwise.
    @Published private(set) var countdown: Int?
    private var countdownTimer: Timer?

    // Live state
    @Published private(set) var isPlaying = false
    @Published var isHolding = false {
        didSet {
            if isPlaying, oldValue != isHolding { sfx(isHolding ? .pause : .resume) }
        }
    }
    @Published var sounds: Bool { didSet { d.set(sounds, forKey: K.sounds) } }
    @Published var offset: CGFloat = 0
    @Published var textHeight: CGFloat = 0
    @Published private(set) var level: CGFloat = 0
    @Published private(set) var wordCount = 0
    @Published private(set) var micDenied = false

    private var ticker: Timer?
    private var lastTick = CACurrentMediaTime()
    private let meter = VoiceMeter()

    private init() {
        script = d.string(forKey: K.script) ?? Self.sample
        wpm = d.object(forKey: K.wpm) as? Double ?? 140
        fontSize = d.object(forKey: K.size) as? Double ?? 20
        width = d.object(forKey: K.width) as? Double ?? 520
        lines = d.object(forKey: K.lines) as? Double ?? 3
        inkIndex = min(Self.inks.count - 1, max(0, d.integer(forKey: K.ink)))
        hideFromSharing = d.object(forKey: K.hide) as? Bool ?? true
        voiceLevel = d.object(forKey: K.voice) as? Bool ?? false
        glow = d.object(forKey: K.glow) as? Bool ?? true
        displayID = UInt32(clamping: d.integer(forKey: K.display))
        countdownSeconds = d.object(forKey: K.countdown) as? Int ?? 3
        sounds = d.object(forKey: K.sounds) as? Bool ?? true
        wordCount = Self.countWords(script)
        startTicker()
    }

    // MARK: Geometry in points

    var lineSpacing: CGFloat { CGFloat(fontSize) * 0.22 }
    var lineHeight: CGFloat {
        let f = NSFont.systemFont(ofSize: CGFloat(fontSize), weight: .semibold)
        return ceil(f.ascender - f.descender + f.leading) + lineSpacing
    }
    var viewportHeight: CGFloat { lineHeight * CGFloat(lines) + lineHeight * 0.3 }
    var maxOffset: CGFloat { max(0, textHeight - lineHeight) }

    /// Words per minute converted to points per second using the measured line count.
    var pointsPerSecond: CGFloat {
        guard textHeight > 0, wordCount > 0 else { return 0 }
        let totalLines = max(1, textHeight / lineHeight)
        let wordsPerLine = max(1, CGFloat(wordCount) / totalLines)
        return CGFloat(wpm) / 60 / wordsPerLine * lineHeight
    }

    var remaining: TimeInterval {
        let pps = pointsPerSecond
        return pps > 0 ? TimeInterval((maxOffset - offset) / pps) : 0
    }

    var isActive: Bool { isPlaying || offset > 0 || countdown != nil }

    var status: Status {
        if countdown != nil { return .countdown }
        if isPlaying { return isHolding ? .holding : .live }
        if offset > 0 { return offset >= maxOffset - 0.5 ? .finished : .paused }
        return .ready
    }

    var totalDurationText: String { Self.clock(Double(wordCount) / max(1, wpm) * 60) }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    // MARK: Controls

    func toggle() {
        if countdown != nil {
            cancelCountdown()
            sfx(.pause)
        } else if isPlaying {
            isPlaying = false
            sfx(.pause)
        } else {
            guard wordCount > 0 else { return }
            if maxOffset > 0, offset >= maxOffset - 0.5 { offset = 0 }
            // Count down only when starting from the top; resuming mid-script is immediate
            if offset == 0, countdownSeconds > 0 {
                beginCountdown()
                return
            }
            sfx(offset == 0 ? .go : .resume)
            beginScrolling()
        }
        updateMeter()
    }

    private func sfx(_ cue: SoundFX.Cue) {
        if sounds { SoundFX.shared.play(cue) }
    }

    func restart() {
        cancelCountdown()
        offset = 0
    }

    func stop() {
        cancelCountdown()
        isPlaying = false
        offset = 0
        updateMeter()
    }

    private func beginScrolling() {
        lastTick = CACurrentMediaTime()
        isPlaying = true
    }

    private func beginCountdown() {
        countdown = countdownSeconds
        sfx(.tick)
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.countdownStep() }
        RunLoop.main.add(t, forMode: .common)
        countdownTimer = t
    }

    private func countdownStep() {
        guard let n = countdown else { return }
        if n > 1 {
            countdown = n - 1
            sfx(.tick)
        } else {
            countdownTimer?.invalidate()
            countdownTimer = nil
            countdown = nil
            sfx(.go)
            beginScrolling()
            updateMeter()
        }
    }

    private func cancelCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        countdown = nil
    }

    func nudge(lines n: CGFloat) { scroll(by: n * lineHeight) }

    func scroll(by points: CGFloat) {
        offset = min(maxOffset, max(0, offset + points))
    }

    // MARK: Ticker

    private func startTicker() {
        let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(0.1, now - lastTick))
        lastTick = now
        guard isPlaying, !isHolding else { return }
        let next = offset + pointsPerSecond * dt
        if next >= maxOffset {
            offset = maxOffset
            isPlaying = false
            sfx(.end)
            updateMeter()
        } else {
            offset = next
        }
    }

    // MARK: Voice level

    private func updateMeter() {
        let want = voiceLevel && isPlaying
        if want && !meter.running {
            meter.start(onLevel: { [weak self] v in
                guard let self else { return }
                // fast attack, slower release
                let target = CGFloat(v)
                self.level = target > self.level ? self.level * 0.4 + target * 0.6 : self.level * 0.85 + target * 0.15
            }, onDenied: { [weak self] in
                self?.micDenied = true
                self?.voiceLevel = false
            })
        } else if !want && meter.running {
            meter.stop()
            level = 0
        }
        if want { micDenied = false }
    }

    // MARK: Helpers

    static func countWords(_ s: String) -> Int {
        s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    static let sample = """
    Thanks, everyone. I'll keep this to five minutes.

    Last quarter we set out to cut setup time for new teams. We shipped the guided import in week three, and the median time to first project dropped from 26 minutes to 9.

    Two things worked better than we expected. Teams that import a spreadsheet stick around, and support tickets about setup fell by a third.

    One thing did not. Almost nobody opens the video tutorial, so we're folding those tips into the checklist itself.

    For next quarter I'm asking for two engineers to build shared templates. I'll put the plan in the doc after this call.

    That's it from me. Happy to take questions.
    """
}
