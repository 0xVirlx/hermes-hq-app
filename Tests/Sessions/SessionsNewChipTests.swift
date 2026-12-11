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
        let pill = SessionsHeaderView(model: model).iosStatusPill(.needsYou)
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
