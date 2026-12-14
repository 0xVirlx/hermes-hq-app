import Foundation
import Testing
@testable import HermesHQNative

/// [usage-bars] Issue #1242: Settings › Appearance › Usage Bars. Show Left (the default) draws what is left and drains;
/// Show Used draws what is used and fills. The mapping from an allowance's `left` to the bar, the words, the pace tick
/// and the sidebar's strings is `UsageBarDirection`; the colours stay by what is left.
@Suite(.serialized) struct UsageBarDirectionTests {
    private func gauge(_ left: Double) -> UsageGauge { UsageGauge(id: "g", title: "Weekly", left: left, reset: "resets in 2d") }

    @Test func showLeftIsTheDefaultAndAnUnknownValueReadsAsIt() {
        #expect(UsageBarDirection.stored(nil) == .left)
        #expect(UsageBarDirection.stored("sideways") == .left)
        #expect(UsageBarDirection.stored("used") == .used)
        #expect(UsageBarDirection.allCases.map(\.title) == ["Show Left", "Show Used"])
    }

    @Test func theBarIsWhatIsLeftOrWhatIsUsed() {
        #expect(UsageBarDirection.left.fill(left: 0.84) == 0.84)
        #expect(abs(UsageBarDirection.used.fill(left: 0.84) - 0.16) < 1e-9)
        #expect(UsageBarDirection.left.fill(left: 0) == 0)
        #expect(UsageBarDirection.used.fill(left: 0) == 1)
        #expect(UsageBarDirection.left.fill(left: 1) == 1)
        #expect(UsageBarDirection.used.fill(left: 1) == 0)
    }

    @Test func outOfRangeOrBrokenNumbersAreHeldInsideTheBar() {
        #expect(UsageBarDirection.left.fill(left: 1.4) == 1)
        #expect(UsageBarDirection.left.fill(left: -0.2) == 0)
        #expect(UsageBarDirection.used.fill(left: 1.4) == 0)
        #expect(UsageBarDirection.used.fill(left: -0.2) == 1)
        #expect(UsageBarDirection.used.fill(left: .nan) == 1)
        #expect(UsageBarDirection.left.percent(left: .nan) == "0%")
    }

    @Test func theLabelFollowsTheChoice() {
        #expect(UsageBarDirection.left.text(left: 0.84) == "84% left")
        #expect(UsageBarDirection.used.text(left: 0.84) == "16% used")
        #expect(UsageBarDirection.left.percent(left: 0.84) == "84%")
        #expect(UsageBarDirection.used.percent(left: 0.84) == "16%")
        #expect(UsageBarDirection.left.word == "left" && UsageBarDirection.used.word == "used")
    }

    @Test func leftAndUsedAlwaysAddUpToAHundred() {
        for step in 0...1000 {
            let left = Double(step) / 1000
            let a = Int(UsageBarDirection.left.percent(left: left).dropLast())!
            let b = Int(UsageBarDirection.used.percent(left: left).dropLast())!
            #expect(a + b == 100, "left \(left)")
        }
        // 84.5 % rounds up for left; used is the rest, not a second rounding (which would say 16 and add up to 101).
        #expect(UsageBarDirection.left.percent(left: 0.845) == "85%")
        #expect(UsageBarDirection.used.percent(left: 0.845) == "15%")
    }

    @Test func theEvenPaceTickMirrorsWithTheBar() {
        // A window 30 % gone: an even pace has 70 % left (tick at 70 % from the edge while the bar drains) and 30 % used.
        #expect(abs(UsageBarDirection.left.marker(elapsed: 0.3) - 0.7) < 1e-9)
        #expect(UsageBarDirection.used.marker(elapsed: 0.3) == 0.3)
        // An allowance with 50 % left has used more than an even pace (30 %) by now: its bar ends short of the tick when
        // draining and past it when filling, so burning faster than an even pace reads the same in both.
        let leftBehind = UsageBarDirection.left.fill(left: 0.5) < UsageBarDirection.left.marker(elapsed: 0.3)
        let usedAhead = UsageBarDirection.used.fill(left: 0.5) > UsageBarDirection.used.marker(elapsed: 0.3)
        #expect(leftBehind && usedAhead)
    }

    @Test func theWarningColoursStayByWhatIsLeft() {
        // Colour is read from the gauge's `left` (`warning`, `low`), never from the bar's width.
        #expect(gauge(0.05).low && gauge(0.05).warning)
        #expect(!gauge(0.2).low && gauge(0.2).warning)
        #expect(!gauge(0.6).warning)
        #expect(UsageBarDirection.used.fill(left: 0.05) > 0.9, "a nearly full Used bar is the red one")
    }

    @Test func aGaugeSaysItInTheChosenWords() {
        #expect(gauge(0.62).leftText == "62% left")
        #expect(gauge(0.62).detail == "62% left · resets in 2d")
        #expect(gauge(0.62).text(.used) == "38% used")
        #expect(gauge(0.62).detail(.used) == "38% used · resets in 2d")
        #expect(gauge(0.62).detail(.left) == gauge(0.62).detail)
    }

    @Test func theSidebarsFiguresFollowTheChoice() {
        let row = SidebarUsageRow(id: "a", title: "Claude", accountCount: 1, gauges: [gauge(0.62)], note: nil, all: [gauge(0.62), gauge(0.24)])
        #expect(SidebarUsage.figure(gauge(0.62)) == "62%")
        #expect(SidebarUsage.figure(gauge(0.62), .used) == "38%")
        #expect(row.ringText == "24%" && row.ringText(.left) == "24%")
        #expect(row.ringText(.used) == "76%", "the ring's figure is the tightest allowance, as used")
        #expect(SidebarUsage.spoken(row).contains("62% left"))
        #expect(SidebarUsage.spoken(row, .used).contains("38% used") && !SidebarUsage.spoken(row, .used).contains("left"))
        #expect(SidebarUsage.tip(row, .used).contains("Weekly: 38% used · resets in 2d"))
        #expect(SidebarUsage.tip(row).contains("Weekly: 62% left"))
        let noted = SidebarUsageRow(id: "b", title: "Other", accountCount: 1, gauges: [], note: "Rate limited · back in 2h", all: [])
        #expect(noted.ringText(.used) == "!")
    }

    @Test func theMenuSubtitleAndPlanTileFollowTheChoice() {
        // "Weekly · 62% left" (Show Left) / "Weekly · 38% used": the plan tile reads the figure over the window either way.
        let left = ModelPanelModel.planFact("Weekly · 62% left")
        #expect(left.value == "62% left" && left.caption == "Weekly" && left.spoken == "Weekly · 62% left")
        let used = ModelPanelModel.planFact("Weekly · 38% used")
        #expect(used.value == "38% used" && used.caption == "Weekly" && used.spoken == "Weekly · 38% used")
        let parts = ModelPanelModel.factParts([used])
        #expect(parts.first?.figure == "38%" && parts.first?.words == " used")
        // A limit that isn't an allowance still reads as before.
        let limited = ModelPanelModel.planFact("Rate limited · back in 2h")
        #expect(limited.value == "Rate limited" && limited.caption == "Back in 2h")
    }

    @Test func aMoneyAllowanceReadsInTheChosenWords() {
        #expect(UsageBarDirection.left.amountLine(remaining: "$7.50", total: "$10.00", left: 0.75) == "$7.50 of $10.00 left")
        #expect(UsageBarDirection.used.amountLine(remaining: "$7.50", total: "$10.00", left: 0.75) == "25% of $10.00 used")
        #expect(UsageBarDirection.used.amountLine(remaining: nil, total: nil, left: 0.75) == "25% used")
        #expect(UsageBarDirection.left.amountLine(remaining: nil, total: nil, left: 0.75) == " of  left", "as the page always read")
    }

    @Test func theChoiceIsStoredAndSyncs() {
        #expect(SyncedSettingKeys.settings.contains(UsageBarDirection.key))
        let saved = UserDefaults.standard.object(forKey: UsageBarDirection.key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: UsageBarDirection.key) } else { UserDefaults.standard.removeObject(forKey: UsageBarDirection.key) }
        }
        UserDefaults.standard.removeObject(forKey: UsageBarDirection.key)
        #expect(UsageBarDirection.chosen == .left)
        UsageBarDirection.chosen = .used
        #expect(UserDefaults.standard.string(forKey: UsageBarDirection.key) == "used")
        #expect(UsageBarDirection.chosen == .used)
        UsageBarDirection.chosen = .left
        #expect(UsageBarDirection.chosen == .left)
    }

    @Test func theSettingIsFoundInSearchAndOnAppearance() {
        func find(_ words: String) -> [SettingsSearchEntry] { SettingsSearch.results(words, in: SettingsSearch.appRows) }
        #expect(find("usage bars").first?.target == .root(AppearanceRows.usageBars))
        #expect(find("show used").first?.label == "Usage Bars")
        #expect(AppearanceRows.contains(AppearanceRows.usageBars))
        #expect(SettingsRootModel.category(ofRow: AppearanceRows.usageBars) == .appearance)
    }
}
