import AppKit
import SwiftUI
import Combine

struct NotchMetrics: Equatable {
    var notchWidth: CGFloat
    var notchHeight: CGFloat
    var hasNotch: Bool
}

final class CueState: ObservableObject {
    @Published var open = false
    @Published var metrics = NotchMetrics(notchWidth: 190, notchHeight: 32, hasNotch: false)
}

final class CuePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class CueHostingView: NSHostingView<CueRoot> {
    var onScroll: ((NSEvent) -> Void)?
    override func scrollWheel(with event: NSEvent) { onScroll?(event) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the borderless panel that grows out of the notch.
@MainActor
final class NotchController {
    static let shoulder: CGFloat = 10
    static let glowPad: CGFloat = 46

    private let p: Prompter
    private let state = CueState()
    private let panel: CuePanel
    private let host: CueHostingView
    private var bag = Set<AnyCancellable>()
    private var hideWork: DispatchWorkItem?
    private var hoverTimer: Timer?

    init(prompter: Prompter) {
        p = prompter
        panel = CuePanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 120),
                         styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.sharingType = prompter.hideFromSharing ? .none : .readOnly

        host = CueHostingView(rootView: CueRoot(p: prompter, state: state))
        host.sizingOptions = []
        host.onScroll = { [weak prompter] e in
            let dy = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 12
            prompter?.scroll(by: -dy)
        }
        panel.contentView = host
        p.makeDisplayLink = { [weak host] target, selector in host?.displayLink(target: target, selector: selector) }

        p.$isPlaying.combineLatest(p.$atStart, p.$countdown)
            .map { $0 || !$1 || $2 != nil }
            .removeDuplicates()
            .sink { [weak self] active in MainActor.assumeIsolated { self?.setActive(active) } }
            .store(in: &bag)

        p.$hideFromSharing
            .sink { [weak self] hide in MainActor.assumeIsolated { self?.panel.sharingType = hide ? .none : .readOnly } }
            .store(in: &bag)

        Publishers.Merge4(p.$fontSize.map { _ in () }, p.$width.map { _ in () }, p.$lines.map { _ in () },
                          p.$displayID.map { _ in () })
            .sink { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.layout() } } }
            .store(in: &bag)

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        }
        layout()
    }

    // MARK: Showing and hiding

    private func setActive(_ on: Bool) {
        hideWork?.cancel()
        if on {
            layout()
            if !panel.isVisible {
                state.open = false
                panel.orderFrontRegardless()
                DispatchQueue.main.async { MainActor.assumeIsolated { self.state.open = true } }
            } else {
                state.open = true
            }
            startHover()
        } else {
            state.open = false
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.panel.orderOut(nil)
                    self?.stopHover()
                    self?.p.isHolding = false
                }
            }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        }
    }

    // MARK: Layout

    nonisolated static func displayID(of screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// The chosen display if it is connected, otherwise the one with a notch, otherwise the menu bar display.
    static func targetScreen(for id: UInt32) -> NSScreen? {
        if id != 0, let chosen = NSScreen.screens.first(where: { displayID(of: $0) == id }) { return chosen }
        return NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
            ?? NSScreen.screens.first ?? NSScreen.main
    }

    static func metrics(for screen: NSScreen) -> NotchMetrics {
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let w = screen.frame.width - left.width - right.width
            return NotchMetrics(notchWidth: w, notchHeight: screen.safeAreaInsets.top, hasNotch: true)
        }
        let bar = NSStatusBar.system.thickness
        return NotchMetrics(notchWidth: 190, notchHeight: max(24, bar), hasNotch: false)
    }

    static func openSize(_ m: NotchMetrics, _ p: Prompter) -> CGSize {
        CGSize(width: max(m.notchWidth + 140, CGFloat(p.width)),
               height: m.notchHeight + p.viewportHeight + 14)
    }

    private func layout() {
        guard let screen = Self.targetScreen(for: p.displayID) else { return }
        let m = Self.metrics(for: screen)
        if state.metrics != m { state.metrics = m }
        let size = Self.openSize(m, p)
        // extra transparent room around the shape so the reading glow is not cut off
        let w = size.width + Self.shoulder * 2 + Self.glowPad * 2
        let h = size.height + Self.glowPad
        let f = screen.frame
        panel.setFrame(NSRect(x: f.midX - w / 2, y: f.maxY - h, width: w, height: h), display: true)
    }

    // MARK: Hover to hold

    private func startHover() {
        guard hoverTimer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkHover() }
        }
        RunLoop.main.add(t, forMode: .common)
        hoverTimer = t
    }

    private func stopHover() {
        hoverTimer?.invalidate()
        hoverTimer = nil
    }

    private func checkHover() {
        let f = panel.frame
        let inset = Self.shoulder + Self.glowPad
        let r = NSRect(x: f.minX + inset, y: f.minY + Self.glowPad,
                       width: f.width - inset * 2, height: f.height - Self.glowPad)
        let inside = state.open && panel.isVisible && r.contains(NSEvent.mouseLocation)
        if p.isHolding != inside { p.isHolding = inside }
    }
}
