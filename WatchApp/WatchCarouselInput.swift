import SwiftUI

/// A discrete screen state, never a scroll offset. Settings, List and every chat transition have no input layer.
enum WatchCarouselInput {
    static func target(bots: [WatchBot], centered: String?, view: WatchBotsView,
                       entry: WatchChatEntry, pathIsEmpty: Bool, settled: Bool) -> WatchBot? {
        guard view == .carousel, entry == .list, pathIsEmpty, settled,
              let centered, centered != WatchCarousel.settingsID else { return nil }
        return bots.first { $0.id == centered }
    }

    static let writeID = "watch.carousel.write"
    static let dictateID = "watch.carousel.dictate"
}

/// The carousel owns this static row. It is absent while moving or showing a chat, not a flying overlay.
/// Equatable stops unrelated root/store updates from rebuilding a presented system TextFieldLink.
struct WatchCarouselInputView: View, Equatable {
    let bot: WatchBot
    let source: WatchDictationSource
    let presenting: () -> Void
    let submit: (WatchBot, WatchChatLaunch) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.bot == rhs.bot && lhs.source == rhs.source }

    var body: some View {
        let _ = WatchPerf.count(.carouselInputBody)
        GeometryReader { proxy in
            HStack(spacing: WatchBarMetrics.gap) {
                inputLink(keyboard: true)
                Color.clear.frame(width: WatchCornerIcon.side, height: WatchCornerIcon.side)
                    .allowsHitTesting(false).accessibilityHidden(true)
                if source == .device {
                    inputLink(keyboard: false)
                } else {
                    Button(action: startDictation) { WatchCornerIcon(symbol: "mic.fill") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Dictate to \(bot.name)")
                        .accessibilityIdentifier(WatchCarouselInput.dictateID)
                }
            }
            .frame(height: WatchCornerIcon.side)
            // Fixed screen coordinates, matching barFrame before a chat has measured its face. No scroll
            // geometry, masks, preference writes or per-frame animation are involved.
            .position(x: proxy.size.width / 2,
                      y: WatchScreen.bounds.maxY - proxy.frame(in: .global).minY
                          - WatchCornerIcon.side / 2 - WatchBarMetrics.bottomInset)
        }
        .ignoresSafeArea()
    }

    func submitText(_ text: String) { submit(bot, .send(text)) }
    func startDictation() { submit(bot, .dictate) }

    private func inputLink(keyboard: Bool) -> some View {
        TextFieldLink(prompt: Text(keyboard ? "Message" : "Dictate")) {
            WatchCornerIcon(symbol: keyboard ? "keyboard" : "mic.fill")
        } onSubmit: { text in submitText(text) }
        .buttonStyle(WatchCarouselInputLinkStyle(presenting: presenting))
        .accessibilityLabel("\(keyboard ? "Write" : "Dictate") to \(bot.name)")
        .accessibilityIdentifier(keyboard ? WatchCarouselInput.writeID : WatchCarouselInput.dictateID)
    }
}

/// Like the chat's input guard, latch the Crown handoff before the system presents (also for VoiceOver).
private struct WatchCarouselInputLinkStyle: PrimitiveButtonStyle {
    let presenting: () -> Void
    func makeBody(configuration: Configuration) -> some View {
        Button {
            presenting()
            configuration.trigger()
        } label: { configuration.label }
        .buttonStyle(.plain)
    }
}
