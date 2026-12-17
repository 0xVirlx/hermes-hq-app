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

    @Test func preBindAliasAcquiresExactlyOneClaim() async throws {
        let client = PromptFakeClient()
        client.setReady(["resumed_handshake": false])
        let center = ServerRequestCenter(client: client, enabled: true)
        defer { center.shutdown() }
        func deliver(_ alias: String) {
            center.receive(GatewayEvent(type: LocalEvent.serverRequest, sessionId: "runtime", seq: nil,
                payload: ["id": .string(alias), "method": "approval", "epoch": 1,
                          "params": ["request_id": "A", "command": "demo", "execution_generation": 7]]))
        }
        deliver("first")
        #expect(center.approvalTarget("first") == nil)
        center.bound(runtime: "runtime", previous: nil, profile: "one", profileParam: "one", storedId: nil)
        let target = try #require(center.approvalTarget("first"))
        #expect(target.socket.profile == "one")
        deliver("second")
        #expect(center.entries.count == 1)
        #expect(try await center.answerApproval(target, .once) == .unconfirmed)
        deliver("third")
        #expect(center.entries.compactMap { center.approvalTarget($0.id) }.isEmpty)
        #expect(client.answers.map(\.id) == ["first"])
    }

    @Test func rawAuthorityRequiresCurrentAttachment() async throws {
        let client = PromptFakeClient()
        client.setReady(["session_authority": true])
        client.attachments.set([:])
        let center = ServerRequestCenter(client: client, enabled: true)
        defer { center.shutdown() }
        center.bound(runtime: "runtime", previous: nil, profile: "default", profileParam: nil, storedId: nil)
        let fixture = ApprovalReceiptProvenanceTests()
        fixture.deliver(center)
        #expect(center.approvalTarget("srq-live") == nil)
        client.attachments.set([.init(session: "runtime", profile: nil): "attached"])
        fixture.deliver(center)
        let target = try #require(center.approvalTarget("srq-live"))
        client.attachments.set([:])
        #expect(try await center.answerApproval(target, .deny) == .gone)
        #expect(client.answers.isEmpty)
    }

    @Test func earlySettlementWaitsForExactReceipt() async throws {
        let client = PromptFakeClient()
        client.setReady(["session_authority": true])
        let center = ServerRequestCenter(client: client, enabled: true)
        defer { center.shutdown() }
        client.onCall { method, _ in
            guard method == "approval.respond" else { return [:] }
            await center.receive(GatewayEvent(type: "approval.settled", sessionId: "runtime", seq: nil,
                payload: ["prompt_id": "approval-A", "execution_generation": 7]))
            return ["status": "resolved", "prompt_id": "approval-A"]
        }
        resume(center, open: true)
        let target = try #require(center.approvalTarget("queue:approval-A"))
        #expect(try await center.answerApproval(target, .once) == .accepted)
        #expect(center.entries.first?.state == .leaving)
        #expect(center.entries.first?.answering == .once)
    }

    @Test func olderSnapshotCannotClearNewerPrompt() {
        let events = OpenRequestsIntercept.events(method: "session.resume", params: ["session_id": "runtime"],
            result: ApprovalReceiptProvenanceTests.upstreamResume(withPrompt: true), epoch: 1, includeApprovals: false)
        #expect(!events.contains { $0.type == "approval.request" })
        #expect(events.last?.payload["approval_ids"] == nil)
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

    // openclaw/openclaw d15ad5efd6a3 packages/gateway-protocol/src/schema/approvals.ts:
    // PendingSessionApprovalEventSchema → ApprovalResolveParamsSchema → ApprovalResolveResultSchema.
    @Test(arguments: ["exec", "plugin", "system-agent"])
    func unifiedOpenClawSnapshots(_ kind: String) throws {
        var presentation: [String: JSONValue] = ["kind": .string(kind), "allowedDecisions": ["allow-once", "deny"]]
        if kind == "exec" { presentation["commandText"] = "echo demo" }
        else {
            presentation["title"] = "Review"
            presentation["description"] = "Review proposal"
            if kind == "plugin" { presentation["severity"] = "warning" }
            else { presentation["proposalHash"] = .string(String(repeating: "a", count: 64)) }
        }
        var snapshot: [String: JSONValue] = ["id": "approval-A", "urlPath": "/approval/approval-A", "createdAtMs": 1700000000000,
            "expiresAtMs": 1900000000000, "status": "pending", "presentation": .object(presentation)]
        let event: JSONValue = ["phase": "pending", "sessionKey": "runtime", "updatedAtMs": 1700000000000, "approval": .object(snapshot)]
        let mapped = try #require(OpenClawTranslation.pendingApprovalRow(from: event))
        #expect(mapped.kind == kind && mapped.sessionKey == "runtime")
        #expect(ServerRequestCenter.offeredApprovalChoices(mapped.row) == ["once", "deny"])
        let claw = decision(.openClaw(kind: mapped.kind, incarnation: "1"), .openClaw)
        guard case .rpc("approval.resolve", let frame) = claw.frame else { Issue.record("expected resolve"); return }
        #expect(frame == ["id": "approval-A", "kind": .string(kind), "decision": "allow-once"])
        snapshot["canDecide"] = false
        let disabled = try #require(OpenClawTranslation.pendingApprovalRow(from: .object(snapshot)))
        #expect(ServerRequestCenter.offeredApprovalChoices(disabled.row).isEmpty)
        snapshot["canDecide"] = nil
        snapshot["kind"] = kind == "exec" ? "plugin" : "exec"
        #expect(OpenClawTranslation.pendingApprovalRow(from: .object(snapshot)) == nil)
        snapshot["kind"] = nil
        snapshot["resolvedAtMs"] = 1700000001000
        snapshot["status"] = "allowed"; snapshot["decision"] = "allow-once"; snapshot["reason"] = "user"
        #expect(claw.outcome(["applied": true, "approval": .object(snapshot)]) == .accepted)
        snapshot["kind"] = kind == "exec" ? "plugin" : "exec"
        #expect(claw.outcome(["applied": true, "approval": .object(snapshot)]) == .unconfirmed)
        snapshot["kind"] = nil
        snapshot["status"] = "denied"; snapshot["decision"] = "deny"; snapshot["reason"] = "malformed-verdict"
        #expect(claw.outcome(["applied": true, "approval": .object(snapshot)]) == .unconfirmed)
    }

    @Test func handshakeDoesNotProveExactTargeting() {
        #expect(ApprovalSocket.negotiated(["resumed_handshake": false], epoch: 1).dialect == .rawOnly)
        #expect(!RPCError(code: -33003, message: "remote", data: ["reason": "offline"]).isNotConnected)
    }

    @Test func diagnosticsExcludeAnswersAndErrorText() {
        let trace = DecisionTrace(id: "43", method: "clarify.respond", epoch: 1, session: "secret-session", profile: "private-profile", generation: 7, prompt: "approval-A", decision: nil)
        let line = trace.line(.failure(RPCError(code: 4001, message: "secret-command")))
        #expect(line.contains("rpc_id=43 method=clarify.respond"))
        #expect(line.contains("choice=answer epoch=1 result=4001"))
        #expect(!line.contains("secret") && !line.contains("private-profile") && !line.contains("approval-A"))
    }
}
