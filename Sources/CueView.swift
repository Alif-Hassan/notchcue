import SwiftUI

/// The notch silhouette: concave shoulders where it meets the top edge, rounded bottom corners.
struct NotchShape: Shape {
    var bottomRadius: CGFloat
    var shoulder: CGFloat

    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let s = shoulder
        let w = rect.width, h = rect.height
        let r = min(bottomRadius, (w - 2 * s) / 2, h - s)
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: w, y: 0))
        p.addQuadCurve(to: CGPoint(x: w - s, y: s), control: CGPoint(x: w - s, y: 0))
        p.addLine(to: CGPoint(x: w - s, y: h - r))
        p.addQuadCurve(to: CGPoint(x: w - s - r, y: h), control: CGPoint(x: w - s, y: h))
        p.addLine(to: CGPoint(x: s + r, y: h))
        p.addQuadCurve(to: CGPoint(x: s, y: h - r), control: CGPoint(x: s, y: h))
        p.addLine(to: CGPoint(x: s, y: s))
        p.addQuadCurve(to: CGPoint(x: 0, y: 0), control: CGPoint(x: s, y: 0))
        p.closeSubpath()
        return p
    }
}

struct TextHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct CueRoot: View {
    @ObservedObject var p: Prompter
    @ObservedObject var state: CueState

    var body: some View {
        let m = state.metrics
        let open = NotchController.openSize(m, p)
        let w = state.open ? open.width : m.notchWidth
        let h = state.open ? open.height : m.notchHeight
        let r: CGFloat = state.open ? 22 : (m.hasNotch ? 10 : 8)
        let s = NotchController.shoulder
        let glowColors = p.ink.glow
        // Glow only while the script is actually being read
        let reading = state.open && p.glow && p.status == .live
        let gradient = LinearGradient(colors: [glowColors[0], glowColors[1], glowColors[0]],
                                      startPoint: .leading, endPoint: .trailing)

        ZStack(alignment: .top) {
            // Light spilling from under the cue: a two-tone gradient with fine grain
            GlowStrength(loudness: p.loudness, followsVoice: p.voiceLevel) { strength in
                GrainyGlow(gradient: gradient, width: w + 2 * s, height: h, radius: r, shoulder: s)
                    .opacity(reading ? min(1, 0.95 * strength) : 0)
            }

            ZStack(alignment: .top) {
                Color.black
                CueContent(p: p, metrics: m, size: open)
                    .frame(width: open.width, height: open.height)
                    .opacity(state.open ? 1 : 0)
                    .blur(radius: state.open ? 0 : 6)
                    .scaleEffect(state.open ? 1 : 0.94, anchor: .top)
            }
            .frame(width: w + 2 * s, height: h, alignment: .top)
            .clipShape(NotchShape(bottomRadius: r, shoulder: s))
            .overlay(
                // a hairline rim of the same light along the lower edge
                GlowStrength(loudness: p.loudness, followsVoice: p.voiceLevel) { strength in
                    NotchShape(bottomRadius: r, shoulder: s)
                        .stroke(gradient, lineWidth: 1)
                        .opacity(reading ? 0.45 * strength : 0)
                        .frame(width: w + 2 * s, height: h)
                }
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.42, dampingFraction: 0.88), value: state.open)
        .animation(.spring(response: 0.32, dampingFraction: 1), value: open)
        .animation(.easeOut(duration: 0.45), value: reading)
    }
}

/// Hands its content the glow strength: steady when voice level is off, following loudness when on.
/// Only this small view redraws as the voice level moves.
struct GlowStrength<Content: View>: View {
    @ObservedObject var loudness: Loudness
    let followsVoice: Bool
    @ViewBuilder let content: (Double) -> Content

    var body: some View {
        let strength = followsVoice ? 0.55 + 0.45 * Double(loudness.level) : 0.9
        content(strength)
            .animation(.linear(duration: 0.12), value: loudness.level)
    }
}

/// A blurred copy of the notch shape filled with the gradient, with film grain laid over it.
/// The grain is applied after the blur and masked by the same halo, so it stays sharp and only lives in the light.
struct GrainyGlow: View {
    let gradient: LinearGradient
    let width: CGFloat
    let height: CGFloat
    let radius: CGFloat
    let shoulder: CGFloat

    private var halo: some View {
        NotchShape(bottomRadius: radius, shoulder: shoulder)
            .fill(gradient)
            .frame(width: width, height: height)
            .offset(y: 10)
            .blur(radius: 20)
    }

    var body: some View {
        ZStack(alignment: .top) {
            halo
            Image(nsImage: Grain.image)
                .resizable(resizingMode: .tile)
                .frame(width: width + 96, height: height + 72)
                .blendMode(.overlay)
                .opacity(0.55)
        }
        .frame(width: width + 96, height: height + 72, alignment: .top)
        .compositingGroup()
        .mask(alignment: .top) {
            halo.frame(width: width + 96, height: height + 72, alignment: .top)
        }
        .allowsHitTesting(false)
    }
}

/// A small tile of monochrome noise, generated once.
enum Grain {
    static let image: NSImage = {
        let n = 128
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: n * 4, bitsPerPixel: 32),
              let data = rep.bitmapData else { return NSImage() }
        var rng = SystemRandomNumberGenerator()
        for i in 0..<(n * n) {
            let v = UInt8.random(in: 70...185, using: &rng)
            data[i * 4] = v; data[i * 4 + 1] = v; data[i * 4 + 2] = v; data[i * 4 + 3] = 255
        }
        let img = NSImage(size: NSSize(width: n / 2, height: n / 2)) // @2x so each grain is one device pixel
        img.addRepresentation(rep)
        return img
    }()
}

struct CueContent: View {
    @ObservedObject var p: Prompter
    let metrics: NotchMetrics
    let size: CGSize

    var body: some View {
        VStack(spacing: 0) {
            header
                .frame(height: metrics.notchHeight)
            ZStack {
                ScriptViewport(p: p, head: p.head)
                    .opacity(p.countdown == nil ? 1 : 0.18)
                    .blur(radius: p.countdown == nil ? 0 : 3)
                if let n = p.countdown {
                    CountdownBadge(n: n, ink: p.ink, diameter: min(p.viewportHeight * 0.86, 84))
                        .transition(.materialize)
                }
            }
            .frame(width: size.width - 44, height: p.viewportHeight)
            .animation(.spring(response: 0.45, dampingFraction: 0.86), value: p.countdown == nil)
            Spacer(minLength: 0)
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            HStack(spacing: 5) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)
                Text(statusText)
            }
            Spacer(minLength: metrics.notchWidth + 16)
            Text(Prompter.clock(TimeInterval(p.remainingSeconds)))
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .foregroundStyle(Color.white.opacity(0.58))
        .padding(.horizontal, 20)
    }

    private var statusText: String {
        switch p.status {
        case .countdown: return "Starting"
        case .live: return "Live"
        case .holding: return "Holding"
        case .paused: return "Paused"
        case .finished: return "End"
        case .ready: return "Ready"
        }
    }

    private var statusColor: Color {
        switch p.status {
        case .live: return Color(red: 1, green: 0.27, blue: 0.23)
        case .holding, .paused, .countdown: return Color(red: 1, green: 0.84, blue: 0.04)
        case .finished, .ready: return Color.white.opacity(0.5)
        }
    }
}

/// Apple-timer style countdown: the digit rolls down while a thin ring drains over each second.
struct CountdownBadge: View {
    let n: Int
    let ink: Prompter.Ink
    let diameter: CGFloat
    @State private var remaining: CGFloat = 1

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.1), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: remaining)
                .stroke(AngularGradient(colors: [ink.glow[0], ink.glow[1], ink.glow[0]], center: .center),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(n)")
                .font(.system(size: diameter * 0.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(ink.color)
                .contentTransition(.numericText(countsDown: true))
                .animation(.spring(response: 0.4, dampingFraction: 0.82), value: n)
        }
        .frame(width: diameter, height: diameter)
        .onAppear(perform: drain)
        .onChange(of: n) { _, _ in drain() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Starting in \(n)")
    }

    /// Refill the ring instantly, then empty it over exactly one second.
    private func drain() {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { remaining = 1 }
        DispatchQueue.main.async {
            withAnimation(.linear(duration: 0.96)) { remaining = 0 }
        }
    }
}

/// Blur plus scale plus fade: a surface that arrives as material rather than just fading in.
struct MaterializeModifier: ViewModifier {
    let active: Bool
    let scale: CGFloat
    func body(content: Content) -> some View {
        content
            .scaleEffect(active ? scale : 1)
            .blur(radius: active ? 8 : 0)
            .opacity(active ? 0 : 1)
    }
}

extension AnyTransition {
    /// Enters from slightly large and soft; leaves lifting away and shrinking.
    static var materialize: AnyTransition {
        .asymmetric(
            insertion: .modifier(active: MaterializeModifier(active: true, scale: 1.25),
                                 identity: MaterializeModifier(active: false, scale: 1)),
            removal: .modifier(active: MaterializeModifier(active: true, scale: 0.8),
                               identity: MaterializeModifier(active: false, scale: 1))
                .combined(with: .offset(y: -10))
        )
    }
}

struct ScriptViewport: View {
    @ObservedObject var p: Prompter
    @ObservedObject var head: Playhead

    var body: some View {
        let ink = Prompter.inks[min(p.inkIndex, Prompter.inks.count - 1)].color
        Text(p.script.isEmpty ? "Add your script from the menu bar" : p.script)
            .font(.system(size: CGFloat(p.fontSize), weight: .semibold))
            .lineSpacing(p.lineSpacing)
            .multilineTextAlignment(.center)
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity)
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader { g in
                Color.clear.preference(key: TextHeightKey.self, value: g.size.height)
            })
            .offset(y: p.lineHeight * 0.2 - min(head.offset, p.maxOffset))
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
            .clipped()
            .mask(LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.12),
                .init(color: .black, location: 0.78),
                .init(color: .clear, location: 1),
            ], startPoint: .top, endPoint: .bottom))
            .onPreferenceChange(TextHeightKey.self) { h in
                if abs(p.textHeight - h) > 0.5 { p.textHeight = h }
            }
    }
}
