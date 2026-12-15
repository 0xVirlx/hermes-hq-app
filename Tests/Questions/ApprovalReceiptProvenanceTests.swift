import Foundation
import Testing
@testable import HermesHQNative

@MainActor struct ApprovalReceiptProvenanceTests {
    func deliver(_ center: ServerRequestCenter, id: String = "srq-live", request: String = "pending", session: String = "runtime", expires: Double? = nil) {
        var params: [String: JSONValue] = ["command": "echo demo", "request_id": .string(request), "choices": ["once", "deny"]]
        if let expires { params["expires_at"] = .number(expires) }
        center.receive(GatewayEvent(type: LocalEvent.serverRequest, sessionId: session, seq: nil,
                                   payload: ["id": .string(id), "method": "approval", "epoch": 1, "params": .object(params)]))
    }

    @Test func repeatedOmissionsAndTurnEndKeepExactAnswerableRequest() async throws {
        let client = PromptFakeClient()
        let center = ServerRequestCenter(client: client, timing: ServerRequestCenterTests.timing, enabled: true)
        defer { center.shutdown() }
        deliver(center)
        for method in ["session.resume", "session.activate", "session.events.since"] {
            center.receive(GatewayEvent(type: LocalEvent.openRequests, sessionId: "runtime", seq: nil,
                                       payload: ["ids": [], "method": .string(method)]))
        }
        center.receive(GatewayEvent(type: "gateway.ready", sessionId: "", seq: nil, payload: [:]))
        center.receive(GatewayEvent(type: "message.complete", sessionId: "runtime", seq: nil, payload: [:]))
        center.replayApprovals("runtime")
        try? await Task.sleep(for: .milliseconds(250))
        #expect(center.prompts(for: ["runtime"]).approvals.map(\.id) == ["srq-live"])
        try await center.answerApproval("srq-live", .once)
        #expect(client.answers == [PromptFakeClient.Answer(id: "srq-live", result: ["choice": "once"])])
    }

    @Test func canonicalSettlementOnlyClosesItsMatchAndBlocksLateSnapshots() async {
        let client = PromptFakeClient()
        let center = ServerRequestCenter(client: client, enabled: true)
        defer { center.shutdown() }
        deliver(center)
        deliver(center, id: "srq-other", request: "other")
        let settled = GatewayEvent(type: "approval.settled", sessionId: "runtime", seq: nil, payload: ["prompt_id": "pending"])
        #expect(ServerRequestCenter.makeEventFilter()(settled))
        center.receive(settled)
        #expect(center.prompts(for: ["runtime"]).approvals.map(\.id) == ["srq-other"])
        // Both live redelivery and a late pending projection must respect the tombstone.
        deliver(center)
        center.receive(GatewayEvent(type: LocalEvent.openRequests, sessionId: "runtime", seq: nil,
                                   payload: ["ids": [], "pending_approval": ["request_id": "pending", "command": "echo demo"]]))
        client.onCall { _, _ in ["approvals": [["request_id": "pending", "command": "echo demo"]]] }
        center.replayApprovals("runtime")
        #expect(await waitUntil { !client.calls("approval.pending").isEmpty })
        await Task.yield()
        #expect(center.prompts(for: ["runtime"]).approvals.map(\.id) == ["srq-other"])
    }

    @Test func gatewayDeadlineExpiresWithoutAnswerAndCannotResurrect() async throws {
        let client = PromptFakeClient()
        let center = ServerRequestCenter(client: client, enabled: true)
        defer { center.shutdown() }
        center.now = { Date(timeIntervalSince1970: 1000) }
        deliver(center, expires: 1100)
        center.expireApprovals()
        #expect(center.prompts(for: ["runtime"]).approvals.count == 1)
        center.dismissExpiredApproval("srq-live")
        #expect(center.prompts(for: ["runtime"]).approvals.count == 1, "local estimate cannot dismiss a live card")
        center.now = { Date(timeIntervalSince1970: 1101) }
        center.expireApprovals()
        let prompts = center.prompts(for: ["runtime"])
        #expect(prompts.approvals.isEmpty)
        #expect(prompts.timedOut == ["srq-live"])
        #expect(ApprovalReceipts.line(choice: nil, expired: false, timedOut: true, turnRunning: true) == .expired)
        deliver(center, expires: 1100)
        #expect(center.prompts(for: ["runtime"]).approvals.isEmpty)
        #expect(client.answers.isEmpty)
    }

    @Test func runtimeRotationPreservesTheOriginalApprovalAuthority() async throws {
        let client = PromptFakeClient()
        let center = ServerRequestCenter(client: client, enabled: true)
        defer { center.shutdown() }
        let link = PromptChatLink(center: center)
        link.bind(runtime: "runtime", profile: "default", profileParam: "default", storedId: "stored")
        deliver(center)
        link.bind(runtime: "next-runtime", profile: "default", profileParam: "default", storedId: "stored")
        #expect(link.prompts.approvals.map(\.id) == ["srq-live"])
        #expect(center.entry("srq-live")?.sessionId == "runtime")
        try await center.answerApproval("srq-live", .once)
        #expect(client.answers.map(\.id) == ["srq-live"])
    }

    @Test func sameStringsOnTwoGatewaysAreIsolated() async throws {
        let a = PromptFakeClient(accountId: "gateway-a"), b = PromptFakeClient(accountId: "gateway-b")
        let ca = ServerRequestCenter(client: a, enabled: true), cb = ServerRequestCenter(client: b, enabled: true)
        defer { ca.shutdown(); cb.shutdown() }
        for center in [ca, cb] {
            center.bound(runtime: "runtime", previous: nil, profile: "default", profileParam: "default", storedId: "stored")
            deliver(center)
        }
        ca.receive(GatewayEvent(type: "approval.settled", sessionId: "runtime", seq: nil, payload: ["request_id": "pending"]))
        #expect(ca.prompts(for: ["runtime"]).approvals.isEmpty)
        #expect(cb.prompts(for: ["runtime"]).approvals.count == 1)
        try await cb.answerApproval("srq-live", .deny)
        #expect(a.answers.isEmpty)
        #expect(b.answers.map(\.id) == ["srq-live"])
    }
}
