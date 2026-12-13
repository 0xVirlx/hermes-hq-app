#if DEBUG
import Foundation

/// DEBUG `-WatchDemoScreen liveQuestion|liveQuestionSheet|liveApproval|liveApprovalSheet`: the live source
/// (`LiveWatchConversationSource`) on a made-up gateway that answers in the Hermes HQ plugin's own format
/// (`GET /api/plugins/hermes-hq-push/watch/asks`, docs/watch-live.md). Scout's chat waits on a question, Nova's on a
/// command approval; `…Sheet` opens it full screen. An answer is taken and the card goes, as on a gateway. Nothing
/// leaves the watch: every request is answered here.
nonisolated enum WatchDemoLiveAsks {
    static let handoff = WatchHandoff(current: "demo-live", accounts: [
        WatchAccount(id: "demo-live", label: "Demo", url: "https://demo.example.com", bearer: "demo-token",
                     bots: [WatchRosterBot(profile: "scout", name: "Scout", session: "demo-scout"),
                            WatchRosterBot(profile: "nova", name: "Nova", session: "demo-nova")], rosterKnown: true)
    ])

    /// `GET /watch/asks` for Scout's chat: a question with three answers and room for the person's own.
    static let question = #"""
    {"ok": true, "session_id": "demo-scout", "working": true, "asks": [
      {"id": "c-demo-trail", "kind": "question", "question": "Which trail should I plan for?",
       "choices": ["The shorter loop by the lake", "The ridge path with the view", "Whichever is less muddy"],
       "multi_select": false, "allows_text": true, "timeout_s": 600}]}
    """#

    /// `GET /watch/asks` for Nova's chat: a command approval with all four of Hermes's choices.
    static let approval = #"""
    {"ok": true, "session_id": "demo-nova", "working": true, "asks": [
      {"id": "req-demo-build", "kind": "approval", "command": "cd /tmp/demo && rm -rf ./build && make build",
       "whole_command": true, "description": "Recursive delete in the project folder",
       "summary": "cd /tmp/demo && rm -rf ./build && make build", "choices": ["once", "session", "always", "deny"],
       "edit": false}]}
    """#

    private static func page(_ rows: [(String, String)], session: String) -> Data {
        let messages = rows.enumerated().map { index, row in ["id": index + 1, "role": row.0, "content": row.1] as [String: Any] }
        return (try? JSONSerialization.data(withJSONObject: [
            "session_id": session, "messages": messages,
            "pagination": ["limit": 30, "offset": 0, "order": "latest", "returned": messages.count]])) ?? Data()
    }

    static let fetch: LiveWatchConversationSource.Fetch = { request in
        let path = request.url?.path ?? ""
        let query = request.url?.query ?? ""
        if request.httpMethod == "POST", path.hasPrefix(WatchAsksWire.path + "/") {
            return (Data(#"{"ok": true, "status": "resolved"}"#.utf8), 200)
        }
        switch path {
        case "/api/auth/me":
            return (Data(#"{"user": "me"}"#.utf8), 200)
        case WatchAsksWire.path:
            return (Data((query.contains("demo-scout") ? question : approval).utf8), 200)
        case "/api/sessions/demo-scout/messages":
            return (page([("user", "Plan a quiet afternoon walk for Saturday."),
                          ("assistant", "Happy to. Two trails start near you.")], session: "demo-scout"), 200)
        case "/api/sessions/demo-nova/messages":
            return (page([("user", "Clean the build folder and build again."),
                          ("assistant", "I'll clear the old build first.")], session: "demo-nova"), 200)
        default:
            return (Data(#"{"detail": "Not Found"}"#.utf8), 404)
        }
    }

    @MainActor static func store(defaults: UserDefaults) -> WatchStore {
        let store = WatchStore(source: NoGatewayWatchConversationSource(), appState: .bots, defaults: defaults,
                               live: { LiveWatchConversationSource(account: $0, relay: WatchDemoRelay(), fetch: fetch) },
                               faces: WatchDemoGateways.face)
        store.take(handoff)
        return store
    }
}

/// Sends nowhere (the live-asks demo has no iPhone).
@MainActor struct WatchDemoRelay: WatchRelay {
    func send(_ message: WatchRelayMessage) async throws {}
}
#endif
