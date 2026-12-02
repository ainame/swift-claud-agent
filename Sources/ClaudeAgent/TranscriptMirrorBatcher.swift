import Foundation

/// Buffers `transcript_mirror` frames from the CLI and appends them to a
/// ``SessionStore`` (upstream `TranscriptMirrorBatcher`).
///
/// Concurrency: an actor owns the pending buffer. Flushes run one at a time in
/// arrival order: each drain awaits the previous drain's task before touching
/// the store, which replaces upstream's lock without blocking the actor. Store
/// failures never fail the session; they are reported through `onError` once
/// a batch is dropped.
actor TranscriptMirrorBatcher {
    typealias ErrorHandler = @Sendable (SessionKey?, String) async -> Void

    private static let appendMaxAttempts = 3
    private static let appendBackoffNanoseconds: [UInt64] = [200_000_000, 800_000_000]

    private let store: any SessionStore
    private let projectsDirectory: String
    private let onError: ErrorHandler
    private let maxPendingEntries: Int
    private let maxPendingBytes: Int
    private let sendTimeoutNanoseconds: UInt64

    private var pending: [(filePath: String, entries: [SessionStoreEntry])] = []
    private var pendingEntries = 0
    private var pendingBytes = 0
    private var lastDrain: Task<Void, Never>?

    init(
        store: any SessionStore,
        projectsDirectory: String,
        flushMode: SessionStoreFlushMode,
        sendTimeoutNanoseconds: UInt64 = 60_000_000_000,
        onError: @escaping ErrorHandler
    ) {
        self.store = store
        self.projectsDirectory = projectsDirectory
        self.onError = onError
        // Eager mode drains on every frame.
        self.maxPendingEntries = flushMode == .eager ? 0 : mirrorMaxPendingEntries
        self.maxPendingBytes = flushMode == .eager ? 0 : mirrorMaxPendingBytes
        self.sendTimeoutNanoseconds = sendTimeoutNanoseconds
    }

    /// Buffers a frame; starts a background drain once the buffer is over its limits.
    func enqueue(filePath: String, entries: [SessionStoreEntry]) {
        let size = (try? JSONEncoder().encode(entries).count) ?? 0
        pending.append((filePath, entries))
        pendingEntries += entries.count
        pendingBytes += size
        if pendingEntries > maxPendingEntries || pendingBytes > maxPendingBytes {
            _ = scheduleDrain()
        }
    }

    /// Sends everything buffered so far and waits for it (and earlier drains) to finish.
    func flush() async {
        await scheduleDrain().value
    }

    private func scheduleDrain() -> Task<Void, Never> {
        let items = pending
        pending = []
        pendingEntries = 0
        pendingBytes = 0
        let previous = lastDrain
        // Unstructured on purpose: a size-triggered drain must not block the
        // CLI's stdout reader. Ordering is kept by chaining on `previous`, and
        // `flush()` awaits the chain, so no drain outlives the session.
        let drain = Task {
            await previous?.value
            await self.send(items)
        }
        lastDrain = drain
        return drain
    }

    private func send(_ items: [(filePath: String, entries: [SessionStoreEntry])]) async {
        guard !items.isEmpty else { return }
        // Merge frames per file, keeping first-seen order.
        var order: [String] = []
        var byPath: [String: [SessionStoreEntry]] = [:]
        for item in items {
            if byPath[item.filePath] == nil {
                order.append(item.filePath)
            }
            byPath[item.filePath, default: []].append(contentsOf: item.entries)
        }

        var errors: [(SessionKey, String)] = []
        for filePath in order {
            guard let entries = byPath[filePath], !entries.isEmpty else { continue }
            // A path outside projectsDirectory means the CLI's config dir differs; drop it.
            guard let key = sessionKey(forFilePath: filePath, projectsDirectory: projectsDirectory) else { continue }
            if let failure = await appendWithRetry(entries, key: key) {
                errors.append((key, failure))
            }
        }
        for (key, message) in errors {
            await onError(key, message)
        }
    }

    /// Up to three attempts with backoff; a timeout is not retried. Returns the
    /// last error message, or nil on success.
    private func appendWithRetry(_ entries: [SessionStoreEntry], key: SessionKey) async -> String? {
        var lastError = "unknown error"
        for attempt in 0..<Self.appendMaxAttempts {
            if attempt > 0 {
                try? await Task.sleep(nanoseconds: Self.appendBackoffNanoseconds[attempt - 1])
            }
            do {
                try await withTimeout(nanoseconds: sendTimeoutNanoseconds) { [store] in
                    try await store.append(entries, for: key)
                }
                return nil
            } catch is MirrorTimeoutError {
                return "SessionStore.append timed out after \(sendTimeoutNanoseconds / 1_000_000_000)s"
            } catch {
                lastError = error.localizedDescription
            }
        }
        return lastError
    }
}

struct MirrorTimeoutError: Error {}

/// Runs `operation`, throwing ``MirrorTimeoutError`` if it does not finish in
/// time. Structured: the operation is cancelled on timeout, and the call
/// returns once it stops, so a store that ignores cancellation delays the
/// timeout until it returns.
func withTimeout(nanoseconds: UInt64, _ operation: @escaping @Sendable () async throws -> Void) async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: nanoseconds)
            throw MirrorTimeoutError()
        }
        defer { group.cancelAll() }
        try await group.next()
    }
}
