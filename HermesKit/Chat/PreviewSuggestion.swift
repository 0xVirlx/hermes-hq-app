import Foundation
import CryptoKit

/// The composer only offers links a completed tool produced. Detection never contacts a server or opens a file.
nonisolated enum PreviewSuggestion: Equatable, Hashable, Sendable {
    case web(String)
    case html(String)

    static let limit = 4

    var target: String {
        switch self {
        case .web(let url), .html(let url): return url
        }
    }

    var label: String {
        switch self {
        case .web(let url): return url.hasPrefix("http://") ? String(url.dropFirst(7)) : url
        case .html(let path): return ChangedFiles.basename(path)
        }
    }

    /// Keep ports, percent escapes, the whole query and the fragment. A dev server's variants often differ only there.
    private static func parse(_ raw: String) -> Self? {
        guard raw.utf8.count <= 4096 else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("\\"), !text.contains("…"),
              text.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        var path = text
        if text.contains("://") {
            guard var url = URLComponents(string: text), url.user == nil, url.password == nil else { return nil }
            switch url.scheme?.lowercased() {
            case "http", "https":
                guard let host = url.host?.lowercased(), !host.contains("%"), LinkTargets.isLoopback(host: host),
                      (1...65535).contains(url.port ?? 80), !text.contains(where: \.isWhitespace) else { return nil }
                // CDP is browser control, not a page, even when explicitly opened by a tool.
                let components = (url.path as NSString).standardizingPath.lowercased().split(separator: "/")
                guard url.port != 9222, components.first != "json", components.first != "devtools" else { return nil }
                url.host = host
                url.scheme = url.scheme?.lowercased()
                if url.path.isEmpty { url.path = "/" }
                guard let address = url.url?.absoluteString else { return nil }
                return .web(address)
            case "file":
                guard let url = url.url, let local = LinkTargets.filePath(url) else { return nil }
                path = local
            default: return nil
            }
        }
        guard !path.hasPrefix("//"), !path.contains(":"), !path.contains("\\"),
              ["html", "htm"].contains((path as NSString).pathExtension.lowercased()) else { return nil }
        return .html(path)
    }

    /// Resolve relative filenames in the chat's folder, never in HQ's own process working directory.
    private func resolved(in folder: String?) -> Self? {
        guard case .html(let path) = self else { return self }
        let absolute = ChangedFiles.resolve(path, in: folder)
        guard absolute.hasPrefix("/") || absolute.hasPrefix("~/"), FileLinks.path(inCode: absolute) != nil else { return nil }
        return .html(absolute)
    }

    private static let ignored: Set<String> = [
        "read_file", "list_files", "search_files", "web_search", "web_extract", "session_search", "session_search_recall",
        "drive_preview", "annotate_preview", "gui_tour", "browser_vault"
    ]

    // A URL by itself (including a structured `url` in an arbitrary tool result) is not evidence of a preview.
    // Be conservative about shell launches; opaque execute_code output cannot establish what was run.
    private static let serverCommand = try! NSRegularExpression(pattern:
        #"(?m)(?:^|&&|;)[ \t]*(?:exec[ \t]+)?(?:(?:npm|pnpm|yarn|bun)[ \t]+(?:run[ \t]+)?(?:dev|start|serve|preview)\b|(?:npx[ \t]+)?(?:vite|next[ \t]+dev|http-server|serve|uvicorn|flask[ \t]+run)\b|python(?:3(?:\.\d+)?)?[ \t]+-m[ \t]+(?:http\.server|uvicorn|flask)\b)"#)
    private static let serverAnnouncement = try! NSRegularExpression(pattern:
        #"(?i)^\s*(?:[➜>*-]\s*)?(?:local\s*:|(?:server\s+|uvicorn\s+)?(?:listening|running|serving|available|started|ready)\s+(?:on|at)\s*:?)\s*(https?://[^\s<>"'`\x00-\x1f]+)"#)

    private static func canAnnounceServer(tool: String, args: [String: JSONValue]) -> Bool {
        if ["process", "process_manage"].contains(tool) {
            // A polling result may be the first time a background server announces its address.
            return ["poll", "log", "wait"].contains(args["action"]?.string ?? "")
        }
        guard tool == "terminal", let command = args["command"]?.string, command.utf8.count <= 8192,
              !command.contains("<<") else { return false }
        // Ignore quoted documentation, comments and escaped separators. This is deliberately not a shell parser:
        // ambiguous/opaque launches can still be opened explicitly with desktop_preview.
        var executable = ""
        var quote: Character?
        var escaped = false
        var comment = false
        for character in command {
            if comment {
                if character.isNewline { comment = false; executable.append("\n") }
            } else if escaped {
                executable.append(" "); escaped = false
            } else if character == "\\", quote != "'" {
                escaped = true; executable.append(" ")
            } else if let current = quote {
                if character == current { quote = nil }
                executable.append(" ")
            } else if character == "'" || character == "\"" {
                quote = character; executable.append(" ")
            } else if character == "#" {
                comment = true
            } else {
                executable.append(character)
            }
        }
        guard quote == nil, !escaped else { return false }
        return serverCommand.firstMatch(in: executable, range: NSRange(executable.startIndex..., in: executable)) != nil
    }

    static func discover(tool: String, args: [String: JSONValue], result: [String: JSONValue],
                         output: String?, summary: String?, diff: String?) -> [Self] {
        guard !ignored.contains(tool), tool != "desktop_preview" || args["action"]?.string == "open" else { return [] }
        var found = [Self]()
        func add(_ raw: String?) {
            guard let raw, let candidate = parse(raw), !found.contains(candidate) else { return }
            found.append(candidate)
            if found.count > limit { found.removeFirst() }
        }
        // Only tools with destination semantics may supply structured links. A `url` in diagnostics is just data.
        let namedTarget = ChangedFiles.isEditTool(tool) || tool == "desktop_preview" || tool == "browser_navigate"
        for object in namedTarget ? [args, result] : (tool == "dev_server" ? [result] : []) {
            for key in ["url", "preview", "target", "path", "file_path", "file", "filepath", "target_file"] {
                add(object[key]?.string)
            }
        }
        if found.isEmpty, ChangedFiles.isEditTool(tool), let diff {
            add(ChangedFiles.path(args: [:], diff: diff))
        }
        // Match only the address a server announces, not other links printed alongside it, nor a generated summary.
        if canAnnounceServer(tool: tool, args: args), let output, output.utf8.count <= 8192 {
            let text = output.contains("\u{1B}") ? BackgroundProcess.cleanOutput(output) : output
            for line in text.split(whereSeparator: \.isNewline) {
                let line = String(line)
                guard let match = serverAnnouncement.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                      let range = Range(match.range(at: 1), in: line) else { continue }
                var address = line[range]
                while let last = address.last, ".,;)}>".contains(last) { address.removeLast() }
                add(String(address))
            }
        }
        return found
    }

    /// Most recent first. A short recent window keeps both a cache replacement and a long live turn bounded.
    static func recent(in messages: [ChatMessage], folder: String?,
                       detail: (String, String) -> ToolDetail?) -> [Self] {
        var items = [Self]()
        for message in messages.suffix(64).reversed() where message.role == .assistant {
            for case .tool(let call) in message.parts.reversed() where call.state == .done && call.outputRisk == nil {
                guard let output = detail(message.id, call.id), !output.failed else { continue }
                for hint in output.previewSuggestions.reversed() {
                    guard let item = hint.resolved(in: folder), !items.contains(item) else { continue }
                    items.append(item)
                    if items.count == limit { return items }
                }
            }
        }
        return items
    }
}

/// Hiding a link leaves tabs and servers untouched. Only opaque fingerprints of the chat and exact target are saved.
struct PreviewSuggestionDismissals {
    private let defaults: UserDefaults
    private let key = "chat.previewSuggestions.dismissed.v1"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func id(_ item: PreviewSuggestion, in scope: String) -> String {
        Data(SHA256.hash(data: Data("\(scope)\u{0}\(item.target)".utf8))).base64EncodedString()
    }

    func dismiss(_ item: PreviewSuggestion, in scope: String) {
        var ids = defaults.stringArray(forKey: key) ?? []
        let fingerprint = id(item, in: scope)
        guard !ids.contains(fingerprint) else { return }
        ids.append(fingerprint)
        defaults.set(Array(ids.suffix(256)), forKey: key)
    }

    func visible(_ items: [PreviewSuggestion], in scope: String) -> [PreviewSuggestion] {
        guard let ids = defaults.stringArray(forKey: key), !ids.isEmpty else { return items }
        return items.filter { !ids.contains(id($0, in: scope)) }
    }
}
