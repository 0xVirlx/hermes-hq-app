import SwiftUI
import WatchKit

/// The gateway's name in the clock's row (top leading). With more than one gateway on the iPhone, a small grey arrow
/// sits on the name's left and a tap on the name opens a compact list of the iPhone's gateways; with one, it is only the
/// name. Small things on a small screen: footnote text, an arrow of eight points, two-line rows at most.
private struct WatchGatewaySwitcher: ViewModifier {
    let store: WatchStore
    /// The bots list always names its gateway; a notice screen only when there is a list to open from it.
    let namesAlways: Bool
    /// False while a chat covers the list: the chat has its own bar and the name is not drawn twice.
    let shown: Bool
    /// The gateway list was closed (the bots list below takes the Digital Crown back).
    let onDismiss: () -> Void
    @State private var showing: Bool

    init(store: WatchStore, namesAlways: Bool, shown: Bool, onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
        self.store = store
        self.shown = shown
        self.namesAlways = namesAlways
        #if DEBUG
        _showing = State(initialValue: WatchDemoScreen(arguments: ProcessInfo.processInfo.arguments) == .gateways)
        #else
        _showing = State(initialValue: false)
        #endif
    }

    func body(content: Content) -> some View {
        content
            .toolbar {
                if shown && (namesAlways || store.showsGatewaySwitcher) {
                    ToolbarItem(placement: .topBarLeading) { label }
                }
            }
            .sheet(isPresented: $showing, onDismiss: onDismiss) {
                WatchGatewayList(store: store) { showing = false }
            }
    }

    @ViewBuilder private var label: some View {
        if store.showsGatewaySwitcher {
            Button { showing = true } label: { name(arrow: true) }
                .buttonStyle(.plain)
                .accessibilityLabel("\(store.environmentName), choose gateway")
                .accessibilityIdentifier("watch.environment")
        } else {
            name(arrow: false).accessibilityIdentifier("watch.environment")
        }
    }

    /// 40 pt on the 40 mm (162 pt wide), in proportion on the larger screens (about 51 pt on the 49 mm).
    private static var itemWidth: CGFloat { (WKInterfaceDevice.current().screenBounds.width * 0.25).rounded(.down) }

    private func name(arrow: Bool) -> some View {
        // The clock sits between this and the gear; the system drops the time when this item is wider than it leaves
        // (measured on the 40 mm: 42 pt shows it, 44 pt hides it, whatever the text), so the whole item, arrow
        // included, stops at a quarter of the screen's width and the name is cut with an ellipsis.
        HStack(spacing: 2) {
            if arrow {
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 7, weight: .semibold))
                    .foregroundStyle(.gray).accessibilityHidden(true)
                    .accessibilityIdentifier("watch.gateway.arrow")
            }
            Text(store.environmentName).font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.6))
                .lineLimit(1).truncationMode(.tail)
        }
        .frame(maxWidth: Self.itemWidth, alignment: .leading)
        .offset(y: -10)
    }
}

extension View {
    /// The gateway's name beside the clock, and the list of gateways behind it when there is more than one.
    func watchGatewaySwitcher(_ store: WatchStore, namesAlways: Bool = true, shown: Bool = true, onDismiss: @escaping () -> Void = {}) -> some View {
        modifier(WatchGatewaySwitcher(store: store, namesAlways: namesAlways, shown: shown, onDismiss: onDismiss))
    }
}

/// The iPhone's gateways: the one in use ticked, one the watch can't use (SSH on the iPhone) grey, a tailnet address
/// with a small "iPhone nearby" (only a hint: nothing is checked).
private struct WatchGatewayList: View {
    let store: WatchStore
    let close: () -> Void

    var body: some View {
        NavigationStack {
            List(store.gatewayRows) { row in
                Button {
                    store.pickGatewayRow(row.id)
                    close()
                } label: {
                    HStack(spacing: 4) {
                        if row.id == WatchAllGateways.rowID {
                            Image(systemName: "square.stack.3d.up").font(.system(size: 11)).foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.name).font(.footnote).lineLimit(1)
                            if let note = row.note {
                                Text(note).font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                        if row.selected {
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tint)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .disabled(!row.enabled)
                .accessibilityAddTraits(row.selected ? .isSelected : [])
                .accessibilityIdentifier("watch.gateway.\(row.id)")
            }
            .environment(\.defaultMinListRowHeight, 30)
            .navigationTitle("Gateways")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
