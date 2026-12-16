import Foundation
import Testing
@testable import HermesHQNative

@Suite("Usage availability · gateway JSON regressions")
struct UsageAvailabilityTests {
    private func catalog(_ slug: String, usage: String = "null") -> ModelOptions {
        let text = """
        {"providers":[{"slug":"\(slug)","name":"\(slug)","authenticated":true,"models":["example-model"],"usage":\(usage)}]}
        """
        return ModelOptions(json: try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)))
    }

    @Test func unlimitedKeyNeverInheritsAnOldQuota() {
        // A catalog can previously have a key cap; a later successful /usage has no cap.
        let old = catalog("openrouter", usage: #"{"windows":[{"label":"API key quota","used_percent":0}]}"#)
        let incoming = catalog("openrouter", usage: #"{"windows":[],"details":["Credits balance: $12.34","API key usage: $5.00 total • $1.25 today"]}"#)
        let result = SidebarUsage.stabilized(incoming: incoming, sameProfile: old, displayed: old, isProvisional: false)
        let blocks = UsageLimitsModel.blocks(result, currentProvider: "openrouter")
        #expect(blocks.flatMap(\.gauges).isEmpty, "An empty successful key usage must clear the old API key quota, not show 100%")
        let report = UsageLimitsModel.reportedBalances("Provider: openrouter\nCredits balance: $12.34\nAPI key usage: $5.00 total")
        let balances = UsageLimitsModel.balanceRows(result, blocks: blocks, currentProvider: "openrouter", report: .done(report), billing: .notAsked, offline: false)
        #expect(balances.first?.balance == .amount("$12.34"))
    }

    @Test func claudeWithoutCachedUsageStaysVisible() {
        // inventory omits usage when the upstream OAuth usage fetch fails (including HTTP 429).
        let incoming = catalog("anthropic")
        let blocks = UsageLimitsModel.blocks(incoming, currentProvider: "")
        #expect(blocks.first?.notes == ["Limits unavailable"])
        #expect(SidebarUsage.rows(blocks).rows.first?.title == "Claude")
    }

    @Test func claudeErrorDoesNotTriggerImmediateFollowUp() {
        #expect(!UsageLimitsModel.worthAskingAgain(catalog("anthropic")), "A missing OAuth reading must not amplify a rate limit with a 4-second retry")
    }

    @Test func staleClaudeKeepsReadingAndOriginalTimestampEvenAfterReset() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let fresh = catalog("anthropic", usage: #"{"windows":[{"label":"Session","used_percent":40,"resets_at":"2027-01-15T09:00:00Z"}]}"#)
        let first = SidebarUsage.stabilized(incoming: fresh, sameProfile: nil, displayed: nil, isProvisional: false, now: at)
        let cold = catalog("anthropic")
        let stale = SidebarUsage.stabilized(incoming: cold, sameProfile: first, displayed: nil, isProvisional: false, now: at.addingTimeInterval(3600))
        let again = SidebarUsage.stabilized(incoming: cold, sameProfile: stale, displayed: nil, isProvisional: false, now: at.addingTimeInterval(7200))
        #expect(again.providers.first?.usage?.observedAt == at)
        #expect(again.providers.first?.usage?.isStale == true)
        let block = UsageLimitsModel.blocks(again, currentProvider: "", now: at.addingTimeInterval(86_400)).first
        #expect(block?.gauges.first?.left == 0.6)
        #expect(block?.notes.first?.contains("as of") == true)
        #expect(!SidebarUsage.hasMissingKnownProvider(in: cold, comparedTo: first))
        let recovered = SidebarUsage.stabilized(incoming: fresh, sameProfile: again, displayed: nil, isProvisional: false, now: at.addingTimeInterval(7200))
        #expect(recovered.providers.first?.usage?.isStale == false)
        #expect(recovered.providers.first?.usage?.observedAt == at.addingTimeInterval(7200))
    }

    @Test func explicitEmptyKeyClearsProvisionalCrossProfileQuotaToo() {
        let old = catalog("openrouter", usage: #"{"windows":[{"label":"API key quota","used_percent":0}]}"#)
        let empty = catalog("openrouter", usage: #"{"windows":[]}"#)
        let merged = SidebarUsage.stabilized(incoming: empty, sameProfile: nil, displayed: old, isProvisional: true)
        #expect(UsageLimitsModel.blocks(merged, currentProvider: "").flatMap(\.gauges).isEmpty)
        #expect(!SidebarUsage.hasPendingUsage(empty.providers[0]))
    }

    @Test func firstUnlimitedKeyAndUsageDetailsDoNotCreateBars() {
        let incoming = catalog("openrouter", usage: #"{"windows":[],"details":["Credits balance: $12.34","API key usage: $5.00 total"]}"#)
        #expect(UsageLimitsModel.blocks(incoming, currentProvider: "").isEmpty)
        #expect(SidebarUsage.rows(UsageLimitsModel.blocks(incoming, currentProvider: "")).rows.isEmpty)
    }

    @Test func signedOutAndOtherAPIProvidersAreNotMisrepresented() {
        var out = catalog("anthropic")
        out.providers[0].authenticated = false
        #expect(UsageLimitsModel.blocks(out, currentProvider: "").isEmpty)
        #expect(UsageLimitsModel.blocks(catalog("deepseek"), currentProvider: "").isEmpty)
        #expect(UsageLimitsModel.blocks(catalog("anthropic", usage: #"{"windows":[]}"#), currentProvider: "").first?.notes == ["Limits unavailable"])
    }

    @MainActor @Test func missingClaudeUsesOneReadAndKeepsNormalThrottle() async {
        var at = Date(timeIntervalSince1970: 1_800_000_000)
        let engine = SidebarUsageEngine()
        engine.now = { at }
        engine.currentAccount = { "demo-gateway" }
        engine.sleep = { _ in await Task.yield() }
        var reads = 0
        engine.fetchCatalog = { _ in reads += 1; return catalog("anthropic") }
        engine.refresh(reason: .initial)
        await engine.waitForIdle()
        #expect(reads == 1)
        #expect(engine.rows.rows.first?.title == "Claude")
        engine.refresh(reason: .foreground)
        await engine.waitForIdle()
        #expect(reads == 1)
        at = at.addingTimeInterval(SidebarUsage.foregroundStaleAfter)
        engine.refresh(reason: .foreground)
        await engine.waitForIdle()
        #expect(reads == 2)
        engine.forget()
    }

    @Test func keyWithExplicitQuotaStillHasItsBar() {
        let incoming = catalog("openrouter", usage: #"{"windows":[{"label":"API key quota","used_percent":25}]}"#)
        #expect(UsageLimitsModel.blocks(incoming, currentProvider: "").first?.gauges.first?.left == 0.75)
    }
}
