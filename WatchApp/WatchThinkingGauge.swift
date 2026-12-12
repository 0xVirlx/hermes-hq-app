import SwiftUI
import WatchKit

// [watch] The thinking gauge (#1149): the bot menu's Thinking row opens it in place of the menu. The model's levels
// sit as small square controls on a 270° arc open at the bottom (Off, when the model has it, at the lower left; the
// highest at the lower right); the path between the lit controls glows, and a slow light runs along it. A finger on
// the arc or the Digital Crown picks a level; the check in the centre keeps it. The owner's sketch:
// a ring of eight squares, a check in the middle, the level's name under the ring.

/// The gauge's colours: the app's blues (`WatchPalette.strong`, the app tint), brightening to near white at the top.
enum WatchGaugeColors {
    static let deep = Color(red: 0.10, green: 0.42, blue: 0.92)
    static let accent = Color(red: 107 / 255, green: 176 / 255, blue: 1)
    static let hot = Color(red: 0.80, green: 0.94, blue: 1)
    static let accept = Color(red: 0.20, green: 0.78, blue: 0.42)

    /// The colour at `fraction` of the arc.
    static func at(_ fraction: Double) -> Color {
        let f = min(1, max(0, fraction))
        return f < 0.5 ? deep.mix(with: accent, by: f * 2) : accent.mix(with: hot, by: (f - 0.5) * 2)
    }

    /// Around the arc, clockwise from its start (a conic gradient that begins at the lower left).
    static let gradient = Gradient(stops: [
        .init(color: deep, location: 0), .init(color: accent, location: 0.375), .init(color: hot, location: 0.75),
        .init(color: hot, location: 1)
    ])
}

/// Sizes shared by the drawing and the finger: the arc's radius and its controls, for a gauge `side` points wide.
enum WatchGaugeGeometry {
    static func control(_ side: CGFloat, detailed: Bool) -> CGFloat { detailed ? max(5, side * 0.085) : max(2.4, side * 0.13) }
    static func radius(_ side: CGFloat, detailed: Bool) -> CGFloat {
        side / 2 - control(side, detailed: detailed) * 0.75 - (detailed ? side * 0.025 : 0)
    }
}

/// Plays the gauge's haptics on the wrist: at most one each 60 ms (a fast swipe crosses several levels; the strongest
/// of the last step plays). `.click` for each level passed, `.directionUp` from High upwards, `.retry` (three quick
/// taps) at the model's top level, `.directionDown` into Off, `.success` when a new level is kept.
@MainActor final class WatchGaugeHaptics {
    private var last = Date.distantPast

    func play(_ haptic: WatchGaugeHaptic) {
        let now = Date()
        guard haptic == .accept || now.timeIntervalSince(last) > 0.06 else { return }
        last = now
        WKInterfaceDevice.current().play(haptic.type)
    }
}

extension WatchGaugeHaptic {
    var type: WKHapticType {
        switch self {
        case .click: .click
        case .rise: .directionUp
        case .peak: .retry
        case .off: .directionDown
        case .accept: .success
        }
    }
}

/// The arc, its lit path and its controls for `progress` (0…1 along the arc; animated, so the light runs from control
/// to control and each one lights as it arrives). `detailed`: the full gauge (glow, sizes); else the small glyph in
/// the menu's Thinking row. `time` drives the slow light along the lit path and the glow's breathing; nil keeps both still.
struct WatchGaugeArcView: View, Animatable {
    var count: Int
    var progress: Double
    var detailed: Bool
    var time: Double?

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in draw(&context, size: size) }
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize) {
        let side = min(size.width, size.height)
        guard side > 4 else { return }
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let r = WatchGaugeGeometry.radius(side, detailed: detailed)
        let control = WatchGaugeGeometry.control(side, detailed: detailed)
        let geo = WatchGaugeArc(count: max(count, 1))
        func arc(_ from: Double, _ to: Double) -> Path {
            Path { p in
                p.addArc(center: c, radius: r, startAngle: .degrees(135 + 270 * from), endAngle: .degrees(135 + 270 * to),
                         clockwise: false)
            }
        }
        let breath = time.map { 0.78 + 0.22 * sin($0 * 2 * .pi / 1.8) } ?? 0.9
        ctx.stroke(arc(0, 1), with: .color(.white.opacity(count == 0 ? 0.25 : 0.13)),
                   style: StrokeStyle(lineWidth: max(1.2, side * 0.016), lineCap: .round))
        guard count > 0 else { return }

        let start = geo.fraction(0)
        let head = min(1, max(start, progress))
        let shading = GraphicsContext.Shading.conicGradient(WatchGaugeColors.gradient, center: c, angle: .degrees(135))
        if head - start > 0.002 {
            let lit = arc(start, head)
            if detailed {
                ctx.drawLayer { glow in
                    glow.addFilter(.blur(radius: side * 0.03))
                    glow.opacity = breath
                    glow.stroke(lit, with: shading, style: StrokeStyle(lineWidth: side * 0.05, lineCap: .round))
                }
            }
            ctx.stroke(lit, with: shading, style: StrokeStyle(lineWidth: max(1.6, side * 0.022), lineCap: .round))
            // A slow light running from Off towards the chosen level.
            if detailed, let time, head - start > 0.05 {
                let length = head - start
                let cycle = 1.2 + length * 1.4
                let t = time.truncatingRemainder(dividingBy: cycle) / cycle
                let front = start + length * t
                ctx.drawLayer { spark in
                    spark.addFilter(.blur(radius: side * 0.012))
                    spark.opacity = sin(.pi * t)
                    spark.stroke(arc(max(start, front - 0.08), front), with: .color(.white.opacity(0.8)),
                                 style: StrokeStyle(lineWidth: side * 0.022, lineCap: .round))
                }
            }
        }

        for i in 0..<count {
            let f = geo.fraction(i)
            let p = geo.point(i, center: c, radius: r)
            let on = min(1, max(0, (head - f) / 0.03 + 1))
            let near = count > 1 ? max(0, 1 - abs(head - f) * Double(count - 1)) : 1
            let s = control * (detailed ? 1 + 0.3 * near : 1)
            let rect = CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s)
            let shape = Path(roundedRect: rect, cornerRadius: s * 0.3)
            let color = WatchGaugeColors.at(f)
            if detailed && on > 0 {
                ctx.drawLayer { glow in
                    glow.addFilter(.blur(radius: s * 0.45))
                    glow.opacity = on * breath
                    glow.fill(shape, with: .color(color))
                }
            }
            ctx.fill(shape, with: .color(.black))
            ctx.fill(shape, with: .color(color.opacity(0.16 + 0.84 * on)))
            ctx.stroke(shape, with: .color(color.opacity(0.45 + 0.55 * on)), lineWidth: max(0.7, s * 0.09))
            if detailed && on > 0.5 {
                let core = rect.insetBy(dx: s * 0.3, dy: s * 0.3)
                ctx.fill(Path(roundedRect: core, cornerRadius: core.width * 0.3), with: .color(.white.opacity(0.55 * on)))
            }
        }
    }
}

/// Where a finger counts: the ring of the arc, not the accept button in its centre.
nonisolated struct WatchGaugeRing: Shape {
    var inner: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(ellipseIn: rect)
        let inset = max(0, rect.width / 2 - inner)
        path.addEllipse(in: rect.insetBy(dx: inset, dy: inset))
        return path
    }
}

/// The whole-screen gauge. `index` is the chosen control (bound to the menu's draft); `accept` keeps it.
struct WatchThinkingGauge: View {
    let levels: [String]
    @Binding var index: Int
    let namespace: Namespace.ID
    let accept: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    @State private var crown = 0.0
    @State private var haptics = WatchGaugeHaptics()
    @State private var down = false
    @State private var dragging = false
    @FocusState private var focused: Bool

    private var arc: WatchGaugeArc { WatchGaugeArc(count: levels.count) }
    private var level: String { levels.indices.contains(index) ? levels[index] : (levels.first ?? "none") }
    private var flowing: Bool { !reduceMotion && !dimmed }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            // The whole screen: the ring starts just under the clock's row (its top sits between Back and the time) and
            // is as large as the screen allows with the level's name under the ring's open bottom.
            let label: CGFloat = size.height < 220 ? 28 : 34
            let top = (size.height * 0.1).rounded()
            let side = max(40, min(size.width - 2, (size.height - top - label - 6) / 0.833))
            let r = WatchGaugeGeometry.radius(side, detailed: true)
            let button = max(44, r * 0.56)
            VStack(spacing: 0) {
                ZStack {
                    arcLayer(side: side, radius: r)
                    Button(action: accept) {
                        Image(systemName: "checkmark")
                            .font(.system(size: button * 0.4, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: button, height: button)
                            .glassEffect(.regular.tint(WatchGaugeColors.accept.opacity(0.75)).interactive(), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Keep \(WatchThinking.label(level))")
                    .accessibilityIdentifier("watch.gauge.accept")
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
                .frame(width: side, height: side)
                .overlay(alignment: .top) {
                    levelLabel(width: side * 0.86, compact: size.height < 220)
                        .offset(y: side / 2 + r * 0.707 + WatchGaugeGeometry.control(side, detailed: true) * 0.65 + 1)
                        .transition(.opacity)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, top)
            .frame(maxWidth: .infinity)
        }
        .ignoresSafeArea()
        .focusable(true)
        .focused($focused)
        .digitalCrownRotation($crown, from: 0, through: Double(max(levels.count - 1, 0)), by: 1, sensitivity: .low,
                              isContinuous: false, isHapticFeedbackEnabled: false)
        .onChange(of: crown) { _, value in select(arc.index(crown: value)) }
        .onAppear {
            crown = Double(index)
            focused = true
        }
        .accessibilityElement(children: .contain)
        #if DEBUG
        .task { await demoCrown() }
        #endif
    }

    #if DEBUG
    /// DEBUG `-WatchGaugeDemo`: the simulator can't turn the Digital Crown, so this walks the gauge through `select(_:)`
    /// (the very call the Crown makes) from Off to the top and back down, then keeps the level: for the recordings.
    private func demoCrown() async {
        guard ProcessInfo.processInfo.arguments.contains("-WatchGaugeDemo"), levels.count > 1 else { return }
        let top = levels.count - 1
        let walk = Array(0...top) + Array((0..<top).reversed()) + Array(0...(top / 2))
        try? await Task.sleep(for: .seconds(2))
        for next in walk {
            select(next)
            try? await Task.sleep(for: .seconds(0.8))
        }
        try? await Task.sleep(for: .seconds(0.8))
        accept()
    }
    #endif

    private func arcLayer(side: CGFloat, radius: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !flowing)) { timeline in
            WatchGaugeArcView(count: levels.count, progress: arc.fraction(index), detailed: true,
                              time: flowing ? timeline.date.timeIntervalSinceReferenceDate : nil)
        }
        .frame(width: side, height: side)
        .matchedGeometryEffect(id: "thinking.arc", in: namespace)
        .contentShape(WatchGaugeRing(inner: radius * WatchGaugeArc.inner), eoFill: true)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    dragging = true
                    let c = CGPoint(x: side / 2, y: side / 2)
                    if let i = arc.index(at: drag.location, center: c, radius: Double(radius)) { select(i) }
                }
                .onEnded { _ in dragging = false }
        )
        .accessibilityElement()
        .accessibilityLabel("Thinking")
        .accessibilityValue(WatchThinking.label(level))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: select(min(levels.count - 1, index + 1))
            case .decrement: select(max(0, index - 1))
            @unknown default: break
            }
        }
        .accessibilityIdentifier("watch.gauge")
    }

    private func levelLabel(width: CGFloat, compact: Bool) -> some View {
        VStack(spacing: 0) {
            Text(WatchThinking.label(level).uppercased())
                .font(.system(size: compact ? 15 : 18, weight: .bold, design: .rounded))
                .tracking(0.6)
                .foregroundStyle(WatchGaugeColors.at(arc.fraction(index)))
                .contentTransition(reduceMotion ? .opacity : .numericText(countsDown: down))
                .accessibilityIdentifier("watch.gauge.level")
            Text(WatchThinking.line(level))
                .font(.system(size: compact ? 10 : 11))
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(width: width)
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .snappy(duration: 0.25), value: index)
        .accessibilityHidden(true)
    }

    /// A control picked by finger, Crown or VoiceOver: the light runs there, the wrist feels each level passed.
    private func select(_ next: Int) {
        guard levels.indices.contains(next), next != index else { return }
        if let haptic = WatchGaugeHaptic.step(from: index, to: next, levels: levels) { haptics.play(haptic) }
        down = next < index
        let motion: Animation = reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.36, dampingFraction: 0.74)
        withAnimation(motion) { index = next }
        if Int(crown.rounded()) != next { crown = Double(next) }
    }
}
