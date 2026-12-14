import SwiftUI
import WatchKit

/// One row of the bots carousel: the portrait (with the unread badge) and, under it, the name of the bot at rest.
/// While the list moves the portraits are small and the neighbours show; at rest the centred portrait grows to
/// `settledDiameter` (no other bot is left on screen) and sits at `settledOffset` from the row's middle.
struct WatchCarouselRow: View {
    let bot: WatchBot
    let size: CGFloat
    let pitch: CGFloat
    /// Where the viewport's middle is, in the carousel's coordinate space.
    let viewportMid: CGFloat
    let resting: Bool
    let isCentered: Bool
    let reduceMotion: Bool
    /// The resting portrait's diameter, how far it sits from the row's middle, and the room for the name under it.
    let settledDiameter: CGFloat
    let settledOffset: CGFloat
    let nameHeight: CGFloat
    /// The portrait is flying (or has flown) into the chat: this one stays invisible so it is not drawn twice.
    let portraitHidden: Bool
    let onMidY: (CGFloat) -> Void
    let onPortraitFrame: (CGRect) -> Void

    private var big: Bool { resting && isCentered }
    private var diameter: CGFloat { big ? settledDiameter : size }

    var body: some View {
        // The row itself keeps its pitch and its place (what the scroll view and the centre detection look at); the
        // portrait and the name move inside it.
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: pitch)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("carousel")).midY } action: { onMidY($0) }
            .overlay { portrait.offset(y: big ? settledOffset : -(4 + nameHeight) / 2) }
            // Farther from the middle: smaller and dimmer. While the list moves every portrait is a little smaller;
            // at rest the neighbours are gone and the middle one is big. Reduce Motion keeps the sizes and fades.
            .visualEffect { content, proxy in
                let distance = proxy.frame(in: .named("carousel")).midY - viewportMid
                let away = WatchCarousel.falloff(distance: distance, pitch: pitch)
                let scale = reduceMotion ? 1 : (1 - 0.5 * away) * (resting ? 1 : 0.86)
                let opacity = resting && !isCentered ? 0 : 1 - 0.55 * away
                return content.scaleEffect(scale).opacity(opacity)
            }
            // The grown portrait is taller than the row: its whole area opens the chat; invisible neighbours do not.
            .contentShape(Rectangle().inset(by: -max(0, (settledDiameter + nameHeight - pitch) / 2)))
            .allowsHitTesting(!(resting && !isCentered))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(bot.spokenLabel)
            .accessibilityAddTraits(.isButton)
    }

    private var portrait: some View {
        ZStack {
            Group {
                if bot.id == WatchCarousel.settingsID {
                    WatchSettingsIcon(size: diameter)
                } else {
                    WatchAvatarView(bot: bot, name: bot.name, size: diameter)
                }
            }
                .opacity(portraitHidden ? 0 : 1)
                // Gone at once: the flying copy takes over from the first frame, a fading original would show twice.
                .transaction(value: portraitHidden) { $0.animation = nil }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onPortraitFrame($0) }
                .overlay {
                    // On the rim at the lower right (the gear and the gateway sit at the top right).
                    if bot.unread > 0 {
                        Text("\(bot.unread)").font(.caption2.bold())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .glassEffect(.regular.tint(.blue), in: .capsule)
                            .offset(x: diameter * 0.354, y: diameter * 0.354)
                            .accessibilityLabel("\(bot.unread) unread")
                    }
                }
            VStack(spacing: 0) {
                HStack(spacing: 3) {
                    Text(bot.name).font(.footnote.weight(.semibold)).lineLimit(1)
                    if bot.showsPin { WatchPinMark() }
                }
                // All Gateways Together: where the bot lives, small under its name.
                if let gateway = bot.gatewayName {
                    Text(gateway).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                        .accessibilityIdentifier("watch.bot.gateway")
                }
            }
            .frame(height: nameHeight, alignment: .top)
            .offset(y: diameter / 2 + 4 + nameHeight / 2)
            .accessibilityHidden(true)
        }
    }
}

/// Where each carousel row is: changes every frame while scrolling, so not observed.
/// `.viewAligned` that also tells the carousel which row it snaps to, as soon as the finger lifts, so the portrait can
/// grow together with the arrival instead of after the deceleration has ended. After the system's own alignment the
/// target rect starts at `row * pitch` (the content margins lie outside it).
struct WatchCarouselSnap: ScrollTargetBehavior {
    let pitch: CGFloat
    let rows: Int
    let known: @MainActor (Int) -> Void

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        ViewAlignedScrollTargetBehavior().updateTarget(&target, context: context)
        // The system also probes rows at rest (velocity 0) while it lays out; only a real lift counts.
        guard pitch > 0, rows > 0, context.velocity.dy != 0 else { return }
        let row = min(max(0, Int((target.rect.origin.y / pitch).rounded())), rows - 1)
        let known = known
        DispatchQueue.main.async { MainActor.assumeIsolated { known(row) } }
    }
}

final class CarouselTracker {
    var midYs: [String: CGFloat] = [:]
    var frames: [String: CGRect] = [:]
    var order: [String] = []
    var viewportMid: CGFloat = 0

    func centeredID() -> String? {
        WatchCarousel.centeredID(order.compactMap { id in midYs[id].map { (id: id, midY: Double($0)) } }, viewportMid: Double(viewportMid))
    }
}
