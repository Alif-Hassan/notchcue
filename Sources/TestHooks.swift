#if NOTCHCUE_TEST
import AppKit

/// Only compiled into test builds (NOTCHCUE_TEST): lets a script drive settings and read state.
enum TestHooks {
    static func set(_ url: URL) {
        let p = Prompter.shared
        for q in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            let v = q.value ?? ""
            switch q.name {
            case "script": p.script = v
            case "scriptFile": p.script = (try? String(contentsOfFile: v, encoding: .utf8)) ?? p.script
            case "wpm": p.wpm = Double(v) ?? p.wpm
            case "fontSize": p.fontSize = Double(v) ?? p.fontSize
            case "width": p.width = Double(v) ?? p.width
            case "lines": p.lines = Double(v) ?? p.lines
            case "countdown": p.countdownSeconds = Int(v) ?? p.countdownSeconds
            case "sounds": p.sounds = v == "1"
            case "voice": p.voiceLevel = v == "1"
            case "hide": p.hideFromSharing = v == "1"
            case "display": p.displayID = UInt32(v) ?? 0
            case "offset": p.offset = CGFloat(Double(v) ?? 0)
            default: break
            }
        }
    }

    static func dump() {
        let p = Prompter.shared
        let panel = NSApp.windows.first { $0 is CuePanel }
        let info: [String: Any] = [
            "status": "\(p.status)", "isPlaying": p.isPlaying, "isHolding": p.isHolding,
            "offset": Double(p.offset), "maxOffset": Double(p.maxOffset), "textHeight": Double(p.textHeight),
            "lineHeight": Double(p.lineHeight), "pps": Double(p.pointsPerSecond), "wordCount": p.wordCount,
            "remaining": p.remaining, "countdown": p.countdown ?? -1, "level": Double(p.level),
            "panelVisible": panel?.isVisible ?? false, "sfxEngine": SoundFX.shared.debugState,
            "panelFrame": panel.map { NSStringFromRect($0.frame) } ?? "",
            "screens": NSScreen.screens.map { NSStringFromRect($0.frame) },
        ]
        let path = NSTemporaryDirectory() + "notchcue-state.json"
        if let data = try? JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }
}
#endif
