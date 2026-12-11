import Foundation

// A platform-neutral projection, not a second gateway wire format.
nonisolated struct WatchBot: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    var preview: String
    var unread: Int
    var activity: Int
}

nonisolated struct WatchMessage: Identifiable, Hashable, Sendable {
    let id: String
    let isUser: Bool
    var text: String
    var attachments: [WatchAttachment] = []
    var threadID: String? = nil
    var replies: Int = 0
    var approval: Bool = false
}

nonisolated enum WatchAttachment: Hashable, Sendable {
    case image(String)
    case file(String)
}

nonisolated enum WatchMessageBlock: Equatable, Sendable {
    case text(String)
    case onPhone(String)
}

/// Keep prose intact; never attempt to squeeze code or a table onto a watch.
nonisolated enum WatchMessageFormatter {
    static func blocks(_ markdown: String) -> [WatchMessageBlock] {
        let lines = markdown.components(separatedBy: .newlines)
        var result: [WatchMessageBlock] = []
        var prose: [String] = []
        var index = 0
        func flush() {
            let text = prose.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { result.append(.text(text)) }
            prose.removeAll()
        }
        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                flush()
                let fence = String(line.prefix(3))
                index += 1
                while index < lines.count && !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    index += 1
                }
                result.append(.onPhone("Code"))
            } else if index + 1 < lines.count && line.contains("|") && isTableDivider(lines[index + 1]) {
                flush()
                index += 2
                while index < lines.count && lines[index].contains("|") && !lines[index].isEmpty { index += 1 }
                result.append(.onPhone("Table"))
                continue
            } else {
                prose.append(lines[index])
            }
            index += 1
        }
        flush()
        return result
    }

    private static func isTableDivider(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.contains("-") && trimmed.contains("|")
            && trimmed.allSatisfy { "|-: \t".contains($0) }
    }
}

/// Phase two supplies an account-scoped implementation. No credentials or transport in this projection.
@MainActor protocol WatchConversationSource {
    var bots: [WatchBot] { get }
    func messages(in conversation: String) -> [WatchMessage]
    func send(_ text: String, in conversation: String)
    /// Cumulative text snapshots; a live source can yield gateway updates without changing the UI/store.
    func reply(to text: String, in conversation: String) -> AsyncThrowingStream<String, Error>
    func approve(_ choice: String, in conversation: String)
    func appendReply(_ message: WatchMessage, in conversation: String)
    func markRead(_ botID: String)
}

@MainActor final class DemoWatchConversationSource: WatchConversationSource {
    private(set) var bots: [WatchBot] = [
        .init(id: "atlas", name: "Atlas", preview: "Your weekend plan is ready.", unread: 2, activity: 3),
        .init(id: "nova", name: "Nova", preview: "Can I run this command?", unread: 1, activity: 2),
        .init(id: "scout", name: "Scout", preview: "The trail notes are ready.", unread: 0, activity: 1)
    ]
    private var conversations: [String: [WatchMessage]] = [
        "atlas": [
            .init(id: "question", isUser: true, text: "Plan a quiet weekend outdoors."),
            .init(id: "plan", isUser: false, text: """
            **A little room to recharge**

            Start with a slow breakfast and a short walk. Leave the morning open: there is no need to fit everything into one day.

            On Saturday, choose a shaded trail and take a picnic. Bring water, a light layer and a notebook. Stop whenever you find somewhere worth staying.

            On Sunday, try a nearby garden, then head home early enough to cook something simple. Keep the evening free for a book and a little planning for the week ahead.

            **Keep it flexible**

            If the weather changes, swap the walk for a small museum. The point is to come home rested, not to finish a checklist.
            """, attachments: [.image("Trail preview"), .file("weekend-notes.pdf")], threadID: "weekend-thread", replies: 3),
            .init(id: "details", isUser: false, text: """
            Here are the details for later.

            | Day | Plan |
            | --- | --- |
            | Saturday | Walk |
            | Sunday | Garden |

            ```swift
            let weekend = ["Walk", "Garden"]
            ```

            The full table and code are easier to read on your iPhone.
            """)
        ],
        "nova": [.init(id: "approval", isUser: false, text: "Run this command?", approval: true)],
        "scout": [.init(id: "scout-note", isUser: false, text: "**Trail notes**\n\nTake the shorter loop for a gentle afternoon. The viewpoint is a good place for a break.")],
        "weekend-thread": [
            .init(id: "thread-1", isUser: true, text: "What should I pack?"),
            .init(id: "thread-2", isUser: false, text: "Water, a light jacket and a picnic. Keep your bag light."),
            .init(id: "thread-3", isUser: true, text: "Add a notebook too.")
        ]
    ]

    func messages(in conversation: String) -> [WatchMessage] { conversations[conversation, default: []] }
    func send(_ text: String, in conversation: String) {
        conversations[conversation, default: []].append(.init(id: UUID().uuidString, isUser: true, text: text))
        if let index = bots.firstIndex(where: { $0.id == conversation }) {
            bots[index].preview = text
            bots[index].activity = (bots.map(\.activity).max() ?? 0) + 1
        }
    }
    func reply(to text: String, in conversation: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Task.sleep(for: .seconds(3))
                    let full = "**Demo reply**\n\nI have added your note to this plan. Keep it simple, leave room for a break, and adjust as you go. This response is simulated on your watch; nothing was sent to a server."
                    var partial = ""
                    for word in full.components(separatedBy: " ") {
                        try Task.checkCancellation()
                        partial += (partial.isEmpty ? "" : " ") + word
                        continuation.yield(partial)
                        try await Task.sleep(for: .milliseconds(90))
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    func appendReply(_ message: WatchMessage, in conversation: String) {
        if let index = conversations[conversation, default: []].firstIndex(where: { $0.id == message.id }) {
            conversations[conversation]?[index] = message
        } else {
            conversations[conversation, default: []].append(message)
        }
        if let index = bots.firstIndex(where: { $0.id == conversation }) { bots[index].preview = message.text }
    }
    func approve(_ choice: String, in conversation: String) {
        guard let index = conversations[conversation]?.firstIndex(where: \.approval) else { return }
        conversations[conversation]?[index].approval = false
        conversations[conversation]?[index].text = "Demo decision: \(choice). Nothing was run."
    }
    func markRead(_ botID: String) {
        guard let index = bots.firstIndex(where: { $0.id == botID }) else { return }
        bots[index].unread = 0
        bots[index].activity = (bots.map(\.activity).max() ?? 0) + 1
    }
}
