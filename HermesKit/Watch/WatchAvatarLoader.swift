import Foundation
import Observation

// [watch] #1149 v7: one place that loads the bots' portraits for every view (carousel, list, chat bar, bot menu).
// Before, each portrait view had its own `AsyncImage`: a bot whose face file wasn't on disk when the bot list was built
// got no image address at all (the initial stayed for good), and an image that failed to load once (view replaced
// while loading, file still being copied) was never asked for again. Here a view asks for its portrait when it
// appears, every view shares the one decoded image per address, a failed read is retried with a growing pause, and a
// face that arrives (or changes) later starts the ask again.

@MainActor @Observable final class WatchAvatarLoader<Value> {
    typealias Read = @Sendable (URL) async throws -> Data

    /// The loaded images by address (one per face, whatever size a view draws it at).
    private(set) var images: [URL: Value] = [:]
    /// Bumped when faces change on disk: views ask again (`.task(id:)`).
    private(set) var generation = 0

    @ObservationIgnored private let read: Read
    @ObservationIgnored private let decode: (Data) -> Value?
    @ObservationIgnored private let pause: @Sendable (Duration) async -> Void
    @ObservationIgnored private let backoff: [Duration]
    @ObservationIgnored private let limit: Int
    @ObservationIgnored private var active: [URL: Task<Void, Never>] = [:]
    @ObservationIgnored private var waiting: [URL] = []
    @ObservationIgnored private var running = 0
    /// Loaded before the last `invalidate()`: shown as they are until the new read replaces them.
    @ObservationIgnored private var stale: Set<URL> = []
    @ObservationIgnored private(set) var started: [URL] = []
    @ObservationIgnored private(set) var failures: [URL: Int] = [:]
    @ObservationIgnored private(set) var gaveUp: Set<URL> = []

    /// `backoff`: the pause before each new try (so `backoff.count + 1` tries in all). `limit`: reads at once.
    init(limit: Int = 3,
         backoff: [Duration] = [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(15)],
         pause: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
         read: @escaping Read = WatchAvatarLoader.readData,
         decode: @escaping (Data) -> Value?) {
        self.limit = max(1, limit)
        self.backoff = backoff
        self.pause = pause
        self.read = read
        self.decode = decode
    }

    nonisolated static func readData(_ url: URL) async throws -> Data {
        if url.isFileURL { return try Data(contentsOf: url) }
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw URLError(.badServerResponse) }
        return data
    }

    func image(for url: URL) -> Value? { images[url] }

    /// A view that shows this portrait appeared: load it unless it is loaded, loading or given up on.
    func request(_ url: URL) {
        guard images[url] == nil || stale.contains(url), active[url] == nil, !waiting.contains(url), !gaveUp.contains(url) else { return }
        waiting.append(url)
        startWaiting()
    }

    /// Faces changed on disk (one arrived): forget what failed, read every shown image again (the old one stays up until
    /// the new one is there, no flicker to the initial); views ask again.
    func invalidate() {
        stale = Set(images.keys)
        gaveUp = []
        failures = [:]
        generation += 1
    }

    /// Cancels loads in flight (the watch app going away, tests).
    func cancelAll() {
        for task in active.values { task.cancel() }
        active = [:]
        waiting = []
    }

    private func startWaiting() {
        while running < limit, !waiting.isEmpty {
            let url = waiting.removeFirst()
            started.append(url)
            running += 1
            active[url] = Task { [weak self] in await self?.load(url); self?.running -= 1; self?.startWaiting() }
        }
    }

    /// One try. A failed one frees its place at once; the retry waits its pause on the side, then queues again.
    private func load(_ url: URL) async {
        if let data = try? await read(url), let value = decode(data) {
            images[url] = value
            stale.remove(url)
            failures[url] = nil
            active[url] = nil
            startWaiting()
            return
        }
        let tries = failures[url, default: 0]
        failures[url] = tries + 1
        guard tries < backoff.count else {
            gaveUp.insert(url)
            active[url] = nil
            startWaiting()
            return
        }
        let wait = backoff[tries]
        // The slot stays registered under `active` (so a second request is ignored) but no read is running.
        active[url] = Task { [weak self] in
            await self?.pause(wait)
            guard !Task.isCancelled, let self else { return }
            self.active[url] = nil
            self.waiting.append(url)
            self.startWaiting()
        }
        startWaiting()
    }
}
