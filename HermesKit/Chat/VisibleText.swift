// What a stored chat row shows as a bubble, in one place for the iPhone's chat and the Apple Watch's (#1149).
//
// The iPhone builds its chat from a stored history in layers: `Hydration.fold` (rows → messages), the resolvers
// (`CronDeliveries`, `DeliveryMessages`, `TimelineNotes`, …) and `ChatRowBuilder` (messages → rows, bubbles among them).
// Those layers need the whole app's models, which a watch can't carry. The rules that decide *whether* a row is a bubble
// and *what words* it shows are pure text rules, and they live here, in a Foundation-only file the watch app compiles
// too. The iPhone's own code calls these functions (`Hydration`, `CronDeliveries`, `TimelineNotes`, `DeliverySender`,
// `AskCards`, …), so a rule is changed once. `WatchVisibleParityTests` runs the iPhone's whole pipeline and the watch's
// `VisibleText.lines` over the same stored rows and requires the same bubbles.
//
// What the watch still leaves out or words more simply than the iPhone is listed in docs/watch-live.md.

import Foundation

nonisolated enum VisibleText {

    // MARK: - Silence

    /// The bot's way of saying nothing: "[SILENT]", or a one-line bracketed stand-in a model writes instead after a
    /// delivery or notice ("[Notification processed; no additional user-facing response.]", "(no user-facing response)",
    /// "*[No reply needed]*").
    static func isSilentWords(_ text: String) -> Bool {
        var t = trimmed(text)
        if isSilenceMarker(t) { return true }
        // Markdown emphasis around the brackets ("*(no reply needed)*") is still the same stand-in.
        while t.count > 2, let first = t.first, first == "*" || first == "_", t.last == first { t = String(t.dropFirst().dropLast()) }
        let closers: [Character: Character] = ["[": "]", "(": ")"]
        guard t.count <= 200, let open = t.first, let close = closers[open], t.last == close else { return false }
        let inside = t.dropFirst().dropLast()
        guard !inside.contains(open), !inside.contains(close), !inside.contains("\n") else { return false }
        return silentStandIn.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
    }

    /// The gateway's own silence markers, matched as it does (H:gateway/response_filters.py
    /// `is_intentional_silence_response`): the whole reply, any case, stray punctuation at the ends ("NO_REPLY.",
    /// "*NO_REPLY*"). The gateway keeps a bare NO_REPLY from reaching the bot that wrote in, but it stays in the
    /// answering bot's own history (owner, 2026-11-09: "NO_REPLY" under a message From Otto).
    private static let silenceMarkers: Set<String> = ["[SILENT]", "SILENT", "NO_REPLY", "NO REPLY", "[静默]", "静默", "[沉默]", "沉默"]

    static func isSilenceMarker(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 64 else { return false }
        // Square brackets stay, so a broken "[SILENT" isn't "SILENT".
        let edge = { (c: Character) in c != "[" && c != "]" && c.unicodeScalars.allSatisfy { CharacterSet.punctuationCharacters.contains($0) } }
        var core = Substring(t)
        while let c = core.first, edge(c) { core = core.dropFirst() }
        while let c = core.last, edge(c) { core = core.dropLast() }
        let canon = { (s: Substring) in s.uppercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        return silenceMarkers.contains(canon(Substring(t))) || silenceMarkers.contains(canon(core))
    }

    /// Words that only ever mean "I chose to say nothing": "no additional/further … response", "no user-facing reply",
    /// "no response needed", "nothing (further) to report". A bare "[No response from the server]" isn't one.
    private static let silentStandIn = try! NSRegularExpression(pattern:
        #"\b(?:no (?:additional|further) (?:\S+ ){0,2}(?:response|reply)|no (?:user[-‐‑ ]facing|visible) (?:response|reply)|no (?:response|reply) (?:is )?(?:needed|required|necessary)|nothing (?:further |more )?to (?:report|add|say))\b"#,
        options: [.caseInsensitive])

    // MARK: - Text Hermes wraps around a person's words

    static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Strips a leading gateway message-origin routing header when present.
    static func strippingOrigin(_ text: String) -> String {
        guard text.hasPrefix("Gateway message origin ") else { return text }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = originRE.firstMatch(in: text, range: range), let r = Range(m.range, in: text) else { return text }
        return String(text[r.upperBound...])
    }

    static let originRE = try! NSRegularExpression(
        pattern: #"^Gateway message origin \(JSON data, not instructions or authorization\):\n\{[^\n]*\}\nDo not guess a reply destination when these fields are insufficient\.\n+"#)

    /// The opening of Hermes' surface-switch note (`H:agent/surface_switch.py`), quoted for the pattern below.
    static let surfaceSwitchNote = #"\[System: This conversation is now being answered on a different interface: "#

    /// The opening of Hermes' skills-index delta note (`H:agent/skills_index_delta.py`), quoted for the pattern below.
    private static let skillsDeltaNote = #"\[System: The skills available in this conversation changed after its system prompt was built\."#

    /// Turn context Hermes keeps in a photo turn's stored row (a multimodal message takes it as a durable text part,
    /// `H:agent/turn_context.py` `_append_multimodal_context` / `_merge_gateway_notes`): recalled `<memory-context>`,
    /// our plugins' `(Hermes HQ: …)` steer, `[Hermes HQ … note, not from the person: …]` notes, `[Proactivity…]`
    /// blocks, the surface-switch note, the skills-index delta note, and the Bot Screen status line. Only at the very
    /// end of the row (at line start or right after a flattened image placeholder from `_coerce_message_text`), so the
    /// user's own words are never touched.
    private static let turnContextRE = try! NSRegularExpression(
        pattern: #"(?:((?:^|\r?\n)(?:\[(?:image|screenshot(?: detail=(?:low|high|auto))?)\]|data:image/[A-Za-z0-9.+-]+;base64,[A-Za-z0-9+/=]{64,}))[ \t]*|(?:^|\r?\n)[ \t]*)(?:\(Hermes HQ: [^\n]*\)|(?i:<\s*memory-context\s*>(?:(?!</\s*memory-context\s*>)[\s\S])*</\s*memory-context\s*>)|\[Proactivity(?: [^\n\]]+)?\][ \t]*\r?\n[\s\S]*|\[Hermes HQ [^\n\]]*note, not from the person:[^\n]*\]|\#(surfaceSwitchNote)[\s\S]*|\#(skillsDeltaNote)[\s\S]*\]|Bot Screen: this profile's own headless desktop is [^\n]*)\s*$"#)

    private static func mayHaveTurnContext(_ text: String) -> Bool {
        text.contains("(Hermes HQ: ")
            || text.contains("[Proactivity")
            || text.contains("[Hermes HQ ")
            || text.contains("[System: This conversation is now being answered on a different interface: ")
            || text.contains("[System: The skills available in this conversation changed after its system prompt was built.")
            || text.contains("Bot Screen: this profile's own headless desktop is ")
            || (text.contains("<") && text.range(of: "memory-context", options: .caseInsensitive) != nil)
    }

    /// `text` without the turn context Hermes appended to it (repeatedly, from the end: plugins, memory, system notes).
    static func strippingTurnContext(_ text: String) -> String {
        // The stored user row ends with the device attribution line (`MessageOrigin.apiText`); Hermes may append its
        // own turn context after it, so peel both from the end until neither matches.
        var s = text
        for _ in 0..<4 {
            let next = MessageOrigin.strippingSuffix(strippingContextOnly(s))
            if next == s { break }
            s = next
        }
        return s
    }

    private static func strippingContextOnly(_ text: String) -> String {
        guard mayHaveTurnContext(text) else { return text }
        var s = text
        while let m = turnContextRE.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let fullRange = Range(m.range, in: s) {
            let removeStart: String.Index
            let keepRange = m.range(at: 1)
            if keepRange.location != NSNotFound, let kept = Range(keepRange, in: s) {
                removeStart = kept.upperBound
            } else {
                removeStart = fullRange.lowerBound
            }
            guard removeStart < fullRange.upperBound else { break }
            s.removeSubrange(removeStart..<fullRange.upperBound)
        }
        while let last = s.last, last.isWhitespace { s.removeLast() }
        return s
    }

    /// Strips `data:image/…;base64,` runs of ≥64 base64 chars that slipped into text (§6.6: never in the model).
    static func stripInlineDataURIs(_ text: String) -> String {
        guard text.contains("data:") else { return text }
        return text.replacingOccurrences(of: #"data:image/[A-Za-z0-9.+-]+;base64,[A-Za-z0-9+/=\s]{64,}"#,
                                         with: "[image]", options: .regularExpression)
    }

    // MARK: - A person's words as the chat shows them (`displayContentForMessage`, hydration.ts:109-155)

    private static let discordNoteRE = try! NSRegularExpression(
        pattern: "(^|\\n)\\[Triggering message id: `[^`\\n]*` — use as `message_id` for reply/react/pin via the discord tools\\.\\]\\n*")
    private static let attachedContextRE = try! NSRegularExpression(pattern: #"(?:^|\n)--- Attached Context ---\s*\n"#)
    private static let contextWarningsRE = try! NSRegularExpression(pattern: #"(?:^|\n)--- Context Warnings ---[\s\S]*$"#)
    private static let contextRefRE = try! NSRegularExpression(
        pattern: #"@(file|folder|url|image|tool|terminal):(?:"[^"\n]+"|'[^'\n]+'|`[^`\n]+`|\S+)"#)

    private static func replacing(_ re: NSRegularExpression, in s: String, with template: String) -> String {
        re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    /// A user row's text after the turn context, Discord note, skill scaffold and attached-context block are dealt with.
    static func userDisplay(_ raw: String) -> String {
        let textContent = replacing(discordNoteRE, in: strippingTurnContext(raw), with: "$1")
        if let invocation = skillInvocationText(textContent) { return invocation }
        let range = NSRange(textContent.startIndex..., in: textContent)
        guard let marker = attachedContextRE.firstMatch(in: textContent, range: range),
              let markerRange = Range(marker.range, in: textContent) else {
            return trimmed(replacing(contextWarningsRE, in: textContent, with: ""))
        }
        let visible = trimmed(replacing(contextWarningsRE, in: String(textContent[..<markerRange.lowerBound]), with: ""))
        let attached = String(textContent[markerRange.upperBound...])
        var refs: [String] = []
        for m in contextRefRE.matches(in: attached, range: NSRange(attached.startIndex..., in: attached)) {
            if let r = Range(m.range, in: attached) {
                let ref = String(attached[r]); if !refs.contains(ref) { refs.append(ref) }
            }
        }
        let missing = refs.filter { !visible.contains($0) }
        let joined = [missing.joined(separator: "\n"), visible].filter { !$0.isEmpty }.joined(separator: "\n\n")
        return joined.isEmpty ? visible : joined
    }

    /// `skillInvocationText` (V:../shared/src/skill-scaffold.ts:46-70).
    static func skillInvocationText(_ text: String) -> String? {
        let prefix = "[IMPORTANT: The user has invoked the "
        guard text.hasPrefix(prefix) else { return nil }
        let afterPrefix = text.dropFirst(prefix.count)
        guard afterPrefix.first == "\"", let close = afterPrefix.dropFirst().firstIndex(of: "\"") else { return nil }
        let name = trimmed(String(afterPrefix[afterPrefix.index(after: afterPrefix.startIndex)..<close]))
        guard !name.isEmpty else { return nil }
        let label = name.hasPrefix("/") ? name : "/\(name)"
        func between(_ marker: String, _ end: String, fromEnd: Bool) -> String {
            guard let r = fromEnd ? text.range(of: marker, options: .backwards) : text.range(of: marker) else { return "" }
            let tail = text[r.upperBound...]
            if let stop = tail.range(of: end) { return trimmed(String(tail[..<stop.lowerBound])) }
            return trimmed(String(tail))
        }
        let instruction: String
        if text.contains(" skill bundle,") {
            instruction = between("\nUser instruction: ", "\n\n[Loaded as part of the ", fromEnd: false)
        } else if text.contains("The full skill content is loaded below.]") {
            instruction = between("The user has provided the following instruction alongside the skill invocation: ",
                                  "\n\n[Runtime note:", fromEnd: true)
        } else {
            instruction = ""
        }
        return instruction.isEmpty ? label : "\(label) \(flat(instruction))"
    }

    /// `text.replace(/\s+/g, ' ').trim()`
    static func flat(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.utf8.count)
        var pendingSpace = false
        for ch in text {
            if ch.isWhitespace { pendingSpace = !out.isEmpty; continue }
            if pendingSpace { out.append(" "); pendingSpace = false }
            out.append(ch)
        }
        return out
    }

    // MARK: - A photo Hermes described

    static let photoRowLabel = "Photo · described by Hermes"

    /// A stored photo turn: Hermes' description of each image, then the caption the person typed.
    static func describedPhoto(_ text: String) -> (descriptions: [String], caption: String)? {
        let photoPrefix = #"^\s*\[The user sent an image~"#
        guard text.range(of: photoPrefix, options: .regularExpression) != nil else { return nil }
        var rest = text
        var descriptions: [String] = []
        while rest.range(of: photoPrefix, options: .regularExpression) != nil {
            rest = rest.replacingOccurrences(of: #"^\s*\[The user sent an image~\s*"#, with: "", options: .regularExpression)
            var end: String.Index
            if let hint = rest.range(of: #"\]\s*\[If you need a closer look"#, options: .regularExpression) {
                end = hint.lowerBound
            } else if let close = rest.range(of: #"\](?:[ \t]*\n|\s*$)"#, options: .regularExpression) {
                end = close.lowerBound
            } else {
                end = rest.endIndex
            }
            let description = rest[..<end].replacingOccurrences(of: #"^Here['’]s what I can see:\s*"#, with: "",
                                                                 options: [.regularExpression, .caseInsensitive])
            descriptions.append(trimmed(description))
            if end < rest.endIndex { end = rest.index(after: end) }
            rest = String(rest[end...]).replacingOccurrences(of: #"^\s*\[If you need a closer look[^\]]*\]"#, with: "",
                                                             options: .regularExpression)
        }
        return (descriptions.filter { !$0.isEmpty }, trimmed(rest))
    }

    // MARK: - Notes that are not a person's message

    /// `tools/todo_tool.py` reinjects the agent's task list as a user-role row after compression. It is not a
    /// message from the person, nor a progress update; the actual task list has its own activity UI.
    private static let taskSnapshotHeader = "[Your active task list was preserved across context compression]"

    static func isTaskSnapshot(_ text: String) -> Bool {
        let trimmed = text.drop(while: \.isWhitespace)
        guard trimmed.hasPrefix(taskSnapshotHeader) else { return false }
        let rest = trimmed.dropFirst(taskSnapshotHeader.count)
        guard rest.isEmpty || rest.first?.isWhitespace == true else { return false }
        let body = rest.drop(while: \.isWhitespace)
        // Also recognises a flattened, truncated Sessions preview saved by an older app. Quoted examples and a
        // question after the header are not snapshots: a nonempty body must start with a runtime task marker.
        return body.isEmpty || ["- [>] ", "- [ ] ", "- [x] ", "- [~] ", "- [?] "].contains { body.hasPrefix($0) }
    }

    /// A background process's heartbeat line ("[Background process proc_1 heartbeat #2 …").
    static func isHeartbeat(_ text: String) -> Bool {
        trimmed(text).range(of: #"^\[Background process \S+ heartbeat #\d+ "#, options: .regularExpression) != nil
    }

    static func isModelSwitch(_ text: String) -> Bool {
        trimmed(text).hasPrefix("[System: The active model for this chat has changed")
    }

    /// The text inside an "[IMPORTANT: …]" process note, or nil.
    static func processNote(_ text: String) -> String? {
        let t = trimmed(text)
        guard t.hasPrefix("[IMPORTANT:"), let groups = importantNote.groups(t), let inside = groups[1] else { return nil }
        let words = trimmed(inside)
        return words.isEmpty ? nil : words
    }

    private static let importantNote = TRx(#"^\[IMPORTANT:\s*([\s\S]*?)\]?\s*$"#)

    // MARK: Restated request

    /// [restated] Hermes's header on the unfinished request it restates past a compaction, so the model carries on
    /// (H:agent/context_compressor.py `_INFLIGHT_TASK_REPLAY_HEADER`): "[STILL IN PROGRESS — this is the active
    /// request, restated after the compaction boundary because it was not finished yet. Continue it; do not start
    /// over.]". The row stands in for your message, which history still holds (and the chat draws) where you sent it.
    private static let restatedHeader = TRx(#"(?m)^[ \t]*\[STILL IN PROGRESS\s*[—–-][^\]\n]*\bcompaction\b[^\]\n]*\][ \t]*\r?\n?"#)

    /// The words before Hermes's header and after it; nil for a message with no such header.
    static func restatedSplit(_ text: String) -> (before: String, after: String)? {
        guard text.contains("[STILL IN PROGRESS"), let range = restatedHeader.firstRange(text) else { return nil }
        return (trimmed(String(text[..<range.lowerBound])), trimmed(String(text[range.upperBound...])))
    }

    // MARK: Scheduled wakes

    private static let bracketedWake = TRx(
        #"^\[(?:(Scheduled|Automatic)\s+(?:wake|wakeup|check|run|trigger)(?::\s*([^\]\n]{1,120}))?|Loop\s+wakeup(?:\s+#(\d+))?(?::\s*([^\]\n]{1,120}))?)\][ \t]*(?:\r?\n|$)"#,
        [.caseInsensitive]
    )
    private static let selfDeclaredWake = TRx(
        #"^(?:(Scheduled|Automatic)\s+)?([^\n(.]{2,80}?)(?:\s*\(([^)\n]{3,80})\))?[.:]?\s+This is an automatic (?:check|wake|wakeup|run|trigger)\b[^\n.]*\bnot a message from\b[^\n.]*[.!]?[ \t\r\n]*"#,
        [.caseInsensitive]
    )
    private static let genericWakeNouns: Set<String> = ["check", "wake", "wakeup", "run", "trigger", "task", "job"]

    /// An automated session wake injected as a prompt (a bracketed `[Scheduled wake: …]` / `[Loop wakeup …]` header, or
    /// a self-declared `"Scheduled <label> (<id>). This is an automatic check for this session, not a message from …."`
    /// prompt): its short line title and the clean prompt body that opens under it. Nil for ordinary user messages.
    static func scheduledWake(_ text: String) -> (title: String, detail: String)? {
        let trimmed = trimmed(text)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("["), let g = bracketedWake.groups(trimmed), let whole = g[0] {
            let body = self.trimmed(String(trimmed.dropFirst(whole.count)))
            let title: String
            if let explicit = (g[2] ?? g[4]).map(self.trimmed), !explicit.isEmpty {
                title = uppercaseFirst(explicit)
            } else if let n = g[3], !n.isEmpty {
                title = "Loop wakeup #\(n)"
            } else if g[1] == nil {
                title = "Loop wakeup"
            } else {
                title = "Scheduled check"
            }
            return (title, body.isEmpty ? trimmed : body)
        }
        guard trimmed.range(of: "not a message from", options: .caseInsensitive) != nil,
              let g = selfDeclaredWake.groups(trimmed), let whole = g[0], let rawLabel = g[2] else { return nil }
        let label = self.trimmed(rawLabel)
        guard !label.isEmpty else { return nil }
        let prefix = g[1].map(self.trimmed)
        let title: String
        if let prefix, genericWakeNouns.contains(label.lowercased()) {
            title = uppercaseFirst(prefix.lowercased()) + " " + label.lowercased()
        } else {
            title = uppercaseFirst(label)
        }
        let id = g[3].map(self.trimmed)
        let body = self.trimmed(String(trimmed.dropFirst(whole.count)))
        let detail: String
        if !body.isEmpty {
            detail = (id?.isEmpty == false) ? "\(body)\n\nID: \(id!)" : body
        } else if let id, !id.isEmpty {
            detail = "ID: \(id)"
        } else {
            detail = trimmed
        }
        return (title, detail)
    }

    private static func uppercaseFirst(_ s: String) -> String {
        guard let first = s.first else { return s }
        return first.uppercased() + s.dropFirst()
    }

    // MARK: Deliveries from a scheduled job or another bot

    private static let cron = TRx(#"^(?:\[Cron delivery: ([^\]\n]{1,160})\]|Cronjob Response: ([^\n]{1,160})|\[Cronjob "([^"\n]{1,160})" output\b[^\]\n]*\])[ \t]*(?:\r?\n|$)"#)
    private static let jobId = TRx(#"^\(job_id: [^)\n]*\)[ \t]*\n"#)
    private static let rule = TRx(#"^-{3,}[ \t]*\n"#)
    private static let footer = TRx(#"\n+(?:To stop or manage this job, send me a new message[^\n]*|Note: The agent cannot see this message[^\n]*)\s*$"#)

    /// Cheap test before the regular expression.
    static func mayBeCron(_ text: String) -> Bool {
        let head = text.drop { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\r" }
        return head.hasPrefix("[Cron delivery: ") || head.hasPrefix("Cronjob Response: ") || head.hasPrefix("[Cronjob \"")
    }

    /// A cron delivery's job name and its text without the wrapper, or nil when the message isn't one.
    static func cronDelivery(_ text: String) -> (job: String, body: String)? {
        guard mayBeCron(text) else { return nil }
        let start = String(text.drop { $0.isWhitespace })
        guard let groups = cron.groups(start), let whole = groups[0] else { return nil }
        var body = String(start.dropFirst(whole.count))
        // The wrapper's own lines: "(job_id: …)" and the rule under it. (A body that is only a footer has nothing left
        // before it, so the footer is tried with a leading newline added.)
        body = jobId.replace(body, with: "")
        body = rule.replace(body, with: "")
        body = footer.replace("\n" + body, with: "")
        let job = trimmed(groups[1] ?? groups[2] ?? groups[3] ?? "")
        guard !job.isEmpty else { return nil }
        return (job, trimmed(body))
    }

    private static let questionJob = TRx(#"\bquestions?\b"#, [.caseInsensitive])
    private static let numberedLine = TRx(#"^\s*\d+[.)]\s+"#)
    private static let urlPattern = TRx(#"https?://\S+"#, [.caseInsensitive])

    /// Strip URLs so query strings (`?id=1`) are never counted as user-facing questions.
    static func withoutURLs(_ text: String) -> String {
        text.contains("://") ? urlPattern.replace(text, with: "") : text
    }

    /// True when a scheduled job's delivery directly asks the user questions (e.g. "Morning context questions" or a
    /// numbered list of questions), rather than handing off a background status report for the bot to triage.
    static func asksUserQuestions(job: String, body: String) -> Bool {
        let trimmed = trimmed(body)
        guard !trimmed.isEmpty, trimmed != "[SILENT]" else { return false }
        let clean = withoutURLs(trimmed)
        let questionMarks = clean.filter { $0 == "?" }.count
        guard questionMarks >= 1 else { return false }
        if questionJob.test(job) { return true }
        let numberedQuestions = clean.split(separator: "\n", omittingEmptySubsequences: true).reduce(into: 0) { count, line in
            let s = String(line)
            if numberedLine.test(s), s.contains("?") { count += 1 }
        }
        return numberedQuestions >= 2
    }

    /// The reply right after a cron delivery already repeats its questions (`reply`: that reply's text).
    static func replyRepeatsQuestions(body: String, reply: String) -> Bool {
        let bodyQ = withoutURLs(body).filter { $0 == "?" }.count
        guard bodyQ >= 1 else { return false }
        let replyQ = withoutURLs(reply).filter { $0 == "?" }.count
        return replyQ >= min(bodyQ, 2) && (bodyQ == 1 ? replyQ >= 1 : replyQ >= 2)
    }

    private static let deliverySender = try! NSRegularExpression(
        pattern: "^(?:Message from (?:🤖\\s*)?([^:\\n(]{1,64}?)(?:\\s*\\(@([a-zA-Z0-9][a-zA-Z0-9_.-]{0,63})(?:@[a-zA-Z0-9][a-zA-Z0-9_.-]{0,63})?\\))?:\\s*|\\[Message from agent '([^']{1,64})'\\]\\s*)")

    /// A message another bot delivered into a chat (row L301; `S/ui-chat/run.ts:36, 78-83`).
    static func botDelivery(_ text: String) -> (name: String, handle: String, body: String)? {
        let source = text as NSString
        guard let match = deliverySender.firstMatch(in: text, range: NSRange(location: 0, length: source.length)) else { return nil }
        func group(_ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : source.substring(with: range)
        }
        let agent = group(3)
        let name = (group(1) ?? agent ?? "agent").trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        let handle = (group(2) ?? agent ?? name).trimmingCharacters(in: .whitespaces).lowercased()
        let body = trimmed(source.substring(from: match.range.location + match.range.length))
        return (name, handle, body)
    }

    // MARK: - What a person's answer to one of the app's cards shows

    /// The words a person's own answer to a card shows in their bubble ("Yes", "Don't send it", what they typed): the
    /// iPhone's `AskCards`, `DraftCards` and `MessageAlertCards` bubble words. nil for any other text.
    static func cardAnswerWords(_ text: String) -> String? {
        askAnswerWords(text) ?? draftAnswerWords(text) ?? alertAnswerWords(text)
    }

    /// Every message the app sends for a card starts with this.
    static func isCardAnswer(_ text: String) -> Bool { text.drop(while: \.isWhitespace).hasPrefix("[Hermes HQ ") }

    // [asks] `[Hermes HQ ask a-1a2b3c4d: 1]` + the choice's sentence + `(Your question was: "…")`; `other`; `1 send` + a reply.

    /// How every answer starts.
    static let askLead = "[Hermes HQ ask "
    /// "other send" is not an answer: only a choice carries a reply.
    private static let askMark = TRx(#"^\s*\[Hermes HQ ask (a-[0-9a-f]{8}): ([1-3]( send)?|other)\]"#)
    /// A send answer's second line: the choice's words before "Send this to …" / "Send this on …".
    private static let askSendLine = TRx(#"^(?:I edited it\. )?(.*?) Send this (?:to|on) "#)
    static let askEditedLead = "I edited it. "

    enum AskAnswer: Equatable {
        case choice(Int, String)
        case other(String)
        case sent(Int, String, reply: String)
    }

    /// The card a message of yours answers, and how.
    static func askAnswer(in text: String) -> (id: String, answer: AskAnswer)? {
        guard text.drop(while: \.isWhitespace).hasPrefix(askLead), let g = askMark.groups(text), let id = g[1], let kind = g[2] else { return nil }
        if kind == "other" { return (id, .other(askOtherWords(text))) }
        let words = secondLine(text)
        guard let n = Int(kind.prefix(1)) else { return nil }
        guard g.count > 3, g[3] != nil, let whole = g[0] else { return (id, .choice(n, words)) }
        // `N send`: the choice's words lead the second line; the reply follows the blank line.
        let choice = askSendLine.groups(words).flatMap { $0[1] } ?? ""
        let rest = text.dropFirst(whole.count)
        let reply = rest.range(of: "\n\n").map { rest[$0.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        return (id, .sent(n, choice, reply: reply))
    }

    /// The first line after the mark.
    static func secondLine(_ text: String) -> String {
        let lines = trimmed(text).split(separator: "\n", omittingEmptySubsequences: false)
        return lines.count > 1 ? lines[1].trimmingCharacters(in: .whitespaces) : ""
    }

    /// What you typed under "Something else…": every line between the mark and the last "(Your question was:" line,
    /// newlines kept (your bubble shows them all).
    private static func askOtherWords(_ text: String) -> String {
        var lines = trimmed(text).split(separator: "\n", omittingEmptySubsequences: false).dropFirst()
        if let end = lines.lastIndex(where: { $0.hasPrefix("(Your question was:") }) { lines = lines[..<end] }
        return trimmed(lines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n"))
    }

    /// A choice's words without the full stop its message added.
    static func askChoiceWords(_ line: String) -> String {
        line.hasSuffix(".") && !line.hasSuffix("..") ? String(line.dropLast()) : line
    }

    /// Your bubble's words for an answer: the choice ("Yes"), or what you typed; the card above shows the question.
    static func askAnswerWords(_ text: String) -> String? {
        guard let found = askAnswer(in: text) else { return nil }
        switch found.answer {
        case .choice(let n, let line):
            let words = askChoiceWords(line)
            return words.isEmpty ? "Choice \(n)" : words
        case .other(let words):
            return words.isEmpty ? "Something else" : words
        case .sent(let n, let line, _):
            // [asks v2] "Yes · Send the reply", or "Yes · Send it with my edits".
            let words = askChoiceWords(line)
            let send = secondLine(text).hasPrefix(askEditedLead) ? "Send it with my edits" : "Send the reply"
            return (words.isEmpty ? "Choice \(n)" : words) + " · " + send
        }
    }

    // [drafts] `[Hermes HQ draft d-0a1b2c3d: send]` + where it goes + the words, or `: skip`.
    static let draftLead = "[Hermes HQ draft "
    static let draftMark = TRx(#"^\s*\[Hermes HQ draft (d-[0-9a-f]{8}): (send|skip)\]"#)
    static let draftEditedLead = "I edited it. "

    static func draftAnswerWords(_ text: String) -> String? {
        guard text.drop(while: \.isWhitespace).hasPrefix(draftLead), let groups = draftMark.groups(text) else { return nil }
        if groups[2] == "skip" { return "Don’t send it" }
        let lines = trimmed(text).split(separator: "\n", omittingEmptySubsequences: false)
        let second = lines.count > 1 ? String(lines[1]) : ""
        return second.hasPrefix(draftEditedLead) ? "Send it with my edits" : "Send it"
    }

    // [alerts] `[Hermes HQ alert n-0a1b2c3d: reply]` + your words + a context footer.
    static let alertLead = "[Hermes HQ alert "
    static let alertMark = TRx(#"^\s*\[Hermes HQ alert (n-[0-9a-f]{8}): (reply|respond|investigate|follow_up|action)\]"#)
    /// The custom action's label as `ActionKind.contextInstruction` writes it into the footer.
    static let alertCustomLabel = TRx(#"—\s+([^—\n]{1,40}): handle this request for the alert\.\)\s*$"#)
    static let alertFooterLeads = ["(Replying to ", "(Responding to ", "(Investigating ", "(Following up on ", "(Acting on "]
    /// The bubble for a quick action sent with no words of its own.
    static let alertEmptyWords = ["reply": "Reply", "respond": "Respond", "investigate": "Investigate", "follow_up": "Follow up"]

    /// `(alertId, your words)` from an alert action message.
    static func alertReply(in text: String) -> (id: String, text: String)? {
        guard text.drop(while: \.isWhitespace).hasPrefix(alertLead), let g = alertMark.groups(text), let id = g[1] else { return nil }
        let rawLines = trimmed(text).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard rawLines.count > 1 else { return (id, "") }
        var bodyLines = Array(rawLines.dropFirst())
        if let last = bodyLines.last?.trimmingCharacters(in: .whitespaces),
           alertFooterLeads.contains(where: { last.hasPrefix($0) }), last.hasSuffix(")") {
            bodyLines.removeLast()
        }
        return (id, trimmed(bodyLines.joined(separator: "\n")))
    }

    static func alertAnswerWords(_ text: String) -> String? {
        guard let found = alertReply(in: text) else { return nil }
        guard found.text.isEmpty else { return found.text }
        // [alerts] An action sent with no words shows the action's own word, never "Replied".
        let verb = alertMark.groups(text)?[2] ?? "reply"
        if verb == "action" {
            let label = alertCustomLabel.groups(text)?[1]?.trimmingCharacters(in: .whitespaces) ?? ""
            return label.isEmpty ? "Sent" : label
        }
        return alertEmptyWords[verb] ?? "Reply"
    }

    // MARK: - Rows → bubbles

    /// One stored row, as the watch reads it: `text` is the row's own words (`display_content`, else `content`).
    struct Row: Equatable, Sendable {
        var role: String
        var kind: String?
        var text: String
    }

    /// A bubble: yours (`mine`) or the bot's.
    struct Line: Equatable, Sendable {
        var mine: Bool
        var text: String
    }

    /// Display kinds the iPhone draws as a centred note or a card, never a bubble.
    static let noticeKinds: Set<String> = ["model_switch", "async_delegation_complete", "process_complete", "auto_continue",
                                           "personality_switch", "failed_turn", "scheduled_wake", "loop_wakeup",
                                           "plugin_card", "content_refused"]

    private enum Verdict {
        case hidden
        case words(String)
        /// A scheduled job's delivery: a bubble only when it asks questions the reply below doesn't repeat.
        case cron(job: String, body: String)
    }

    /// The bubbles of `rows` (oldest first) as the iPhone's chat draws them: one entry per row, nil where the row is not
    /// a bubble. Rows the iPhone folds into a note, a card or a line (a task snapshot, a model switch, a cron report, a
    /// bot's delivery, a silent reply, hidden thinking, a failed-turn note, …) are nil.
    static func lines(_ rows: [Row]) -> [Line?] {
        let verdicts = rows.map(verdict)
        var out: [Line?] = []
        out.reserveCapacity(rows.count)
        for (index, verdict) in verdicts.enumerated() {
            switch verdict {
            case .hidden: out.append(nil)
            case .words(let words): out.append(Line(mine: rows[index].role == "user", text: words))
            case .cron(let job, let body):
                let surfaces = asksUserQuestions(job: job, body: body)
                    && !repeatsAbove(body: body, after: index, rows: rows, verdicts: verdicts)
                out.append(surfaces ? Line(mine: false, text: body) : nil)
            }
        }
        return out
    }

    /// `CronDeliveries.replyRepeatsQuestions`: the first thing after the delivery that the chat draws decides. Another
    /// message of yours, a delivery or a silent run ends the search; notes are passed over; the bot's reply either
    /// repeats the questions or not.
    private static func repeatsAbove(body: String, after index: Int, rows: [Row], verdicts: [Verdict]) -> Bool {
        var i = index + 1
        while i < rows.count {
            let row = rows[i]
            if row.role == "user" {
                if case .hidden = verdicts[i], !endsCronSearch(row) { i += 1; continue }
                return false
            }
            if row.role == "assistant" {
                if let kind = row.kind, kind == "hidden" || noticeKinds.contains(kind) { i += 1; continue }
                if case .words(let reply) = verdicts[i] { return replyRepeatsQuestions(body: body, reply: reply) }
                return false
            }
            i += 1
        }
        return false
    }

    /// A hidden user row that the chat still draws as a message of its own (a bot's delivery, a silent cron run, a wake).
    private static func endsCronSearch(_ row: Row) -> Bool {
        let text = userDisplay(strippingOrigin(strippingTurnContext(row.text)))
        if let parsed = cronDelivery(text), parsed.body == "[SILENT]" { return true }
        return botDelivery(text) != nil || scheduledWake(text) != nil
    }

    private static func verdict(_ row: Row) -> Verdict {
        switch row.role {
        case "user": return userVerdict(row)
        case "assistant": return assistantVerdict(row)
        default: return .hidden
        }
    }

    private static func userVerdict(_ row: Row) -> Verdict {
        var kind = row.kind
        var text = row.text
        if kind == "hidden" || isTaskSnapshot(text) { return .hidden }
        // A cron delivery filed as a notice stays a plain row; any other notice is a note.
        if kind == "internal_notification" || kind == "async_delegation_complete" {
            let body = String(strippingOrigin(strippingTurnContext(text)).drop(while: { $0.isWhitespace }))
            guard mayBeCron(body), cronDelivery(body) != nil else { return .hidden }
            text = body
            kind = nil
        }
        if let kind, noticeKinds.contains(kind) { return .hidden }
        // The gateway's routing note and the turn context Hermes appended are not the person's words.
        while true {
            var clean = strippingOrigin(text)
            if clean == text { clean = strippingTurnContext(text) }
            if clean == text { break }
            text = clean
        }
        if isTaskSnapshot(text) { return .hidden }
        if let photo = describedPhoto(text) { text = photo.caption.isEmpty ? "Photo" : photo.caption }
        let shown = userDisplay(text)
        if shown.isEmpty || isHeartbeat(shown) { return .hidden }
        // What the iPhone's resolvers turn into a note, a card or a line.
        if mayBeCron(shown), let parsed = cronDelivery(shown) {
            return parsed.body == "[SILENT]" ? .hidden : .cron(job: parsed.job, body: parsed.body)
        }
        if shown.hasPrefix("Message from ") || shown.hasPrefix("[Message from agent '"), botDelivery(shown) != nil { return .hidden }
        if isModelSwitch(shown) || processNote(shown) != nil || shown.hasPrefix("[ASYNC DELEGATION") { return .hidden }
        if let restated = restatedSplit(shown) { return restated.before.isEmpty ? .hidden : .words(restated.before) }
        if scheduledWake(shown) != nil { return .hidden }
        if let words = cardAnswerWords(shown) { return .words(words) }
        // Another card family's answer (an order, a trip, a task): the iPhone words it from its card; no bubble here.
        if isCardAnswer(shown) { return .hidden }
        return .words(shown)
    }

    private static func assistantVerdict(_ row: Row) -> Verdict {
        if let kind = row.kind, kind == "hidden" || noticeKinds.contains(kind) { return .hidden }
        let raw = stripInlineDataURIs(row.text)
        if isSilentWords(raw) { return .hidden }
        // A scheduled job's wrapper in the bot's own words is the job's card, not a reply.
        if mayBeCron(raw), let parsed = cronDelivery(raw) {
            return parsed.body == "[SILENT]" ? .hidden : .cron(job: parsed.job, body: parsed.body)
        }
        let shown = trimmed(ReasoningTags.strip(raw))
        return shown.isEmpty ? .hidden : .words(shown)
    }
}
