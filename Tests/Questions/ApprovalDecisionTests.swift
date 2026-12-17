import Foundation
import Testing
@testable import HermesHQNative

@MainActor struct ApprovalDecisionTests {
    // gateway/session_controls.py and gateway/session_pending_controls.py at
    // 750c82d8c6 and e84079c395. Use the same prompt as the socket contract test.
    func resume(_ center: ServerRequestCenter, profile: String? = nil, open: Bool, epoch: Int = 1) {
        let result = ApprovalReceiptProvenanceTests.upstreamResume(withPrompt: open)
        var params: [String: JSONValue] = ["session_id": "runtime"]
        params["profile"] = profile.map(JSONValue.string)
        for event in OpenRequestsIntercept.events(method: "session.resume", params: .object(params), result: result, epoch: epoch) {
            center.receive(event)
        }
    }

    @Test func otherDeviceSettlementWithoutFanoutClosesNeutrally() async throws {
        let client = PromptFakeClient()
        client.setReady(["session_authority": true])
        let center = ServerRequestCenter(client: client, enabled: true)
        defer { center.shutdown() }
        resume(center, open: true)
        let old = try #require(center.approvalTarget("queue:approval-A"))
        center.receive(GatewayEvent(type: "message.complete", sessionId: "runtime", seq: nil, payload: [:]))
        #expect(center.approvalTarget(old.id) == old)
        resume(center, open: false, epoch: 0)
        #expect(center.approvalTarget(old.id) == old)
        resume(center, open: false)
        #expect(center.entries.isEmpty)
        #expect(try await center.answerApproval(old, .once) == .gone)
        #expect(client.calls("approval.respond").isEmpty)
        #expect(ApprovalReceipts.line(choice: nil, expired: false, timedOut: false, turnRunning: false) == .closed)
    }

    @Test func sameRuntimeIdAndGenerationDoNotShareProfileOrClaim() async throws {
        let client = PromptFakeClient()
        client.setReady(["session_authority": true])
        client.attachments.set([.init(session: "runtime", profile: "one"): "s1", .init(session: "runtime", profile: "two"): "s2"])
        client.onCall { method, _ in method == "approval.respond" ? ["status": "resolved", "prompt_id": "approval-A"] : [:] }
        let center = ServerRequestCenter(client: client, enabled: true)
        defer { center.shutdown() }
        for profile in ["one", "two"] {
            center.bound(runtime: "runtime", previous: nil, profile: profile, profileParam: profile, storedId: "runtime")
            resume(center, profile: profile, open: true)
        }
        let targets = center.entries.compactMap { center.approvalTarget($0.id) }
        #expect(targets.map(\.socket.profile) == ["one", "two"])
        for target in targets {
            #expect(try await center.answerApproval(target, .once) == .accepted)
        }
        #expect(client.calls("approval.respond").compactMap { $0.params["profile"]?.string } == ["one", "two"])
    }

    @Test func noAttachmentOrReplacementCannotMintAnAnswer() async throws {
        let client = PromptFakeClient()
        client.setReady(["session_authority": true])
        client.attachments.set([:])
        let center = ServerRequestCenter(client: client, enabled: true)
        defer { center.shutdown() }
        resume(center, open: true)
        #expect(center.entries.isEmpty)
        client.attachments.set([.init(session: "runtime", profile: nil): "s1"])
        resume(center, open: true)
        let old = try #require(center.approvalTarget("queue:approval-A"))
        client.attachments.set([.init(session: "runtime", profile: nil): "s2"])
        #expect(try await center.answerApproval(old, .deny) == .gone)
        #expect(client.calls("approval.respond").isEmpty)
    }

    func decision(_ path: ApprovalDecision.Path, _ dialect: ApprovalSocket.Dialect = .authority) -> ApprovalDecision {
        ApprovalDecision(account: "acct", socket: .init(epoch: 1, dialect: dialect, profile: "one", subscription: "sub"),
                         session: "runtime", request: "approval-A", choice: .once, path: path)
    }

    @Test func nonAuthorityFramesHaveNoGenerationOrPromptAlias() throws {
        let legacy = decision(.exactSidecar(reason: nil), .exactSidecar)
        guard case .rpc("approval.respond", let p) = legacy.frame else { Issue.record("expected sidecar"); return }
        #expect(p == ["session_id": "runtime", "request_id": "approval-A", "choice": "once", "all": false, "profile": "one"])
        guard case .response("srq-42", let value) = decision(.raw(id: "srq-42", reason: nil)).frame else { Issue.record("expected response"); return }
        #expect(value == ["choice": "once"])
        #expect(ApprovalSocket.negotiated([:], epoch: 1).dialect == .rawOnly)
    }

    @Test func hostedRequiresNestedAcceptanceAndCanonicalRequiresExactId() {
        let hosted = decision(.hosted(room: "r", member: "m", task: "t", generation: 7))
        let direct = decision(.authority(generation: 7))
        let ok: JSONValue = ["status": "resolved", "prompt_id": "approval-A"]
        #expect(hosted.outcome(["approved": true, "result": ok]) == .accepted)
        #expect(hosted.outcome(["approved": true]) == .unconfirmed)
        #expect(hosted.outcome(["approved": true, "result": ["status": "already_resolved", "prompt_id": "approval-A"]]) == .gone)
        #expect(direct.outcome(["resolved": 1]) == .unconfirmed)
        #expect(direct.outcome(["status": "resolved", "prompt_id": "other"]) == .unconfirmed)
        #expect(direct.outcome(ok) == .accepted)
    }

    @Test func forcedDenyIsNotAnAllowReceipt() {
        let claw = decision(.openClaw(kind: "exec", incarnation: "1"), .openClaw)
        #expect(claw.outcome(["applied": true, "approval": ["id": "approval-A", "kind": "exec", "decision": "deny", "status": "denied"]]) == .unconfirmed)
        #expect(claw.outcome(["applied": true, "approval": ["id": "approval-A", "kind": "exec", "decision": "allow-once", "status": "allowed"]]) == .accepted)
    }

    @Test func diagnosticsExcludeAnswersAndErrorText() {
        let trace = DecisionTrace(id: "43", method: "clarify.respond", epoch: 1, session: "secret-session", profile: "private-profile", generation: 7, prompt: "approval-A", decision: nil)
        let line = trace.line(.failure(RPCError(code: 4001, message: "secret-command")))
        #expect(line.contains("rpc_id=43 method=clarify.respond"))
        #expect(line.contains("choice=answer epoch=1 result=4001"))
        #expect(!line.contains("secret") && !line.contains("private-profile") && !line.contains("approval-A"))
    }
}
