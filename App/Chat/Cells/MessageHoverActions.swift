import UIKit

/// The Mac's hover quick actions (#774): the small row of buttons beside a message while the pointer is over it.
/// This file holds the parts that need no pointer: which buttons a message offers, where the row sits, and the row
/// itself. The cell wires the hover (ChatCells.swift) and asks its delegate for what each button does, so every
/// button is the same path as the message's own menu and Swipe to Reply.
enum MessageHoverAction: Int, CaseIterable {
    case react, reply, more

    var title: String {
        switch self {
        case .react: "React"
        case .reply: "Reply"
        case .more: "More"
        }
    }

    var symbol: String {
        switch self {
        case .react: "face.smiling"
        case .reply: "arrowshape.turn.up.left"
        case .more: "ellipsis"
        }
    }

    var identifier: String {
        switch self {
        case .react: "message.hover.react"
        case .reply: "message.hover.reply"
        case .more: "message.hover.more"
        }
    }
}

enum MessageHoverActions {
    /// The buttons a message offers, in the order they stand. Each is there only when its action is: React when the
    /// chat can take a Tapback on this message (the switch is on, it is stored), Reply when the message can be
    /// quoted (the same test as Swipe to Reply), ⋯ when the message has a menu. The same for your messages and the
    /// bot's; nothing when none applies, so the row doesn't appear at all.
    static func available(canReact: Bool, canReply: Bool, hasMenu: Bool) -> [MessageHoverAction] {
        var out: [MessageHoverAction] = []
        if canReact { out.append(.react) }
        if canReply { out.append(.reply) }
        if hasMenu { out.append(.more) }
        return out
    }

    /// Where the row stands in the message's row (the content view's space): level with the bubble's top, in the
    /// gap on the side facing the empty part of the line (left of your bubble, right of the bot's). Where that side
    /// has no room (a wide reply), it overlaps the bubble's top edge on the same side, kept inside the row. It
    /// never moves the bubble or the row's height: the row is a subview that takes no part in layout.
    static func frame(bubble: CGRect, bar: CGSize, mine: Bool, bounds: CGRect,
                      gap: CGFloat = 6, inset: CGFloat = 4) -> CGRect {
        let beside = mine ? bubble.minX - gap - bar.width : bubble.maxX + gap
        let fits = beside >= bounds.minX + inset && beside + bar.width <= bounds.maxX - inset
        var x: CGFloat
        var y = bubble.minY
        if fits {
            x = beside
        } else {
            x = mine ? bubble.minX + inset : bubble.maxX - bar.width - inset
            y = bubble.minY - bar.height / 2
        }
        x = min(max(x, bounds.minX + inset), max(bounds.minX + inset, bounds.maxX - bar.width - inset))
        y = min(max(y, bounds.minY), max(bounds.minY, bounds.maxY - bar.height))
        return CGRect(x: x, y: y, width: bar.width, height: bar.height)
    }
}

/// The row of round buttons: a glass capsule (flat Fill 3 in the Desktop Look, as Swipe to Reply's arrow), the
/// buttons in it. React and ⋯ open menus (the existing Tapback list and message menu, built when they open); Reply
/// calls back. Hidden (so out of VoiceOver's reach) until the pointer is over the message.
final class MessageHoverBar: UIView {
    static let buttonSide: CGFloat = MacIdiom.pt(30)
    private static let pad: CGFloat = MacIdiom.pt(3)

    private let glass = UIVisualEffectView()
    private var buttons: [MessageHoverAction: UIButton] = [:]
    private(set) var actions: [MessageHoverAction] = []
    private var onReply: () -> Void = {}

    init() {
        super.init(frame: .zero)
        isHidden = true
        alpha = 0
        DesktopLayout.keepOwnLook(glass)
        glass.cornerConfiguration = .capsule()
        glass.isUserInteractionEnabled = false
        addSubview(glass)
        accessibilityIdentifier = "message.hover"
        applyLook()
        registerForTraitChanges([ThemeGenerationTrait.self]) { (view: MessageHoverBar, _) in view.applyLook() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var size: CGSize {
        CGSize(width: CGFloat(actions.count) * Self.buttonSide + 2 * Self.pad, height: Self.buttonSide + 2 * Self.pad)
    }

    var visibleButtons: [UIButton] { actions.compactMap { buttons[$0] } }
    func button(_ action: MessageHoverAction) -> UIButton? { buttons[action] }

    /// Sets the buttons: `menus` gives React's and ⋯'s items when they open (nil: the menu isn't there any more),
    /// `reply` is Reply's tap.
    func set(_ actions: [MessageHoverAction], menus: @escaping (MessageHoverAction) -> UIMenu?, reply: @escaping () -> Void) {
        self.actions = actions
        for (action, button) in buttons where !actions.contains(action) { button.removeFromSuperview(); buttons[action] = nil }
        for action in actions {
            let button = buttons[action] ?? makeButton(action)
            switch action {
            case .reply:
                button.menu = nil
                button.showsMenuAsPrimaryAction = false
                onReply = reply
            case .react, .more:
                let deferred = UIDeferredMenuElement.uncached { completion in
                    completion(menus(action)?.children ?? [])
                }
                button.menu = UIMenu(children: [deferred])
                button.showsMenuAsPrimaryAction = true
            }
        }
        setNeedsLayout()
    }

    private func makeButton(_ action: MessageHoverAction) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: action.symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .subheadline, scale: .medium))
        config.image = config.image?.withRenderingMode(.alwaysTemplate)
        config.baseForegroundColor = ChatPalette.label2
        config.contentInsets = .zero
        config.indicator = .none       // a menu button has no pull-down chevron: three plain round buttons
        let button = UIButton(configuration: config)
        button.tintColor = ChatPalette.label2
        button.accessibilityLabel = action.title
        button.accessibilityIdentifier = action.identifier
        button.toolTip = action.title
        if action == .reply { button.addAction(UIAction { [weak self] _ in self?.onReply() }, for: .primaryActionTriggered) }
        button.layer.cornerRadius = Self.buttonSide / 2
        PointerEffects.surface(button, capsule: true)
        addSubview(button)
        buttons[action] = button
        return button
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        var x = Self.pad
        for button in visibleButtons {
            button.frame = CGRect(x: x, y: Self.pad, width: Self.buttonSide, height: Self.buttonSide)
            x += Self.buttonSide
        }
    }

    private func applyLook() {
        layer.cornerRadius = Self.buttonSide / 2 + Self.pad
        if Theme.isDesktop {
            if glass.effect != nil { glass.effect = nil }
            glass.isHidden = true
            backgroundColor = ChatPalette.fill3
        } else {
            glass.isHidden = false
            glass.effect = UIGlassEffect(style: .regular)
            backgroundColor = nil
        }
    }

    /// Shown and placed (the cell calls this as the pointer comes onto the message and while it moves on it).
    func show(at frame: CGRect, animated: Bool) {
        guard !actions.isEmpty else { return hide(animated: animated) }
        self.frame = frame
        setNeedsLayout()
        guard isHidden || alpha < 1 else { return }
        isHidden = false
        if animated && !HQMotion.reduced {
            UIView.animate(withDuration: HQMotion.quick, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.alpha = 1 }
        } else {
            alpha = 1
        }
    }

    func hide(animated: Bool) {
        guard !isHidden else { return }
        let finish = { self.isHidden = true }
        if animated && !HQMotion.reduced {
            UIView.animate(withDuration: HQMotion.quick, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: { self.alpha = 0 }) { done in if done, self.alpha == 0 { finish() } }
        } else {
            alpha = 0
            finish()
        }
    }
}
