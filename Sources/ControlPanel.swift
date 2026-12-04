import SwiftUI
import ServiceManagement

/// The window that opens from the menu bar icon.
struct ControlPanel: View {
    @EnvironmentObject var p: Prompter
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var screens = ScreenItem.all()

    private var displayFooter: String {
        if p.displayID == 0 {
            return "Uses the display with a notch, otherwise your main display"
        }
        if !screens.contains(where: { $0.id == p.displayID }) {
            return "That display isn't connected, so the cue uses Automatic until it is"
        }
        return "The cue hangs from the top centre of this display"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            transport
            Form {
                Section {
                    TextEditor(text: $p.script)
                        .font(.system(size: 13))
                        .frame(height: 150)
                        .scrollContentBackground(.hidden)
                } header: {
                    Text("Script")
                } footer: {
                    Text("\(p.wordCount) words · \(p.totalDurationText) at \(Int(p.wpm)) wpm")
                        .monospacedDigit()
                }

                Section {
                    Picker("Show on", selection: $p.displayID) {
                        Text("Automatic").tag(UInt32(0))
                        ForEach(screens) { s in
                            Text(s.name).tag(s.id)
                        }
                        if p.displayID != 0, !screens.contains(where: { $0.id == p.displayID }) {
                            Text("Disconnected display").tag(p.displayID)
                        }
                    }
                } header: {
                    Text("Display")
                } footer: {
                    Text(displayFooter)
                }

                Section("Reading") {
                    ValueSlider(title: "Speed", value: $p.wpm, range: 80...220, step: 5, unit: "wpm")
                    ValueSlider(title: "Text size", value: $p.fontSize, range: 14...32, step: 1, unit: "pt")
                    ValueSlider(title: "Width", value: $p.width, range: 360...760, step: 10, unit: "pt")
                    ValueSlider(title: "Lines shown", value: $p.lines, range: 2...6, step: 1, unit: "")
                    HStack {
                        Text("Text colour")
                        Spacer()
                        HStack(spacing: 10) {
                            ForEach(Prompter.inks.indices, id: \.self) { i in
                                Swatch(color: Prompter.inks[i].color, name: Prompter.inks[i].name,
                                       selected: p.inkIndex == i) { p.inkIndex = i }
                            }
                        }
                    }
                    Picker("Countdown", selection: $p.countdownSeconds) {
                        Text("Off").tag(0)
                        Text("3 s").tag(3)
                        Text("5 s").tag(5)
                    }
                    .pickerStyle(.segmented)
                    Toggle(isOn: $p.glow) {
                        Text("Glow while reading")
                        Text("Soft light around the cue in your text colour")
                    }
                }

                Section("Privacy") {
                    Toggle(isOn: $p.hideFromSharing) {
                        Text("Hide from screen sharing")
                        Text("Also hidden from recordings and screenshots")
                    }
                    Toggle(isOn: $p.voiceLevel) {
                        Text("Voice level")
                        Text(p.micDenied
                             ? "Microphone access is off. Turn it on in System Settings › Privacy & Security › Microphone"
                             : "The glow follows how loud you speak. Nothing is recorded")
                    }
                }

                Section("Sound") {
                    Toggle(isOn: $p.sounds) {
                        Text("Sound effects")
                        Text("Soft ticks and chimes for the countdown, pausing and the last line. People on a call may hear them through your mic")
                    }
                }

                Section("Shortcuts") {
                    ShortcutRow(title: "Play or pause", keys: ["⌃", "⌥", "Space"])
                    ShortcutRow(title: "Back or forward a line", keys: ["⌃", "⌥", "↑ ↓"])
                    ShortcutRow(title: "Restart", keys: ["⌃", "⌥", "R"])
                    HStack {
                        Text("Hold")
                        Spacer()
                        Text("Hover over the cue").foregroundStyle(.secondary)
                    }
                }

                Section {
                    Toggle("Open at login", isOn: Binding(get: { openAtLogin }, set: setLogin))
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)

            Divider()
            HStack {
                Text("NotchCue \(Self.version)").foregroundStyle(.secondary)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .font(.system(size: 12))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 360, height: 680)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = ScreenItem.all()
        }
        .onAppear { screens = ScreenItem.all() }
    }

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            Text("NotchCue")
                .font(.system(size: 15, weight: .semibold))
            Spacer()
            HStack(spacing: 6) {
                Circle().fill(dotColor).frame(width: 7, height: 7)
                Text(statusLine)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 12))
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var transport: some View {
        HStack(spacing: 8) {
            Button {
                p.toggle()
            } label: {
                Label(playTitle, systemImage: p.countdown != nil ? "xmark" : (p.isPlaying ? "pause.fill" : "play.fill"))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(p.wordCount == 0)

            Button {
                if p.isPlaying { p.restart() } else { p.stop() }
            } label: {
                Image(systemName: p.isPlaying || p.atStart ? "arrow.counterclockwise" : "xmark")
                    .frame(width: 20)
            }
            .controlSize(.large)
            .help(p.isPlaying || p.atStart ? "Restart from the top" : "Close the cue")
            .disabled(!p.isActive)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 4)
    }

    private var playTitle: String {
        if p.countdown != nil { return "Cancel" }
        if p.isPlaying { return "Pause" }
        if p.status == .paused { return "Resume" }
        if p.status == .finished { return "Start again" }
        return "Start"
    }

    private var statusLine: String {
        switch p.status {
        case .countdown: return "Starting in \(p.countdown ?? 0)"
        case .live, .holding, .paused: return "\(Prompter.clock(TimeInterval(p.remainingSeconds))) left"
        case .finished: return "Finished"
        case .ready: return "Ready"
        }
    }

    private var dotColor: Color {
        switch p.status {
        case .live: return .red
        case .holding, .paused, .countdown: return .yellow
        default: return Color.secondary.opacity(0.5)
        }
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {}
        openAtLogin = SMAppService.mainApp.status == .enabled
    }
}

struct ScreenItem: Identifiable, Hashable {
    let id: UInt32
    let name: String

    @MainActor static func all() -> [ScreenItem] {
        let screens = NSScreen.screens
        return screens.enumerated().map { i, s in
            var name = s.localizedName
            if screens.filter({ $0.localizedName == s.localizedName }).count > 1 { name += " \(i + 1)" }
            if s.safeAreaInsets.top > 0 { name += " · notch" }
            if i == 0 { name += " · menu bar" }
            return ScreenItem(id: NotchController.displayID(of: s), name: name)
        }
    }
}

struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(unit.isEmpty ? "\(Int(value))" : "\(Int(value)) \(unit)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range, step: step)
                .labelsHidden()
        }
    }
}

struct Swatch: View {
    let color: Color
    let name: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.2), lineWidth: 0.5))
                .frame(width: 18, height: 18)
                .padding(3)
                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: selected ? 2 : 0))
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel("\(name) text")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ShortcutRow: View {
    let title: String
    let keys: [String]

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            HStack(spacing: 3) {
                ForEach(keys, id: \.self) { k in
                    Text(k)
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 5)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.07)))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                }
            }
            .foregroundStyle(.secondary)
        }
    }
}
