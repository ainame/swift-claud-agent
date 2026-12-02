import Foundation

/// One transcript line as a JSON object (always has a `type`; usually `uuid` and `timestamp`).
public typealias SessionStoreEntry = [String: JSONValue]

/// Identifies a transcript in a ``SessionStore``: a main session, or a
/// subagent transcript under it when ``subpath`` is set
/// (for example `subagents/agent-abc`).
public struct SessionKey: Sendable, Hashable {
    /// The sanitized project directory name; see ``ClaudeAgent/projectKey(forDirectory:)``.
    public var projectKey: String
    public var sessionID: String
    public var subpath: String?

    public init(projectKey: String, sessionID: String, subpath: String? = nil) {
        self.projectKey = projectKey
        self.sessionID = sessionID
        self.subpath = subpath
    }
}

/// Identifies a main session whose subkeys (subagent transcripts) are listed.
public struct SessionListSubkeysKey: Sendable, Hashable {
    public var projectKey: String
    public var sessionID: String

    public init(projectKey: String, sessionID: String) {
        self.projectKey = projectKey
        self.sessionID = sessionID
    }
}

/// A session ID with its modification time in Unix epoch milliseconds.
public struct SessionStoreListEntry: Sendable, Equatable {
    public var sessionID: String
    public var mtime: Int

    public init(sessionID: String, mtime: Int) {
        self.sessionID = sessionID
        self.mtime = mtime
    }
}

/// An incrementally maintained session summary; build it with
/// ``ClaudeAgent/foldSessionSummary(_:key:entries:)`` inside ``SessionStore/append(_:for:)``.
public struct SessionSummaryEntry: Sendable, Equatable {
    public var sessionID: String
    public var mtime: Int
    /// Opaque fold state; persist it as-is.
    public var data: [String: JSONValue]

    public init(sessionID: String, mtime: Int, data: [String: JSONValue] = [:]) {
        self.sessionID = sessionID
        self.mtime = mtime
        self.data = data
    }
}

/// When mirrored transcript entries are sent to the store.
public enum SessionStoreFlushMode: String, Sendable, Equatable {
    /// Buffer entries and send them in batches (and at every result).
    case batched
    /// Send every frame as soon as it arrives.
    case eager
}

/// An external store that mirrors session transcripts (for example S3, Redis
/// or a database). The CLI still writes local JSONL first; the store receives
/// the same entries afterwards and can feed `resume` / `continueConversation`.
///
/// Conform with an `actor` (or another `Sendable` type that protects its own
/// state). Only ``append(_:for:)`` and ``load(_:)`` are required; the other
/// requirements have default implementations meaning "not supported".
/// Treat `entry["uuid"]` as an idempotency key: batches can be retried.
public protocol SessionStore: Sendable {
    /// Persists a batch of entries for `key`, in order.
    func append(_ entries: [SessionStoreEntry], for key: SessionKey) async throws
    /// Returns every entry stored for `key`, or `nil` when there are none.
    func load(_ key: SessionKey) async throws -> [SessionStoreEntry]?
    /// Main sessions (no subpath) for a project, or `nil` when unsupported.
    func listSessions(projectKey: String) async throws -> [SessionStoreListEntry]?
    /// Summaries for all sessions of a project, or `nil` when unsupported.
    func listSessionSummaries(projectKey: String) async throws -> [SessionSummaryEntry]?
    /// Deletes `key`; deleting a main session must also delete its subkeys.
    /// The default does nothing (for write-once stores).
    func delete(_ key: SessionKey) async throws
    /// Subpaths stored under a session, or `nil` when unsupported.
    func listSubkeys(_ key: SessionListSubkeysKey) async throws -> [String]?
}

extension SessionStore {
    public func listSessions(projectKey: String) async throws -> [SessionStoreListEntry]? { nil }
    public func listSessionSummaries(projectKey: String) async throws -> [SessionSummaryEntry]? { nil }
    public func delete(_ key: SessionKey) async throws {}
    public func listSubkeys(_ key: SessionListSubkeysKey) async throws -> [String]? { nil }
}

/// A complete in-memory ``SessionStore`` for tests and as a reference for adapters.
public actor InMemorySessionStore: SessionStore {
    private var store: [String: [SessionStoreEntry]] = [:]
    private var mtimes: [String: Int] = [:]
    private var summaries: [SessionListSubkeysKey: SessionSummaryEntry] = [:]
    private var lastMTime = 0

    public init() {}

    private static func storageKey(_ key: SessionKey) -> String {
        [key.projectKey, key.sessionID, key.subpath].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "/")
    }

    /// Strictly increasing milliseconds, so ordering survives same-millisecond writes.
    private func nextMTime() -> Int {
        var now = Int(Date().timeIntervalSince1970 * 1000)
        if now <= lastMTime {
            now = lastMTime + 1
        }
        lastMTime = now
        return now
    }

    public func append(_ entries: [SessionStoreEntry], for key: SessionKey) async throws {
        let storageKey = Self.storageKey(key)
        store[storageKey, default: []].append(contentsOf: entries)
        let now = nextMTime()
        if key.subpath == nil {
            let summaryKey = SessionListSubkeysKey(projectKey: key.projectKey, sessionID: key.sessionID)
            var folded = ClaudeAgent.foldSessionSummary(summaries[summaryKey], key: key, entries: entries)
            folded.mtime = now
            summaries[summaryKey] = folded
        }
        mtimes[storageKey] = now
    }

    public func load(_ key: SessionKey) async throws -> [SessionStoreEntry]? {
        store[Self.storageKey(key)]
    }

    public func listSessions(projectKey: String) async throws -> [SessionStoreListEntry]? {
        let prefix = projectKey + "/"
        return store.keys.compactMap { key in
            guard key.hasPrefix(prefix) else { return nil }
            let rest = String(key.dropFirst(prefix.count))
            guard !rest.contains("/") else { return nil }
            return SessionStoreListEntry(sessionID: rest, mtime: mtimes[key] ?? 0)
        }
    }

    public func listSessionSummaries(projectKey: String) async throws -> [SessionSummaryEntry]? {
        summaries.filter { $0.key.projectKey == projectKey }.map(\.value)
    }

    public func delete(_ key: SessionKey) async throws {
        let storageKey = Self.storageKey(key)
        store.removeValue(forKey: storageKey)
        mtimes.removeValue(forKey: storageKey)
        guard key.subpath == nil else { return }
        summaries.removeValue(forKey: SessionListSubkeysKey(projectKey: key.projectKey, sessionID: key.sessionID))
        let prefix = "\(key.projectKey)/\(key.sessionID)/"
        for subkey in store.keys where subkey.hasPrefix(prefix) {
            store.removeValue(forKey: subkey)
            mtimes.removeValue(forKey: subkey)
        }
    }

    public func listSubkeys(_ key: SessionListSubkeysKey) async throws -> [String]? {
        let prefix = "\(key.projectKey)/\(key.sessionID)/"
        return store.keys.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }

    /// The entries stored for `key` (empty when none), for test assertions.
    public func entries(for key: SessionKey) -> [SessionStoreEntry] {
        store[Self.storageKey(key)] ?? []
    }

    /// Number of main sessions stored.
    public var size: Int {
        store.keys.filter { $0.split(separator: "/", omittingEmptySubsequences: false).count == 2 }.count
    }

    /// Removes everything.
    public func clear() {
        store.removeAll()
        mtimes.removeAll()
        summaries.removeAll()
        lastMTime = 0
    }
}

// MARK: - Keys and summaries

/// Maps a transcript path under `projectsDirectory` to its store key:
/// `<project>/<session>.jsonl` or `<project>/<session>/<subpath...>.jsonl`.
func sessionKey(forFilePath filePath: String, projectsDirectory: String) -> SessionKey? {
    func components(_ path: String) -> [String] {
        URL(fileURLWithPath: path).standardizedFileURL.pathComponents
    }
    // The CLI may report a resolved path (for example /private/var on macOS).
    let candidates = [
        (components(filePath), components(projectsDirectory)),
        (URL(fileURLWithPath: filePath).resolvingSymlinksInPath().pathComponents,
         URL(fileURLWithPath: projectsDirectory).resolvingSymlinksInPath().pathComponents),
    ]
    for (file, base) in candidates where file.count > base.count && Array(file.prefix(base.count)) == base {
        var parts = Array(file.dropFirst(base.count))
        guard parts.count >= 2, !parts.contains("..") else { return nil }
        let projectKey = parts[0]
        if parts.count == 2, parts[1].hasSuffix(".jsonl") {
            return SessionKey(projectKey: projectKey, sessionID: String(parts[1].dropLast(".jsonl".count)))
        }
        guard parts.count >= 4 else { return nil }
        if parts[parts.count - 1].hasSuffix(".jsonl") {
            parts[parts.count - 1] = String(parts[parts.count - 1].dropLast(".jsonl".count))
        }
        return SessionKey(projectKey: projectKey, sessionID: parts[1], subpath: parts.dropFirst(2).joined(separator: "/"))
    }
    return nil
}

private let commandNameRegex = try! NSRegularExpression(pattern: "<command-name>(.*?)</command-name>")
private let skipFirstPromptRegex = try! NSRegularExpression(
    pattern: #"^(?:<local-command-stdout>|<session-start-hook>|<tick>|<goal>|\[Request interrupted by user[^\]]*\]|\s*<ide_opened_file>[\s\S]*</ide_opened_file>\s*$|\s*<ide_selection>[\s\S]*</ide_selection>\s*$)"#
)
private let lastWinsSummaryFields: [(source: String, destination: String)] = [
    ("customTitle", "custom_title"),
    ("aiTitle", "ai_title"),
    ("lastPrompt", "last_prompt"),
    ("summary", "summary_hint"),
    ("gitBranch", "git_branch"),
]

extension ClaudeAgent {
    /// The ``SessionKey/projectKey`` for a directory (default: the current
    /// directory), using the same canonicalization as the CLI's project folders.
    public static func projectKey(forDirectory directory: String? = nil) -> String {
        sanitizePath(canonicalizePath(directory ?? FileManager.default.currentDirectoryPath))
    }

    /// Folds a batch of entries into a session summary (upstream
    /// `fold_session_summary`). Call it from ``SessionStore/append(_:for:)`` for
    /// main-session keys only (no subpath), then persist the result and set
    /// its `mtime` to the store's own write time.
    public static func foldSessionSummary(
        _ previous: SessionSummaryEntry?,
        key: SessionKey,
        entries: [SessionStoreEntry]
    ) -> SessionSummaryEntry {
        var summary = previous ?? SessionSummaryEntry(sessionID: key.sessionID, mtime: 0)
        var data = summary.data
        for entry in entries {
            if data["is_sidechain"] == nil {
                data["is_sidechain"] = .bool(entry["isSidechain"]?.boolValue == true)
            }
            if data["created_at"] == nil, let ms = entry["timestamp"]?.stringValue.flatMap(parseISO8601Milliseconds) {
                data["created_at"] = .number(Double(ms))
            }
            if data["cwd"] == nil, let cwd = entry["cwd"]?.stringValue, !cwd.isEmpty {
                data["cwd"] = .string(cwd)
            }
            foldFirstPrompt(&data, entry)
            for field in lastWinsSummaryFields {
                if let value = entry[field.source]?.stringValue {
                    data[field.destination] = .string(value)
                }
            }
            if entry["type"]?.stringValue == "tag" {
                if let tag = entry["tag"]?.stringValue, !tag.isEmpty {
                    data["tag"] = .string(tag)
                } else {
                    data.removeValue(forKey: "tag")
                }
            }
        }
        summary.data = data
        return summary
    }

    private static func foldFirstPrompt(_ data: inout [String: JSONValue], _ entry: SessionStoreEntry) {
        guard data["first_prompt_locked"]?.boolValue != true,
              entry["type"]?.stringValue == "user",
              entry["isMeta"]?.boolValue != true,
              entry["isCompactSummary"]?.boolValue != true
        else { return }
        let content = entry["message"]?.objectValue?["content"]
        if let blocks = content?.arrayValue, blocks.contains(where: { $0.objectValue?["type"]?.stringValue == "tool_result" }) {
            return
        }
        var texts: [String] = []
        if let text = content?.stringValue {
            texts = [text]
        } else if let blocks = content?.arrayValue {
            texts = blocks.compactMap { block in
                block.objectValue?["type"]?.stringValue == "text" ? block.objectValue?["text"]?.stringValue : nil
            }
        }
        for raw in texts {
            var result = raw.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            guard !result.isEmpty else { continue }
            let range = NSRange(result.startIndex..., in: result)
            if let match = commandNameRegex.firstMatch(in: result, range: range), let nameRange = Range(match.range(at: 1), in: result) {
                if data["command_fallback"] == nil {
                    data["command_fallback"] = .string(String(result[nameRange]))
                }
                continue
            }
            if skipFirstPromptRegex.firstMatch(in: result, range: range) != nil {
                continue
            }
            if result.count > 200 {
                result = String(result.prefix(200)).trimmingCharacters(in: .whitespaces) + "\u{2026}"
            }
            data["first_prompt"] = .string(result)
            data["first_prompt_locked"] = .bool(true)
            return
        }
    }

    /// Converts a folded summary to session info, or `nil` for sidechains and
    /// sessions without anything to show.
    static func sessionInfo(from summary: SessionSummaryEntry, projectPath: String?) -> SDKSessionInfo? {
        let data = summary.data
        if data["is_sidechain"]?.boolValue == true { return nil }
        func nonEmpty(_ key: String) -> String? {
            data[key]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        }
        let firstPrompt = data["first_prompt_locked"]?.boolValue == true ? nonEmpty("first_prompt") : nonEmpty("command_fallback")
        let customTitle = nonEmpty("custom_title") ?? nonEmpty("ai_title")
        guard let summaryText = customTitle ?? nonEmpty("last_prompt") ?? nonEmpty("summary_hint") ?? firstPrompt else {
            return nil
        }
        return SDKSessionInfo(
            sessionID: summary.sessionID,
            summary: summaryText,
            lastModified: summary.mtime,
            fileSize: 0,
            customTitle: customTitle,
            firstPrompt: firstPrompt,
            gitBranch: nonEmpty("git_branch"),
            cwd: nonEmpty("cwd") ?? projectPath,
            tag: nonEmpty("tag"),
            createdAt: data["created_at"]?.intValue
        )
    }
}
