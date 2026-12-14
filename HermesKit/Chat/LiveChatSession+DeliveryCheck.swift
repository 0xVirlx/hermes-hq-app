// "Delivery unconfirmed" (docs/spec/04-send.md §2.5, docs/spec/3x-sessions.md §9.4): the read-only look in the stored chat
// that clears a mark Hermes already holds, and what Send Again does with it. Never resends by itself.
//
// One rule decides whether a stored row is a send: `SendPoint.admits` (the same one `storedCopy` uses): past the rows the
// chat showed when the send was made, or recent enough when it knew none. Each stored row answers at most one send, the
// oldest send first, so two lost "yes" with one stored row clear one mark, and an earlier "yes" whose answer carried no
// row number is not taken for the proof of a later one.

import Foundation

/// What the stored chat says about one send.
nonisolated enum DeliveryVerdict: Sendable, Equatable {
    case delivered(row: Int?)   // Hermes holds it (row: its stored row id, nil when its copy is already shown)
    case absent                 // the stored chat was read back to the send's point and it is not there
    case unknown                // couldn't tell: no read, or the read never reached the send's point
}

extension LiveChatSession {
    /// Reads of the stored chat at a mark: first page, then pages this size, up to `maxPages` in all.
    nonisolated static let deliveryPageRows = 120
    nonisolated static let deliveryMaxPages = 25
    nonisolated static let reconcileRetries = 2

    // MARK: What is waiting for a stored row

    /// Where a send was made: kept at send time, else the point its kept entry has, else its own time.
    func sendPointOf(_ message: ChatMessage) -> SendPoint {
        if let point = sendPoints[message.id] { return point }
        if let entry = lostSendEntry(message.id) { return SendPoint(row: entry.after, at: entry.at) }
        return SendPoint(row: nil, at: message.timestamp ?? Date())
    }

    private var markedSendIds: [String] {
        messages.filter { $0.role == .user && $0.isLocal && $0.error == Self.unconfirmedMark }.map(\.id)
    }

    private struct Waiting {
        var id: String
        var words: String
        var point: SendPoint
        var marked: Bool
    }

    /// This screen's sends that no stored row has been matched to yet, oldest first: the marked ones, and the earlier
    /// ones with no row number of their own (they may hold the stored rows a marked send's words would also match).
    private func waitingSends(including wanted: Set<String>) -> [Waiting] {
        messages.compactMap { message in
            guard message.role == .user, message.isLocal, message.rowId == nil else { return nil }
            let marked = message.error == Self.unconfirmedMark
            guard marked || wanted.contains(message.id) || (sendPoints[message.id] != nil && message.error == nil) else { return nil }
            let sentText = Self.sentTitles.prompt(forTitle: message.plainText) ?? message.plainText     // [presence]
            return Waiting(id: message.id, words: Hydration.userDisplayKey(sentText), point: sendPointOf(message), marked: marked)
        }
    }

    // MARK: The read

    /// The stored user rows from the newest back to the oldest send point asked for, paged by `next_cursor` /
    /// `next_offset` until a row at or before that point appears or the chat has no more. `complete`: the rows reach it.
    /// nil: no page could be read. A page holds tool rows too (and the performance route's is capped by bytes), so one
    /// page can hold fewer rows than asked and none of the user's.
    private func readStoredRows(stored: String, covers: ([JSONValue]) -> Bool) async -> (rows: [JSONValue], complete: Bool)? {
        var request = HistoryRequest(storedSessionId: stored, profile: profileParam, limit: 24)
        var rows: [JSONValue] = []
        var pages = 0
        while true {
            guard let (page, usedPlugin) = try? await HistoryAPI.fetch(client: client, request: request, features: perfFeatures) else {
                AppLog.note("send", "check delivery in \(logIds): read failed after \(pages) page(s), couldn't tell")
                return pages == 0 ? nil : (rows, false)
            }
            pages += 1
            rows += page.rows
            if covers(rows) { return (rows, true) }
            guard page.possiblyTruncated else { return (rows, true) }          // the whole chat was read
            guard pages < Self.deliveryMaxPages else { break }
            // The plugin route pages by offset only; the core route also gives an opaque cursor.
            if !usedPlugin, let cursor = page.pagination?.nextCursor, cursor != request.beforeCursor {
                request.beforeCursor = cursor
                request.offset = 0
            } else if page.nextOffset > request.offset {
                request.beforeCursor = nil
                request.offset = page.nextOffset
            } else {
                break
            }
            request.limit = Self.deliveryPageRows
        }
        AppLog.note("send", "check delivery in \(logIds): \(pages) pages read and the send's point not reached, couldn't tell")
        return (rows, false)
    }

    /// Whether `rows` (a read from the newest end) reach back to a send's point: a row at or before the row it was sent
    /// below, or one written before the send (less the clock skew).
    private static func reaches(_ point: SendPoint, _ rows: [JSONValue]) -> Bool {
        if let row = point.row, row > 0, rows.contains(where: { (HistoryPage.rowId($0) ?? Int.max) <= row }) { return true }
        let floor = point.at.addingTimeInterval(-LostSends.clockSkewTolerance).timeIntervalSince1970
        return rows.contains { ($0["timestamp"]?.double).map { $0.isFinite && $0 > 0 && $0 < floor } ?? false }
    }

    // MARK: Settling

    /// Looks for each of `wanted` (sends of this screen) in the stored chat with one read, and clears the marks Hermes
    /// holds. Read-only: nothing is sent.
    func settleDeliveries(_ wanted: Set<String>) async -> [String: DeliveryVerdict] {
        var verdicts: [String: DeliveryVerdict] = [:]
        let waiting = waitingSends(including: wanted)
        guard !wanted.isEmpty else { return verdicts }
        guard let stored = readSessionId else {
            AppLog.note("send", "check delivery in \(logIds): no stored chat id to look in")
            return Dictionary(uniqueKeysWithValues: wanted.map { ($0, .unknown) })
        }
        var taken = Set(messages.compactMap { $0.role == .user ? $0.rowId : nil })    // rows a bubble already shows
        var delivered: [String: (row: Int?, twin: ChatMessage?)] = [:]
        var copies = Set<Int>()
        var open: [Waiting] = []
        // 1. A Hermes copy of the send already drawn (a stored row on screen with the same words past its point).
        for send in waiting {
            guard let message = indexById[send.id].map({ messages[$0] }) else { continue }
            let text = Self.sentTitles.prompt(forTitle: message.plainText) ?? message.plainText
            if let copy = storedCopy(of: text, after: send.point.row, since: send.point.at, skipping: copies) {
                if let row = copy.rowId { copies.insert(row) }
                delivered[send.id] = (copy.rowId, copy)
            } else {
                open.append(send)
            }
        }
        // 2. The stored chat, read once for them all.
        var complete = false
        var rows: [JSONValue] = []
        if open.contains(where: { wanted.contains($0.id) || $0.marked }) {
            let points = open.map(\.point)
            if let read = await readStoredRows(stored: stored, covers: { rows in points.allSatisfy { Self.reaches($0, rows) } }) {
                rows = read.rows
                complete = read.complete
            } else {
                rows = []
            }
            let fetched = !rows.isEmpty || complete
            let users: [(id: Int, words: String, at: Date?)] = rows.compactMap { row in
                guard row["role"]?.string == "user", let id = HistoryPage.rowId(row) else { return nil }
                let words = Hydration.userDisplayKey(Hydration.displayContent(role: "user", content: row["content"]))     // [attachments]
                return (id, words, row["timestamp"]?.double.flatMap { $0.isFinite && $0 > 0 ? Date(timeIntervalSince1970: $0) : nil })
            }.sorted { $0.id < $1.id }
            for send in open {
                let match = users.first { user in
                    user.words == send.words && !taken.contains(user.id) && send.point.admits(row: user.id, timestamp: user.at)
                }
                if let match {
                    taken.insert(match.id)
                    delivered[send.id] = (match.id, nil)
                } else if fetched, complete || Self.reaches(send.point, rows) {
                    verdicts[send.id] = .absent
                } else {
                    verdicts[send.id] = .unknown
                }
            }
        } else {
            for send in open { verdicts[send.id] = .unknown }
        }
        // 3. Apply: a send that still stands as it was.
        for (id, found) in delivered {
            guard let index = indexById[id], messages[index].error != nil || wanted.contains(id) else { continue }
            let marked = messages[index].error == Self.unconfirmedMark
            if let twin = found.twin {
                AppLog.note("send", "send \(AppLog.tag(id)) in \(logIds): Hermes' copy (row \(found.row.map(String.init) ?? "-")) is already shown; unconfirmed mark and its twin bubble go")
                if turn.userAnchorId == id { turn.userAnchorId = twin.id }
                removeMessage(id)
            } else {
                AppLog.trace("send", "check delivery \(AppLog.tag(id)) in \(logIds): delivered as row \(found.row.map(String.init) ?? "-") (mark cleared)")
                updateMessage(id) { m in m.error = nil; m.rowId = found.row ?? m.rowId }
                if marked { startRefresh(force: true) }
            }
            sendPoints[id] = nil
            sentRecords[id] = nil
            clearLostSend(id)                            // [sessions-m9]
            verdicts[id] = .delivered(row: found.row)
        }
        if !delivered.isEmpty { changes.markState(); scheduleFlush() }
        for id in wanted where verdicts[id] == nil { verdicts[id] = .unknown }
        return verdicts
    }

    /// The read-only "Check" for a "Delivery unconfirmed" message (04 §2.5): looks for it in the stored transcript.
    /// `true` = delivered (the mark is cleared), `false` = not there, `nil` = couldn't tell. Never resends.
    func checkDelivery(_ messageId: String) async -> Bool? {
        guard indexById[messageId] != nil else { return nil }
        switch await settleDeliveries([messageId])[messageId] ?? .unknown {
        case .delivered: return true
        case .absent: return false
        case .unknown: return nil
        }
    }

    // MARK: When to look

    /// Reads the stored chat once for every send marked "Delivery unconfirmed" and clears the marks Hermes already holds
    /// (read-only, never resends). Runs when a mark is drawn, when a reconnect ends, when a turn ends and after a tail
    /// read: any can come after the others, and a mark that could not be settled (a read that failed) is tried again,
    /// a few times. `resolvingSendAgain`: Send Again presses that waited for the link are carried out too.
    func reconcileUnconfirmedSends(retries: Int = LiveChatSession.reconcileRetries, resolvingSendAgain: Bool = false) {
        sendPoints = sendPoints.filter { indexById[$0.key] != nil }
        sentRecords = sentRecords.filter { indexById[$0.key] != nil }
        let owed = resolvingSendAgain ? pendingSendAgain : []
        if resolvingSendAgain { pendingSendAgain = [] }
        let todo = markedSendIds.filter { reconcilingSends.insert($0).inserted }
        // Send Again waiting on the link: an authority gateway replays the same admission (no look needed).
        var checking: [String] = []
        for id in owed {
            if let index = indexById[id], messages[index].error != nil {
                if canResubmitSameAdmission(id) { onSendAgainChecking?(id, false); resend(id) } else { checking.append(id) }
            } else {
                // Settled while it waited (the stored chat held it: another read cleared the mark).
                onSendAgainChecking?(id, false)
                finishSendAgain(id, .delivered(row: nil))
            }
        }
        guard !todo.isEmpty || !checking.isEmpty else { return }
        checking.forEach { sendAgainChecking.insert($0) }          // its bubble already says it is checking
        Task { [weak self] in
            guard let self else { return }
            let verdicts = await self.settleDeliveries(Set(todo).union(checking))
            self.reconcilingSends.subtract(todo)
            for id in todo {
                if case .delivered = verdicts[id] ?? .unknown {
                    AppLog.note("send", "send \(AppLog.tag(id)): the stored chat holds it after all; unconfirmed mark cleared")
                }
            }
            for id in checking {
                self.sendAgainChecking.remove(id)
                self.onSendAgainChecking?(id, false)
                self.finishSendAgain(id, verdicts[id] ?? .unknown)
            }
            let unsettled = todo.filter { id in
                verdicts[id] == .unknown && self.indexById[id].map { self.messages[$0].error == Self.unconfirmedMark } == true
            }
            if !unsettled.isEmpty, retries > 0 {
                try? await Task.sleep(for: self.reconcileRetryDelay)
                self.reconcileUnconfirmedSends(retries: retries - 1)
            }
        }
    }

    /// A turn ended. Its end names the stored row of the prompt it answered (`persisted_turn.user_row_id`): when the
    /// turn is a marked send's own, that is the exact row, no words to compare. Any other mark is looked for in the
    /// chat, now that the turn's rows are stored.
    func settleMarksAtTurnEnd(userRow: Int?) {
        guard !markedSendIds.isEmpty else { return }
        if let userRow, let anchor = turn.userAnchorId, let index = indexById[anchor], messages[index].isLocal,
           messages[index].error == Self.unconfirmedMark, messages[index].rowId == nil,
           !messages.contains(where: { $0.role == .user && $0.rowId == userRow }) {
            AppLog.note("send", "send \(AppLog.tag(anchor)) in \(logIds): its turn ended naming user row \(userRow); unconfirmed mark cleared")
            updateMessage(anchor) { m in m.error = nil; m.rowId = userRow }
            sendPoints[anchor] = nil
            sentRecords[anchor] = nil
            clearLostSend(anchor)
        }
        reconcileUnconfirmedSends()
    }

    // MARK: Send Again

    /// Whether the link is away for now (a reconnect will end it): a look or a send made now would never go out.
    var linkIsAway: Bool {
        switch connection {
        case .connecting, .reconnecting, .offline: return true
        case .ready, .signedOut: return false
        }
    }

    /// An authority gateway keeps one admission per submission id: sending the same words again under the original id
    /// replays that admission whether or not the first copy arrived, so no look is needed (and none can mislead).
    func canResubmitSameAdmission(_ messageId: String) -> Bool {
        ModelMutation.isAuthority(client) && sentRecords[messageId] != nil
    }

    /// The answer to a Send Again that looked first (or waited for the link to).
    func finishSendAgain(_ messageId: String, _ verdict: DeliveryVerdict) {
        switch verdict {
        case .delivered:
            AppLog.note("send", "send again \(AppLog.tag(messageId)) in \(logIds): the stored chat holds it, not sent again")
            onNotice?("\(HostWord.sentence) already has this message.")
        case .absent:
            resend(messageId)
        case .unknown:
            guard let index = indexById[messageId], messages[index].error != nil else { return }   // gone meanwhile
            if linkIsAway {
                AppLog.note("send", "send again \(AppLog.tag(messageId)) in \(logIds): link away, will look when it is back")
                pendingSendAgain.append(messageId)
                onSendAgainChecking?(messageId, true)
            } else if let ask = onSendAgainUncheckable {
                AppLog.note("send", "send again \(AppLog.tag(messageId)) in \(logIds): couldn't check the stored chat, asking")
                ask(messageId)
            } else {
                AppLog.note("send", "send again \(AppLog.tag(messageId)) in \(logIds): couldn't check the stored chat, not sent")
                onNotice?("Couldn’t check right now. Try again in a moment.")
            }
        }
    }
}
