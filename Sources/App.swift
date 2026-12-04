import SwiftUI
import AppKit
import Carbon.HIToolbox

@main
struct NotchCueApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        MenuBarExtra {
            ControlPanel()
                .environmentObject(Prompter.shared)
        } label: {
            Image(nsImage: MenuIcon.image)
                .accessibilityLabel("NotchCue")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var notch: NotchController?
    private var hotKeys: HotKeys?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        notch = NotchController(prompter: .shared)
        hotKeys = HotKeys()
    }

    private var settingsWindow: NSWindow?

    /// The same panel as the menu bar, in a regular window (notchcue://settings).
    func showSettingsWindow() {
        if settingsWindow == nil {
            let host = NSHostingController(rootView: ControlPanel().environmentObject(Prompter.shared))
            let w = NSWindow(contentViewController: host)
            w.title = "NotchCue Settings"
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.level = .floating
            w.center()
            settingsWindow = w
        }
        settingsWindow?.orderFrontRegardless()
    }

    /// notchcue://start, pause, toggle, restart, stop, settings, back, forward
    func application(_ application: NSApplication, open urls: [URL]) {
        let p = Prompter.shared
        for url in urls where url.scheme == "notchcue" {
            switch url.host ?? "" {
            case "start": if !p.isPlaying && p.countdown == nil { p.toggle() }
            case "pause": if p.isPlaying || p.countdown != nil { p.toggle() }
            case "toggle": p.toggle()
            case "restart": p.restart()
            case "stop": p.stop()
            case "settings":
                showSettingsWindow()
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                switch q?.first(where: { $0.name == "appearance" })?.value {
                case "light": settingsWindow?.appearance = NSAppearance(named: .aqua)
                case "dark": settingsWindow?.appearance = NSAppearance(named: .darkAqua)
                default: settingsWindow?.appearance = nil
                }
            case "back": p.nudge(lines: -1)
            case "forward": p.nudge(lines: 1)
            #if NOTCHCUE_TEST
            case "set": TestHooks.set(url)
            case "dump": TestHooks.dump()
            #endif
            default: break
            }
        }
    }
}

/// Template menu bar icon: the notch with two lines of text under it.
enum MenuIcon {
    static let image: NSImage = {
        let img = NSImage(size: NSSize(width: 18, height: 14), flipped: true) { _ in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 4.5, y: -2.5, width: 9, height: 6), xRadius: 2, yRadius: 2).fill()
            NSBezierPath(roundedRect: NSRect(x: 2.5, y: 6.5, width: 13, height: 1.8), xRadius: 0.9, yRadius: 0.9).fill()
            NSBezierPath(roundedRect: NSRect(x: 5, y: 10.4, width: 8, height: 1.8), xRadius: 0.9, yRadius: 0.9).fill()
            return true
        }
        img.isTemplate = true
        return img
    }()
}

/// System-wide shortcuts that work without Accessibility permission:
/// ⌃⌥Space play/pause, ⌃⌥↑ / ⌃⌥↓ nudge a line, ⌃⌥R restart.
final class HotKeys {
    private var refs: [EventHotKeyRef?] = []
    private var handler: EventHandlerRef?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hk = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hk)
            if status == noErr {
                let id = hk.id
                DispatchQueue.main.async { HotKeys.fire(id) }
            }
            return noErr
        }, 1, &spec, nil, &handler)

        let mods = UInt32(controlKey | optionKey)
        let keys = [kVK_Space, kVK_UpArrow, kVK_DownArrow, kVK_ANSI_R]
        for (i, key) in keys.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x4E43_5545), id: UInt32(i + 1)) // "NCUE"
            RegisterEventHotKey(UInt32(key), mods, id, GetApplicationEventTarget(), 0, &ref)
            refs.append(ref)
        }
    }

    static func fire(_ id: UInt32) {
        let p = Prompter.shared
        switch id {
        case 1: p.toggle()
        case 2: p.nudge(lines: -1)
        case 3: p.nudge(lines: 1)
        case 4: p.restart()
        default: break
        }
    }
}
