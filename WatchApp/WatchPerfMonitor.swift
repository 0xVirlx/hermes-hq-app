#if DEBUG
import Foundation

/// DEBUG `-WatchPerfLog` (#1149 v5): how long the main thread works without a break while the chat opens and scrolls,
/// and how often it parses Markdown and draws messages. Prints `PERF` lines to stdout (`simctl launch --console-pty`):
/// - `window`, every half second with activity: `busy` ms the main thread worked, `max` its longest stretch without
///   sleeping (above about 17 ms a frame was missed), `slow` stretches above 33 ms, then the counters since launch
///   (`WatchPerf`) and `extra` (the parse cache, once there is one);
/// - `stall`, each stretch above 50 ms as it ends;
/// - `mark`, an event (a chat opened or closed) with the counters at that moment.
@MainActor final class WatchPerfMonitor {
    static let shared = WatchPerfMonitor()
    /// More to say on each line (the parse cache's size).
    static var extra: () -> String = { "" }

    private var observer: CFRunLoopObserver?
    private var timer: Timer?
    private var spanStart: CFAbsoluteTime?
    private var busy = 0.0, longest = 0.0, slow = 0, spans = 0
    private let launched = CFAbsoluteTimeGetCurrent()

    static func startIfAsked(_ arguments: [String] = ProcessInfo.processInfo.arguments) {
        guard arguments.contains("-WatchPerfLog"), shared.observer == nil else { return }
        shared.start()
    }

    static func mark(_ name: String) {
        guard shared.observer != nil else { return }
        shared.emit("mark \(name)")
    }

    private func start() {
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        // Last of the run loop's observers: a stretch ends after SwiftUI's update and Core Animation's commit.
        let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, CFIndex.max) { _, activity in
            MainActor.assumeIsolated { WatchPerfMonitor.shared.observe(activity) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { WatchPerfMonitor.shared.report() }
        }
        spanStart = CFAbsoluteTimeGetCurrent()
        emit("start")
    }

    private func observe(_ activity: CFRunLoopActivity) {
        let now = CFAbsoluteTimeGetCurrent()
        if activity == .afterWaiting { spanStart = now; return }
        guard let start = spanStart else { return }
        spanStart = nil
        let ms = (now - start) * 1000
        busy += ms
        spans += 1
        longest = max(longest, ms)
        if ms > 33 { slow += 1 }
        if ms > 50 { emit(String(format: "stall ms=%.1f", ms)) }
    }

    private func report() {
        // The timer's own wake-up is a tiny stretch: only real work is worth a line.
        guard busy > 2 else { busy = 0; longest = 0; slow = 0; spans = 0; return }
        emit(String(format: "window busy=%.1f max=%.1f slow=%d spans=%d", busy, longest, slow, spans))
        busy = 0; longest = 0; slow = 0; spans = 0
    }

    private func emit(_ what: String) {
        let counts = WatchPerf.snapshot()
        let counters = WatchPerf.Counter.allCases.map { "\($0.rawValue)=\(counts[$0, default: 0])" }.joined(separator: " ")
        let line = String(format: "PERF t=%.3f ", CFAbsoluteTimeGetCurrent() - launched) + what + " | " + counters + " " + Self.extra()
        print(line)
        fflush(stdout)
    }
}
#endif
