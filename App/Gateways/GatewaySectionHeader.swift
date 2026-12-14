// [all-gateways] The gateway section's header every page shares (spec 3x-all-gateways §3): the gateway's name, its
// status dot (green / orange / grey, as the Bots list's and the Mac sidebar's), the status word or the count, a fold,
// the header menu (`AppModel.gatewayHeaderMenu`: Sign In / Wake / Reconnect, Focus Only, Move Up / Down), Move Up /
// Move Down for VoiceOver, and on the Mac a drag onto another header's place. A gateway with nothing to list (D9) keeps
// its header and gets one row with what to do. UIKit (`GatewaySectionHeaderView`) and SwiftUI (`GatewaySectionHeader`).

import SwiftUI
import UIKit
import UniformTypeIdentifiers

nonisolated enum GatewaySectionLook {
    /// The status dot's colour, as `MacSidebarHeading.setGatewayIndicator` draws it.
    @MainActor static func dot(_ tone: GatewayConnectionTone) -> UIColor {
        switch tone {
        case .online: .systemGreen
        case .pending: .systemOrange
        case .offline: .systemGray2
        }
    }

    /// The trailing word: the status when not online, else the count (none when zero).
    static func trailing(_ section: GatewaySection, count: Int?) -> String? {
        if let status = section.meta.statusLabel, !status.isEmpty { return status }
        let shown = count ?? section.meta.itemCount
        return shown > 0 ? "\(shown)" : nil
    }

    /// The drag's local type (a header dropped on another's place, the Mac).
    static let dragType = "com.hermes.hq.gateway-section"
}

/// The UIKit header (a list's section header, a page's heading).
final class GatewaySectionHeaderView: UICollectionReusableView {
    static let reuseIdentifier = "gateway-section-header"

    private let chevron = UIImageView()
    private let dot = UIView()
    private let title = UILabel()
    private let trailing = UILabel()
    private let menuButton = UIButton(type: .system)
    #if DEBUG
    /// The `-HQDemoAllGateways` tour opens this header's menu for its screenshot.
    var debugMenuButton: UIButton { menuButton }
    #endif
    private let actionButton = UIButton(type: .system)
    private let lineStack = UIStackView()
    private let stack = UIStackView()
    private var section: GatewaySection?
    private weak var source: GatewaySectionsSource?
    private weak var presenter: UIViewController?

    override init(frame: CGRect) {
        super.init(frame: frame)
        chevron.contentMode = .center
        chevron.tintColor = HQPalette.label2
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        dot.layer.cornerRadius = 4
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([dot.widthAnchor.constraint(equalToConstant: 8), dot.heightAnchor.constraint(equalToConstant: 8)])
        title.font = Self.semibold(HQFont.preferred(.subheadline))
        title.textColor = HQPalette.label
        title.adjustsFontForContentSizeCategory = true
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        trailing.font = HQFont.preferred(.footnote)
        trailing.textColor = HQPalette.label2
        trailing.adjustsFontForContentSizeCategory = true
        trailing.setContentHuggingPriority(.required, for: .horizontal)
        menuButton.setImage(UIImage(systemName: "ellipsis.circle"), for: .normal)
        menuButton.tintColor = HQPalette.label2
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.accessibilityIdentifier = "gateway-section-menu"
        menuButton.setContentHuggingPriority(.required, for: .horizontal)
        actionButton.contentHorizontalAlignment = .leading
        actionButton.titleLabel?.font = HQFont.preferred(.subheadline)
        actionButton.titleLabel?.adjustsFontForContentSizeCategory = true
        actionButton.accessibilityIdentifier = "gateway-section-action"
        actionButton.addAction(UIAction { [weak self] _ in self?.performAction() }, for: .primaryActionTriggered)
        lineStack.axis = .horizontal
        lineStack.alignment = .center
        lineStack.spacing = 8
        for view in [chevron, dot, title, UIView(), trailing, menuButton] { lineStack.addArrangedSubview(view) }
        stack.axis = .vertical
        stack.spacing = 4
        stack.addArrangedSubview(lineStack)
        stack.addArrangedSubview(actionButton)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            lineStack.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
        ])
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(toggle)))
        // The header is one element: its name, status, count and fold; its buttons are its actions.
        isAccessibilityElement = true
        accessibilityTraits = [.header, .button]
        #if targetEnvironment(macCatalyst)
        addInteraction(UIDragInteraction(delegate: self))
        addInteraction(UIDropInteraction(delegate: self))
        #endif
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private static func semibold(_ font: UIFont) -> UIFont {
        if let made = HQFont.portalWeighted(font, .semibold) { return made }   // [portal] Mona Sans, by its axis
        let descriptor = font.fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.semibold]])
        return UIFont(descriptor: descriptor, size: font.pointSize)
    }

    /// Shows `section`; `count` is what the page lists under it (the gateway's own count otherwise).
    func configure(_ section: GatewaySection, count: Int? = nil, source: GatewaySectionsSource, presenter: UIViewController?) {
        self.section = section
        self.source = source
        self.presenter = presenter
        accessibilityIdentifier = "gateway-section-\(section.meta.title)"
        title.text = section.meta.title
        dot.backgroundColor = GatewaySectionLook.dot(section.meta.tone)
        let word = GatewaySectionLook.trailing(section, count: count)
        trailing.text = word
        trailing.isHidden = word == nil
        trailing.textColor = section.meta.tone == .pending ? HQPalette.orange : HQPalette.label2
        chevron.image = UIImage(systemName: section.isCollapsed ? "chevron.right" : "chevron.down",
                                withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1, scale: .small))
        menuButton.menu = source.menu(for: section, from: presenter)
        menuButton.accessibilityLabel = "\(section.meta.title) options"
        if let action = section.action {
            var config = UIButton.Configuration.plain()
            config.title = action.title
            config.image = UIImage(systemName: action.symbol)
            config.imagePadding = 6
            config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)
            actionButton.configuration = config
            actionButton.isEnabled = action.isActionable
            actionButton.isHidden = section.isCollapsed
        } else {
            actionButton.isHidden = true
        }
        accessibilityLabel = section.spokenLabel(count: count)
        accessibilityHint = section.isCollapsed ? "Shows this gateway." : "Hides this gateway."
        accessibilityCustomActions = source.accessibilityActions(for: section, from: presenter)
    }

    @objc private func toggle() {
        guard let section else { return }
        source?.toggle(section.id)
    }

    override func accessibilityActivate() -> Bool { toggle(); return true }

    private func performAction() {
        guard let section, let action = section.action else { return }
        source?.perform(action, for: section.id, from: presenter)
    }
}

#if targetEnvironment(macCatalyst)
extension GatewaySectionHeaderView: UIDragInteractionDelegate, UIDropInteractionDelegate {
    func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: any UIDragSession) -> [UIDragItem] {
        guard let section, section.canMoveUp || section.canMoveDown else { return [] }
        let provider = NSItemProvider()
        let item = UIDragItem(itemProvider: provider)
        item.localObject = section.id
        return [item]
    }

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
        session.localDragSession?.items.first?.localObject is String
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: any UIDropSession) -> UIDropProposal {
        guard let moving = session.localDragSession?.items.first?.localObject as? String, moving != section?.id else {
            return UIDropProposal(operation: .forbidden)
        }
        return UIDropProposal(operation: .move)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: any UIDropSession) {
        guard let moving = session.localDragSession?.items.first?.localObject as? String, let target = section?.id else { return }
        source?.move(moving, to: target)
    }
}
#endif

/// The SwiftUI header (a SwiftUI page's section): the same facts and actions as `GatewaySectionHeaderView`.
struct GatewaySectionHeader: View {
    let section: GatewaySection
    var count: Int?
    let source: GatewaySectionsSource
    var presenter: UIViewController?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button { source.toggle(section.id) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: section.isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Circle()
                            .fill(Color(uiColor: GatewaySectionLook.dot(section.meta.tone)))
                            .frame(width: 8, height: 8)
                        Text(section.meta.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let word = GatewaySectionLook.trailing(section, count: count) {
                            Text(word)
                                .font(.footnote)
                                .foregroundStyle(section.meta.tone == .pending ? Color.orange : .secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(section.spokenLabel(count: count))
                .accessibilityAddTraits([.isHeader, .isButton])
                .accessibilityAction(named: "Move Up") { if section.canMoveUp { source.move(section.id, by: -1) } }
                .accessibilityAction(named: "Move Down") { if section.canMoveDown { source.move(section.id, by: 1) } }
                Menu {
                    if section.canMoveUp {
                        Button("Move Up", systemImage: "arrow.up") { source.move(section.id, by: -1) }
                    }
                    if section.canMoveDown {
                        Button("Move Down", systemImage: "arrow.down") { source.move(section.id, by: 1) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
                }
                .accessibilityLabel("\(section.meta.title) options")
                .accessibilityIdentifier("gateway-section-menu")
            }
            if let action = section.action, !section.isCollapsed {
                Button { source.perform(action, for: section.id, from: presenter) } label: {
                    Label(action.title, systemImage: action.symbol).font(.subheadline)
                }
                .disabled(!action.isActionable)
                .accessibilityIdentifier("gateway-section-action")
            }
        }
        .padding(.vertical, 6)
        .accessibilityIdentifier("gateway-section-\(section.meta.title)")
    }
}
