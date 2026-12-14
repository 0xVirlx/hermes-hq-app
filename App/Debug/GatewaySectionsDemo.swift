// [all-gateways] DEBUG: the shared gateway sections (spec 3x-all-gateways §3) on a plain list, for the
// `-HQDemoAllGateways` tour's screenshots: every Hermes gateway's header (`GatewaySectionHeaderView`) in the shared order
// with its fold, menu, D9 row and a few of its bots. Phase 2 pages (Tasks, Tiles, Sessions) build on the same parts.

#if DEBUG
import UIKit

final class GatewaySectionsDemoController: UICollectionViewController {
    private let source: GatewaySectionsSource
    private weak var model: AppModel?
    private var dataSource: UICollectionViewDiffableDataSource<String, String>!

    init(model: AppModel) {
        self.model = model
        source = GatewaySectionsSource(model: model, page: "demo-sections")
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.headerMode = .supplementary
        super.init(collectionViewLayout: UICollectionViewCompositionalLayout.list(using: config))
        title = "Gateway Sections"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.accessibilityIdentifier = "gateway-sections-demo"
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, String> { cell, _, name in
            var content = cell.defaultContentConfiguration()
            content.text = name
            cell.contentConfiguration = content
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, path, item in
            view.dequeueConfiguredReusableCell(using: cell, for: path, item: String(item.split(separator: "\u{1F}").last ?? ""))
        }
        let header = UICollectionView.SupplementaryRegistration<GatewaySectionHeaderView>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, path in
            guard let self, path.section < self.source.sections.count else { return }
            let section = self.source.sections[path.section]
            view.configure(section, count: self.rows(for: section).count, source: self.source, presenter: self)
        }
        dataSource.supplementaryViewProvider = { view, _, path in
            view.dequeueConfiguredReusableSupplementary(using: header, for: path)
        }
        source.onChange = { [weak self] in self?.apply() }
        apply()
    }

    private func rows(for section: GatewaySection) -> [String] {
        guard let model else { return [] }
        let bots = section.meta.isPrimary ? model.bots : model.gatewayPool.context(for: section.id)?.bots ?? []
        return bots.prefix(3).map(\.name)
    }

    private func apply() {
        var snapshot = NSDiffableDataSourceSnapshot<String, String>()
        for section in source.sections {
            snapshot.appendSections([section.id])
            if !section.isCollapsed {
                snapshot.appendItems(rows(for: section).map { section.id + "\u{1F}" + $0 }, toSection: section.id)
            }
        }
        snapshot.reloadSections(snapshot.sectionIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// The header menus' items, as text (the Mac's menus can't be drawn into a picture of the window).
    func menuOutline() -> String {
        source.sections.map { section -> String in
            let items = source.menu(for: section, from: self)?.children.flatMap { ($0 as? UIMenu)?.children ?? [$0] } ?? []
            let words = items.compactMap { element -> String? in
                guard let action = element as? UIAction else { return (element as? UIMenu)?.title }
                return action.attributes.contains(.disabled) ? "\(action.title) (off)" : action.title
            }
            return "\(section.meta.title) [\(section.meta.statusLabel ?? "online")]\(section.action.map { " row: \($0.title)" } ?? ""): "
                + words.joined(separator: " | ")
        }.joined(separator: "\n")
    }
}
#endif
