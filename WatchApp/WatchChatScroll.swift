import SwiftUI

// The chat's scrolling, finger first (#1149 scroll). Three things used to take the main thread away from the finger or
// move the content under it; each has its own small rule here, and its test (`WatchChatScrollTests`).
//
// 1. The bottom bar's parts reported their frame to the root view on every frame of their slide (0.3 s, every time the
//    controls hid or came back while the person read): each report changed the root's state, which built the root and
//    the whole transcript again, about eighteen times per slide, with all the text laid out again each time. On a watch
//    one such pass is longer than a frame, so the content stopped under the finger. Now a report made while the chat is in
//    its place waits for the frames to stop changing (`WatchLandingReports`) and goes once.
// 2. A long message's parsed text replaced its placeholder (8 lines) while the finger was down, so the content grew by
//    tens of thousands of points under it (the scroll bar flew to the top and the chat was left in the middle).
//    Now a swap waits until nothing touches the scroll view (`WatchScrollGate`), and when it comes while the person
//    is away from the end the offset moves by what the content grew by (`WatchSwapHold`), so what is on screen stays.
// 3. A swipe is Back only when it is clearly horizontal from its first movement (`WatchBackSwipe.Intent`).

/// Reports of where the bar's parts rest (`WatchChatStage.landing`), once the frames have stopped changing.
@MainActor final class WatchLandingReports {
    /// How long the frames have to stay the same before a report goes.
    let quiet: Duration
    private var sent: [WatchBarPart: CGRect] = [:]
    private var tasks: [WatchBarPart: Task<Void, Never>] = [:]
    /// Reports that went out (tests, `-WatchPerfLog`).
    private(set) var sends = 0

    init(quiet: Duration = .milliseconds(120)) { self.quiet = quiet }

    /// The frame is wanted at once (the chat is flying in or out: the root reads it for the flight).
    func direct(_ part: WatchBarPart, _ rect: CGRect, send: @escaping (WatchBarPart, CGRect) -> Void) {
        tasks[part]?.cancel(); tasks[part] = nil
        sent[part] = rect
        sends += 1
        send(part, rect)
    }

    /// The frame changed while the chat is in its place (a slide of the bar): the last one goes when it has stopped.
    func later(_ part: WatchBarPart, _ rect: CGRect, send: @escaping (WatchBarPart, CGRect) -> Void) {
        tasks[part]?.cancel(); tasks[part] = nil
        guard !Self.same(sent[part], rect) else { return }
        tasks[part] = Task { [quiet] in
            try? await Task.sleep(for: quiet)
            guard !Task.isCancelled else { return }
            self.tasks[part] = nil
            guard !Self.same(self.sent[part], rect) else { return }
            self.sent[part] = rect
            self.sends += 1
            send(part, rect)
        }
    }

    /// Within half a point is the same place.
    nonisolated static func same(_ old: CGRect?, _ new: CGRect) -> Bool {
        guard let old else { return false }
        return abs(old.minX - new.minX) < 0.5 && abs(old.minY - new.minY) < 0.5
            && abs(old.width - new.width) < 0.5 && abs(old.height - new.height) < 0.5
    }
}

/// While something touches the chat's scroll view (a finger down, a drag, the coasting after it) the parsed text of a
/// long message waits to replace its placeholder: the rows' heights change under the finger otherwise.
@MainActor final class WatchScrollGate {
    static let shared = WatchScrollGate()
    private(set) var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    /// When a swap that no height change has been blamed on yet went in (the chat reads it to keep what is on screen in place).
    private(set) var pendingSwap: CFAbsoluteTime?

    func setBusy(_ value: Bool) {
        guard busy != value else { return }
        busy = value
        guard !value else { return }
        let waiting = waiters
        waiters = []
        for waiter in waiting { waiter.resume() }
    }

    /// Returns at once when nothing touches the scroll view, else when it is released.
    func untilIdle() async {
        guard busy else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    /// A row is about to take its parsed text: its height changes in the next layout.
    func noteSwap(now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) { pendingSwap = now }

    /// A height change has come: how long ago the swap that caused it went in (nil: none is waiting). Takes it, so one
    /// swap is blamed for one change; on a watch the layout of a swap can take a good part of a second to arrive.
    func takeSwap(now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) -> Double? {
        defer { pendingSwap = nil }
        return pendingSwap.map { now - $0 }
    }
}

/// What the offset does when the content grew by a swap while the person is away from the end: it moves by the growth
/// (what is on screen stays where it is; the rows that swapped are taken to be above it: the chat opens at its end, so
/// the rows around the person's place are the newest, parsed or short), not when the person is at the end (the bottom anchor keeps that), when the end is
/// asked for, when a finger is on the scroll view or when an older page is being held (`holdOlderPage`).
nonisolated struct WatchSwapHold: Equatable {
    /// How soon after a swap a height change counts as its (s).
    static let window: Double = 3

    /// The offset to scroll to, or nil when it stays.
    static func target(oldOffset: CGFloat, newOffset: CGFloat, oldHeight: CGFloat, newHeight: CGFloat, sinceSwap: Double?,
                       atEnd: Bool, following: Bool, touching: Bool, olderPageWaiting: Bool) -> CGFloat? {
        guard newHeight != oldHeight, let sinceSwap, sinceSwap >= 0, sinceSwap < window,
              !atEnd, !following, !touching, !olderPageWaiting else { return nil }
        let target = oldOffset + (newHeight - oldHeight)
        return abs(newOffset - target) > 1 ? target : nil
    }
}
