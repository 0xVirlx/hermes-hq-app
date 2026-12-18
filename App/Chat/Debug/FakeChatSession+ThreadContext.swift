#if DEBUG
import Foundation

extension FakeChatSession {
    /// Invented gateway rows through the production hydration path; no live account.
    /// -HQDemoChat 0 -HQDemoAutoOpen -HQDemoThreadContext
    static var threadContextMessages: [ChatMessage] {
        let caption = "Check the blue kite."
        let literal = UserTextProjection.autoTag + "\n\nThis tag is part of my message."
        let seed = ThreadEnvelope.wrap(caption, history: "user:\nA kite\n\nassistant:\nA blue kite")
        let auto = UserTextProjection.autoTag + "\n" + UserTextProjection.autoParagraph + "\n\n"
        let rows: [JSONValue] = [
            ["role": "user", "row_id": 1, "content": .string(auto + seed),
             "display_metadata": ["submission_id": "hq-local-user-1-42", "gateway_input_owner": "00000000-0000-5000-8000-000000000001"]],
            ["role": "assistant", "row_id": 2, "content": "Only your words are shown above."],
            ["role": "user", "row_id": 3, "content": .string(literal),
             "display_metadata": ["submission_id": "hq-local-user-2-42", "gateway_input_owner": "00000000-0000-5000-8000-000000000002"]],
            ["role": "assistant", "row_id": 4, "content": "Your literal tag stays visible."],
        ]
        return Hydration.fold(rows, threadFirstUserRow: 1).messages
    }
}
#endif
