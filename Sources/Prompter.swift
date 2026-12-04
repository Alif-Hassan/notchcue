import AppKit
import SwiftUI
import Combine
import QuartzCore

/// Values that change every frame while reading. Kept apart from Prompter so that only the
/// views that draw them redraw at frame rate, not the settings panel or the whole cue.
final class Playhead: ObservableObject {
    @Published var offset: CGFloat = 0
}

/// Smoothed microphone loudness, 0...1. Its own object for the same reason as Playhead.
final class Loudness: ObservableObject {
    @Published var level: CGFloat = 0
}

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
    @Published var script: String {
        didSet {
            d.set(script, forKey: K.script)
            wordCount = Self.countWords(script)
            if wordCount == 0, isActive { stop() }
            refreshDerived()
        }
    }
    @Published var wpm: Double { didSet { d.set(wpm, forKey: K.wpm); refreshDerived() } }
    @Published var fontSize: Double { didSet { d.set(fontSize, forKey: K.size); reflowAt = CACurrentMediaTime() } }
    @Published var width: Double { didSet { d.set(width, forKey: K.width); reflowAt = CACurrentMediaTime() } }
    @Published var lines: Double { didSet { d.set(lines, forKey: K.lines) } }
    /// When the text size or width last changed. A height change soon after is a reflow of the
    /// same words; any other height change comes from editing the script.
    private var reflowAt: CFTimeInterval = 0
    @Published var inkIndex: Int { didSet { d.set(inkIndex, forKey: K.ink) } }
    @Published var hideFromSharing: Bool { didSet { d.set(hideFromSharing, forKey: K.hide) } }
    @Published var voiceLevel: Bool {
        didSet {
            d.set(voiceLevel, forKey: K.voice)
            // Ask for the microphone now, not later in the middle of a call
            if voiceLevel, !oldValue { meter.requestAccess { [weak self] ok in if !ok { self?.micWasDenied() } } }
            updateMeter()
        }
    }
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
    /// Frame-rate values live here; see Playhead.
    let head = Playhead()
    var offset: CGFloat {
        get { head.offset }
        set { head.offset = newValue; refreshDerived() }
    }
    let loudness = Loudness()
    var level: CGFloat { loudness.level }

    @Published var textHeight: CGFloat = 0 {
        didSet {
            // Keep the reader on the same words when the same text reflows to a new size or width.
            // An edit keeps the position as it is, so adding to the end doesn't jump ahead.
            let reflow = CACurrentMediaTime() - reflowAt < 1
            if reflow, oldValue > 0, textHeight > 0, offset > 0, abs(textHeight - oldValue) > 0.5 {
                offset = min(endOffset, offset * textHeight / oldValue)
            } else if offset > endOffset {
                offset = endOffset
            }
            refreshDerived()
        }
    }
    @Published private(set) var wordCount = 0
    @Published private(set) var micDenied = false

    // Coarse, rarely changing views of the playhead, for everything that doesn't need every frame
    @Published private(set) var atStart = true
    @Published private(set) var atEnd = false
    @Published private(set) var remainingSeconds = 0

    private var ticker: CADisplayLink?
    /// Set by NotchController: a display link from the cue's own view.
    var makeDisplayLink: (@MainActor (NSObject, Selector) -> CADisplayLink?)?
    private var lastTick = CACurrentMediaTime()
    private let meter = VoiceMeter()
    private var closeAfterEnd: DispatchWorkItem?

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
        meter.onLevel = { [weak self] v in
            guard let self else { return }
            // fast attack, slower release
            let target = CGFloat(v), level = self.loudness.level
            let next = target > level ? level * 0.4 + target * 0.6 : level * 0.85 + target * 0.15
            if abs(next - level) > 0.005 { self.loudness.level = next }
        }
        refreshDerived()
    }

    // MARK: Geometry in points

    var lineSpacing: CGFloat { CGFloat(fontSize) * 0.22 }
    var lineHeight: CGFloat {
        let f = NSFont.systemFont(ofSize: CGFloat(fontSize), weight: .semibold)
        return ceil(f.ascender - f.descender + f.leading) + lineSpacing
    }
    var viewportHeight: CGFloat { lineHeight * CGFloat(lines) + lineHeight * 0.3 }
    /// Where the scroll stops visually: the last line at the top of the viewport.
    var maxOffset: CGFloat { max(0, textHeight - lineHeight) }
    /// Where reading ends. At least one line's worth, so a one-line script still gets its reading time.
    var endOffset: CGFloat { textHeight > 0 ? max(maxOffset, lineHeight) : 0 }

    /// Words per minute converted to points per second using the measured line count.
    var pointsPerSecond: CGFloat {
        guard textHeight > 0, wordCount > 0 else { return 0 }
        let totalLines = max(1, textHeight / lineHeight)
        let wordsPerLine = max(1, CGFloat(wordCount) / totalLines)
        return CGFloat(wpm) / 60 / wordsPerLine * lineHeight
    }

    var remaining: TimeInterval {
        let pps = pointsPerSecond
        return pps > 0 ? TimeInterval(max(0, endOffset - offset) / pps) : 0
    }

    var isActive: Bool { isPlaying || !atStart || countdown != nil }

    var status: Status {
        if countdown != nil { return .countdown }
        if isPlaying { return isHolding ? .holding : .live }
        if !atStart { return atEnd ? .finished : .paused }
        return .ready
    }

    /// Updates the coarse published values, only when they actually change.
    private func refreshDerived() {
        let start = offset <= 0
        let end = endOffset > 0 && offset >= endOffset - 0.5
        let secs = Int(remaining.rounded())
        if start != atStart { atStart = start }
        if end != atEnd { atEnd = end }
        if secs != remainingSeconds { remainingSeconds = secs }
    }

    var totalDurationText: String { Self.clock(Double(wordCount) / max(1, wpm) * 60) }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    // MARK: Controls

    func toggle() {
        cancelAutoClose()
        if countdown != nil {
            cancelCountdown()
            sfx(.pause)
        } else if isPlaying {
            setPlaying(false)
            sfx(.pause)
        } else {
            guard wordCount > 0 else { return }
            if atEnd { offset = 0 }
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
        cancelAutoClose()
        cancelCountdown()
        offset = 0
    }

    func stop() {
        cancelAutoClose()
        cancelCountdown()
        setPlaying(false)
        offset = 0
        updateMeter()
    }

    private func beginScrolling() {
        setPlaying(true)
    }

    /// The frame ticker only runs while scrolling, so an idle NotchCue costs nothing.
    private func setPlaying(_ on: Bool) {
        if isPlaying != on { isPlaying = on }
        if on, ticker == nil {
            lastTick = CACurrentMediaTime()
            // Synced to the refresh rate of the display the cue is on. The cue's view supplies the
            // link, so it follows the cue to another display instead of stopping with the old one.
            let target = TickTarget(self), id = displayID, make = makeDisplayLink
            MainActor.assumeIsolated {
                let link = make?(target, #selector(TickTarget.step))
                    ?? NotchController.targetScreen(for: id)?.displayLink(target: target, selector: #selector(TickTarget.step))
                link?.add(to: .main, forMode: .common)
                target.owner?.ticker = link
            }
        } else if !on {
            ticker?.invalidate()
            ticker = nil
        }
    }

    private func cancelAutoClose() {
        closeAfterEnd?.cancel()
        closeAfterEnd = nil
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
        cancelAutoClose()
        offset = min(endOffset, max(0, offset + points))
    }

    // MARK: Ticker

    fileprivate func tick() {
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(0.1, now - lastTick))
        lastTick = now
        guard isPlaying, !isHolding else { return }
        let next = offset + pointsPerSecond * dt
        if next >= endOffset {
            offset = endOffset
            setPlaying(false)
            sfx(.end)
            updateMeter()
            scheduleAutoClose()
        } else {
            offset = next
        }
    }

    /// A finished cue tucks itself back into the notch after a moment, so it never hangs over the screen.
    private func scheduleAutoClose() {
        cancelAutoClose()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isPlaying, self.countdown == nil, self.atEnd else { return }
            self.stop()
        }
        closeAfterEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    // MARK: Voice level

    private func updateMeter() {
        let want = voiceLevel && isPlaying
        meter.setWanted(want, onDenied: { [weak self] in self?.micWasDenied() })
        if !want, loudness.level != 0 { loudness.level = 0 }
        if want { micDenied = false }
    }

    private func micWasDenied() {
        micDenied = true
        voiceLevel = false
    }

    // MARK: Helpers

    /// CADisplayLink keeps a strong reference to its target; this small object holds Prompter weakly.
    private final class TickTarget: NSObject {
        weak var owner: Prompter?
        init(_ owner: Prompter) { self.owner = owner }
        @objc func step(_ link: CADisplayLink) { owner?.tick() }
    }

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
