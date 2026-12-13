import Testing
import SwiftUI
import UIKit
@testable import HermesHQNative

@Suite(.serialized) @MainActor
struct SessionsNewChipTests {
    @Test(arguments: [0, 1, 2, 99, 100, 128])
    func visibleCaption(count: Int) {
        let expected: String? = switch count {
        case 0: nil
        case 100, 128: "99+ New"
        default: "\(count) New"
        }
        #expect(SessionsNewChip.caption(count) == expected)
        let model = SessionsHeaderModel()
        model.statusChips = [.new: count]
        #expect(model.showsInlineNew == (count > 0))
    }

    @Test func hidesEmptySelectionAndArchivedSide() {
        let model = SessionsHeaderModel()
        model.status = .new
        #expect(!model.showsInlineNew)
        model.statusChips = [.new: 128]
        #expect(model.showsInlineNew)
        model.archiveSwitch = true
        model.status = .done
        #expect(!model.showsInlineNew)
    }

    @Test(arguments: [1, 2, 9, 10, 99, 100, 128], [DynamicTypeSize.large, .accessibility1])
    func intrinsicChipAtTrailingMargin(count: Int, type: DynamicTypeSize) async throws {
        let frames = Frames()
        let row = SessionsInlineNewLayout(spacing: 8, showsNew: true) {
            Text("Research and Quarterly Planning Assistant for Every Project")
                .lineLimit(1).truncationMode(.tail)
                .padding(.horizontal, 12)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.filter = $0 }
            pill(SessionsNewChip.reservedCaption)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.reserved = $0 }
                .hidden()
            pill(SessionsNewChip.caption(count)!)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.chip = $0 }
        }
        .font(.subheadline.weight(.medium)).dynamicTypeSize(type)
        .padding(.horizontal, 16)
        let host = UIHostingController(rootView: row)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        let chip = try #require(frames.chip)
        let filter = try #require(frames.filter)
        let reserved = try #require(frames.reserved)
        let intrinsic = UIHostingController(rootView: pill(SessionsNewChip.caption(count)!)
            .font(.subheadline.weight(.medium)).dynamicTypeSize(type))
            .sizeThatFits(in: CGSize(width: 1000, height: 100))
        #expect(abs(chip.width - intrinsic.width) < 1)
        #expect(abs(chip.maxX - 304) < 1)
        #expect(abs(filter.minX - 16) < 1)
        let budget = SessionsInlineNewLayout(spacing: 8, showsNew: true)
            .filterBudget(rowWidth: 288, reservedWidth: reserved.width)
        #expect(budget == 288 - 8 - reserved.width)
        #expect(filter.width <= budget + 1)
        #expect(filter.maxX + 8 <= chip.minX + 1)
        #expect(abs(filter.midY - chip.midY) < 1)
        if count < 10 { #expect(chip.width < reserved.width) }
    }

    @Test func noNewLeavesWholeFilterBudget() {
        let layout = SessionsInlineNewLayout(spacing: 8, showsNew: false)
        #expect(layout.filterBudget(rowWidth: 288, reservedWidth: 108) == 288)
    }

    @Test func phoneHasNoSecondTriageRow() {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let model = SessionsHeaderModel()
        model.statusChips = [.working: 2, .needsYou: 1]
        #expect(!model.hasRail, "Working and Needs You never open a header rail row on iPhone")
        model.statusChips[.new] = 1
        #expect(model.hasRail, "Inline New still shows on Row 1")
    }

    private final class Frames {
        var filter: CGRect?
        var reserved: CGRect?
        var chip: CGRect?
    }

    private func pill(_ caption: String) -> some View {
        HStack(spacing: 6) {
            Circle().frame(width: 7, height: 7)
            Text(caption).monospacedDigit().lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 4).frame(minHeight: 44).fixedSize()
    }

    @Test(arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
    func reservationFitsEveryVisibleCount(category: UIContentSizeCategory) {
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        let preferred = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        let font = UIFont.monospacedDigitSystemFont(ofSize: preferred.pointSize, weight: .medium)
        let reserved = (SessionsNewChip.reservedCaption as NSString).size(withAttributes: [.font: font]).width
        for count in 1...128 {
            let caption = SessionsNewChip.caption(count)!
            let width = (caption as NSString).size(withAttributes: [.font: font]).width
            #expect(width <= reserved)
        }
    }
}

@Suite(.serialized) @MainActor
struct SessionsStatusRowTests {
    @Test func triageOrderAndFullCaptions() {
        let model = SessionsHeaderModel()
        model.statusChips = [.new: 128, .working: 12, .needsYou: 3, .done: 9]
        #expect(model.shownStatus == [.needsYou, .working, .new])
        #expect(SessionsStatusCaption.caption(.needsYou, count: 3) == "3 Needs You")
        #expect(SessionsStatusCaption.caption(.working, count: 12) == "12 Working")
        #expect(SessionsStatusCaption.caption(.new, count: 128) == "99+ New")
    }

    @Test(arguments: SessionStatusChip.liveChips)
    func pickedZeroStillShows(chip: SessionStatusChip) {
        let model = SessionsHeaderModel()
        model.status = chip
        #expect(model.shownStatus == [chip])
        #expect(SessionsStatusCaption.caption(chip, count: 0).hasPrefix("0 "))
        model.archiveSwitch = true
        model.status = .done
        #expect(model.shownStatus.isEmpty)
    }

    @Test func emptyStatusDoesNotReserveARow() {
        guard UIDevice.current.userInterfaceIdiom != .phone else { return }   // the phone has no status row
        let model = makeModel()
        let empty = height(model, width: 390)
        model.statusChips = [.new: 1]
        let one = height(model, width: 390)
        #expect(one >= empty + 44)
        model.statusChips = [:]
        #expect(abs(height(model, width: 390) - empty) < 1)
    }

    @Test(arguments: [DynamicTypeSize.large, .accessibility5])
    func fullPillsWrapAndHeaderReportsTheirHeight(type: DynamicTypeSize) {
        guard UIDevice.current.userInterfaceIdiom != .phone else { return }   // the phone has no status row
        let model = makeModel()
        let empty = height(model, width: 320, type: type)
        model.statusChips = [.new: 128, .working: 12345, .needsYou: 12345]
        let narrow = height(model, width: 320, type: type)
        let wide = height(model, width: 1400, type: type)
        #expect(narrow > wide + 40)
        #expect(narrow > empty + 88)
    }

    @Test(arguments: [DynamicTypeSize.large, .accessibility5])
    func oversizedPillWrapsItsWordsWithoutOverflow(type: DynamicTypeSize) async throws {
        let model = SessionsHeaderModel()
        model.statusChips = [.needsYou: Int.max]
        var frame = CGRect.zero
        let pill = SessionsHeaderView(model: model).iosStatusPill(.needsYou, wraps: true)
            .dynamicTypeSize(type)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        let root = PagesFlowLayout(spacing: 8, lineSpacing: 0) { pill }
            .frame(width: 240, alignment: .leading)
        let host = UIHostingController(rootView: root)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 240, height: 500))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        #expect(frame.width > 0)
        #expect(frame.minX >= -1)
        #expect(frame.maxX <= 241)
        #expect(frame.height > 44)
    }

    private func makeModel() -> SessionsHeaderModel {
        let model = SessionsHeaderModel()
        model.bots = [SessionChipBot(id: "demo", name: "Otto", head: Head.resolve(nil, profile: "demo"), isWorking: false)]
        return model
    }

    private func height(_ model: SessionsHeaderModel, width: CGFloat, type: DynamicTypeSize = .large) -> CGFloat {
        UIHostingController(rootView: SessionsHeaderView(model: model).dynamicTypeSize(type))
            .sizeThatFits(in: CGSize(width: width, height: 10000)).height
    }
}
