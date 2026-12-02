import Foundation

/// Concurrent `load` calls when deriving session info for a listing.
private let storeListLoadConcurrency = 16
/// Batch limits shared with the transcript mirror.
let mirrorMaxPendingEntries = 500
let mirrorMaxPendingBytes = 1 << 20

extension ClaudeAgent {
    // MARK: Reading

    /// Lists sessions from a store, newest first (upstream `list_sessions_from_store`).
    /// Uses ``SessionStore/listSessionSummaries(projectKey:)`` when available and
    /// falls back to loading each session listed by ``SessionStore/listSessions(projectKey:)``.
    /// Throws ``ClaudeAgentError/invalidArgument(_:)`` when the store supports neither.
    public static func listSessionsFromStore(
        _ store: any SessionStore,
        directory: String? = nil,
        limit: Int? = nil,
        offset: Int = 0
    ) async throws -> [SDKSessionInfo] {
        let projectPath = canonicalizePath(directory ?? FileManager.default.currentDirectoryPath)
        let projectKey = sanitizePath(projectPath)
        let listing = try await store.listSessions(projectKey: projectKey)

        if let summaries = try await store.listSessionSummaries(projectKey: projectKey) {
            let knownMTimes = Dictionary((listing ?? []).map { ($0.sessionID, $0.mtime) }, uniquingKeysWith: { a, _ in a })
            var slots: [(mtime: Int, sessionID: String, info: SDKSessionInfo?)] = []
            var freshSummaryIDs = Set<String>()
            for summary in summaries {
                if listing != nil {
                    // Skip summaries for sessions the listing no longer knows, or stale ones.
                    guard let known = knownMTimes[summary.sessionID], summary.mtime >= known else { continue }
                }
                freshSummaryIDs.insert(summary.sessionID)
                if let info = sessionInfo(from: summary, projectPath: projectPath) {
                    slots.append((summary.mtime, summary.sessionID, info))
                }
            }
            for entry in listing ?? [] where !freshSummaryIDs.contains(entry.sessionID) {
                slots.append((entry.mtime, entry.sessionID, nil))
            }
            slots = slots.enumerated()
                .sorted { $0.element.mtime != $1.element.mtime ? $0.element.mtime > $1.element.mtime : $0.offset < $1.offset }
                .map(\.element)
            var page = offset > 0 ? Array(slots.dropFirst(offset)) : slots
            if let limit, limit > 0 {
                page = Array(page.prefix(limit))
            }
            let toFill = page.filter { $0.info == nil }.map { SessionStoreListEntry(sessionID: $0.sessionID, mtime: $0.mtime) }
            if !toFill.isEmpty {
                let filled = await deriveSessionInfos(store: store, listing: toFill, projectKey: projectKey, projectPath: projectPath)
                let bySessionID = Dictionary(filled.map { ($0.sessionID, $0) }, uniquingKeysWith: { a, _ in a })
                page = page.map { slot in slot.info == nil ? (slot.mtime, slot.sessionID, bySessionID[slot.sessionID]) : slot }
            }
            return page.compactMap(\.info)
        }

        guard let listing else {
            throw ClaudeAgentError.invalidArgument(
                "The session store implements neither listSessionSummaries nor listSessions, so sessions cannot be listed."
            )
        }
        var results = await deriveSessionInfos(store: store, listing: listing, projectKey: projectKey, projectPath: projectPath)
        results = results.enumerated()
            .sorted { $0.element.lastModified != $1.element.lastModified ? $0.element.lastModified > $1.element.lastModified : $0.offset < $1.offset }
            .map(\.element)
        if offset > 0 { results = Array(results.dropFirst(offset)) }
        if let limit, limit > 0 { results = Array(results.prefix(limit)) }
        return results
    }

    /// Metadata for one stored session, or `nil` when it is missing, a sidechain, or empty.
    public static func getSessionInfoFromStore(
        _ store: any SessionStore,
        sessionID: String,
        directory: String? = nil
    ) async throws -> SDKSessionInfo? {
        guard isValidSessionUUID(sessionID) else { return nil }
        let key = SessionKey(projectKey: projectKey(forDirectory: directory), sessionID: sessionID)
        guard let entries = try await store.load(key), !entries.isEmpty else { return nil }
        let jsonl = entriesToJSONL(entries)
        return parseSessionInfo(
            text: jsonl,
            sessionID: sessionID,
            lastModified: mtimeFromLastEntry(entries),
            fileSize: jsonl.utf8.count,
            projectPath: canonicalizePath(directory ?? FileManager.default.currentDirectoryPath)
        )
    }

    /// The main conversation of a stored session, like ``getSessionMessages(sessionID:directory:limit:offset:)``.
    public static func getSessionMessagesFromStore(
        _ store: any SessionStore,
        sessionID: String,
        directory: String? = nil,
        limit: Int? = nil,
        offset: Int = 0
    ) async throws -> [SessionTranscriptMessage] {
        guard isValidSessionUUID(sessionID) else { return [] }
        let key = SessionKey(projectKey: projectKey(forDirectory: directory), sessionID: sessionID)
        guard let entries = try await store.load(key), !entries.isEmpty else { return [] }
        let visible = buildConversationChain(transcriptEntries(entries))
            .filter(isVisibleTranscriptEntry(_:))
            .map { makeSessionTranscriptMessage($0) }
        return page(visible, limit: limit, offset: offset)
    }

    /// Subagent IDs stored for a session. Throws when the store cannot list subkeys.
    public static func listSubagentsFromStore(
        _ store: any SessionStore,
        sessionID: String,
        directory: String? = nil
    ) async throws -> [String] {
        guard isValidSessionUUID(sessionID) else { return [] }
        let key = SessionListSubkeysKey(projectKey: projectKey(forDirectory: directory), sessionID: sessionID)
        guard let subkeys = try await store.listSubkeys(key) else {
            throw ClaudeAgentError.invalidArgument("The session store does not implement listSubkeys, so subagents cannot be listed.")
        }
        var seen = Set<String>()
        var ids: [String] = []
        for subpath in subkeys where subpath.hasPrefix("subagents/") {
            let last = subpath.split(separator: "/").last.map(String.init) ?? ""
            guard last.hasPrefix("agent-") else { continue }
            let agentID = String(last.dropFirst("agent-".count))
            if seen.insert(agentID).inserted {
                ids.append(agentID)
            }
        }
        return ids
    }

    /// A stored subagent's messages; parent IDs come from its `agent_metadata` entry.
    public static func getSubagentMessagesFromStore(
        _ store: any SessionStore,
        sessionID: String,
        agentID: String,
        directory: String? = nil,
        limit: Int? = nil,
        offset: Int = 0
    ) async throws -> [SessionTranscriptMessage] {
        guard isValidSessionUUID(sessionID), !agentID.isEmpty else { return [] }
        let projectKey = projectKey(forDirectory: directory)
        var subpath = "subagents/agent-\(agentID)"
        if let subkeys = try await store.listSubkeys(SessionListSubkeysKey(projectKey: projectKey, sessionID: sessionID)) {
            guard let match = subkeys.first(where: { $0.hasPrefix("subagents/") && $0.split(separator: "/").last.map(String.init) == "agent-\(agentID)" }) else {
                return []
            }
            subpath = match
        }
        guard let entries = try await store.load(SessionKey(projectKey: projectKey, sessionID: sessionID, subpath: subpath)), !entries.isEmpty else {
            return []
        }
        let (metadata, transcript) = splitAgentMetadata(entries)
        guard !transcript.isEmpty else { return [] }
        let messages = buildSubagentChain(transcriptEntries(transcript))
            .filter { ["user", "assistant"].contains($0["type"]?.stringValue) }
            .map {
                makeSessionTranscriptMessage(
                    $0,
                    parentToolUseID: metadata?["toolUseId"]?.stringValue,
                    parentAgentID: metadata?["parentAgentId"]?.stringValue
                )
            }
        return page(messages, limit: limit, offset: offset)
    }

    // MARK: Mutations

    /// Appends a custom-title entry to a stored session.
    public static func renameSessionViaStore(_ store: any SessionStore, sessionID: String, title: String, directory: String? = nil) async throws {
        guard isValidSessionUUID(sessionID) else { throw ClaudeAgentError.invalidArgument("Invalid sessionID: \(sessionID)") }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ClaudeAgentError.invalidArgument("title must be non-empty") }
        try await store.append(
            [[
                "type": .string("custom-title"),
                "customTitle": .string(trimmed),
                "sessionId": .string(sessionID),
                "uuid": .string(UUID().uuidString.lowercased()),
                "timestamp": .string(iso8601Timestamp()),
            ]],
            for: SessionKey(projectKey: projectKey(forDirectory: directory), sessionID: sessionID)
        )
    }

    /// Appends a tag entry to a stored session; `nil` clears the tag.
    public static func tagSessionViaStore(_ store: any SessionStore, sessionID: String, tag: String?, directory: String? = nil) async throws {
        guard isValidSessionUUID(sessionID) else { throw ClaudeAgentError.invalidArgument("Invalid sessionID: \(sessionID)") }
        var value = ""
        if let tag {
            value = sanitizeUnicode(tag).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { throw ClaudeAgentError.invalidArgument("tag must be non-empty (pass nil to clear)") }
        }
        try await store.append(
            [[
                "type": .string("tag"),
                "tag": .string(value),
                "sessionId": .string(sessionID),
                "uuid": .string(UUID().uuidString.lowercased()),
                "timestamp": .string(iso8601Timestamp()),
            ]],
            for: SessionKey(projectKey: projectKey(forDirectory: directory), sessionID: sessionID)
        )
    }

    /// Deletes a stored session (and its subkeys). A no-op for stores without delete support.
    public static func deleteSessionViaStore(_ store: any SessionStore, sessionID: String, directory: String? = nil) async throws {
        guard isValidSessionUUID(sessionID) else { throw ClaudeAgentError.invalidArgument("Invalid sessionID: \(sessionID)") }
        try await store.delete(SessionKey(projectKey: projectKey(forDirectory: directory), sessionID: sessionID))
    }

    /// Forks a stored session into a new stored session, like ``forkSession(sessionID:directory:upToMessageID:title:)``.
    public static func forkSessionViaStore(
        _ store: any SessionStore,
        sessionID: String,
        directory: String? = nil,
        upToMessageID: String? = nil,
        title: String? = nil
    ) async throws -> ForkSessionResult {
        guard isValidSessionUUID(sessionID) else { throw ClaudeAgentError.invalidArgument("Invalid sessionID: \(sessionID)") }
        if let upToMessageID, !upToMessageID.isEmpty, !isValidSessionUUID(upToMessageID) {
            throw ClaudeAgentError.invalidArgument("Invalid upToMessageID: \(upToMessageID)")
        }
        let projectKey = projectKey(forDirectory: directory)
        guard let loaded = try await store.load(SessionKey(projectKey: projectKey, sessionID: sessionID)), !loaded.isEmpty else {
            throw ClaudeAgentError.sessionNotFound("Session \(sessionID) not found")
        }
        let entries = loaded.map { $0.mapValues(\.foundationValue) }
        let (forkedSessionID, lines) = try buildForkLines(
            entries: entries,
            sessionID: sessionID,
            upToMessageID: upToMessageID,
            title: title,
            deriveTitle: { deriveTitle(from: loaded) }
        )
        let forkedEntries = try lines.map { line -> SessionStoreEntry in
            try JSONDecoder().decode([String: JSONValue].self, from: Data(line.utf8))
        }
        try await store.append(forkedEntries, for: SessionKey(projectKey: projectKey, sessionID: forkedSessionID))
        return ForkSessionResult(sessionID: forkedSessionID)
    }

    // MARK: Import

    /// Replays a local session (and, by default, its subagent transcripts and
    /// metadata sidecars) into a store, in batches. Keys use the on-disk
    /// project folder, so the result matches a live mirror and can be resumed.
    public static func importSessionToStore(
        sessionID: String,
        store: any SessionStore,
        directory: String? = nil,
        includeSubagents: Bool = true,
        batchSize: Int = 500
    ) async throws {
        guard isValidSessionUUID(sessionID) else { throw ClaudeAgentError.invalidArgument("Invalid sessionID: \(sessionID)") }
        guard let sessionFile = await resolveSessionFileURL(sessionID: sessionID, directory: directory) else {
            throw ClaudeAgentError.sessionNotFound("Session \(sessionID) not found")
        }
        let projectKey = sessionFile.deletingLastPathComponent().lastPathComponent
        let batchSize = batchSize > 0 ? batchSize : mirrorMaxPendingEntries
        try await appendJSONLFile(sessionFile, key: SessionKey(projectKey: projectKey, sessionID: sessionID), store: store, batchSize: batchSize)

        guard includeSubagents else { return }
        let sessionDirectory = sessionFile.deletingPathExtension()
        for file in collectJSONLFiles(in: sessionDirectory.appendingPathComponent("subagents", isDirectory: true)) {
            var relative = Array(file.standardizedFileURL.pathComponents.dropFirst(sessionDirectory.standardizedFileURL.pathComponents.count))
            relative[relative.count - 1] = String(relative[relative.count - 1].dropLast(".jsonl".count))
            let key = SessionKey(projectKey: projectKey, sessionID: sessionID, subpath: relative.joined(separator: "/"))
            try await appendJSONLFile(file, key: key, store: store, batchSize: batchSize)
            // Sidecar metadata travels as a synthetic `agent_metadata` entry.
            if var metadata = readAgentMetadataSidecar(transcriptURL: file) {
                metadata["type"] = .string("agent_metadata")
                try await store.append([metadata], for: key)
            }
        }
    }
}

// MARK: - Internal helpers

/// JSONL with `type` written first on each line, so prefix-based readers work.
func entriesToJSONL(_ entries: [SessionStoreEntry]) -> String {
    entries.map { entry -> String in
        var rest = entry
        let type = rest.removeValue(forKey: "type")
        let body = (try? JSONSerialization.data(withJSONObject: rest.mapValues(\.foundationValue), options: [.withoutEscapingSlashes]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        guard let type, let typeData = try? JSONSerialization.data(withJSONObject: type.foundationValue, options: [.fragmentsAllowed, .withoutEscapingSlashes]) else {
            return body
        }
        let typeJSON = String(decoding: typeData, as: UTF8.self)
        return body == "{}" ? "{\"type\":\(typeJSON)}" : "{\"type\":\(typeJSON)," + body.dropFirst()
    }.joined(separator: "\n") + "\n"
}

private func mtimeFromLastEntry(_ entries: [SessionStoreEntry]) -> Int {
    entries.last?["timestamp"]?.stringValue.flatMap(parseISO8601Milliseconds) ?? Int(Date().timeIntervalSince1970 * 1000)
}

private func transcriptEntries(_ entries: [SessionStoreEntry]) -> [TranscriptEntry] {
    entries.filter { entry in
        guard let type = entry["type"]?.stringValue else { return false }
        return ["user", "assistant", "progress", "system", "attachment"].contains(type) && entry["uuid"]?.stringValue != nil
    }
}

/// Splits the synthetic `agent_metadata` entry (last one wins) from a subagent transcript.
func splitAgentMetadata(_ entries: [SessionStoreEntry]) -> (metadata: SessionStoreEntry?, transcript: [SessionStoreEntry]) {
    var metadata: SessionStoreEntry?
    var transcript: [SessionStoreEntry] = []
    for entry in entries {
        if entry["type"]?.stringValue == "agent_metadata" {
            metadata = entry
        } else {
            transcript.append(entry)
        }
    }
    return (metadata, transcript)
}

private func page<T>(_ items: [T], limit: Int?, offset: Int) -> [T] {
    let sliced = offset > 0 ? Array(items.dropFirst(offset)) : items
    if let limit, limit > 0 {
        return Array(sliced.prefix(limit))
    }
    return sliced
}

private func deriveTitle(from entries: [SessionStoreEntry]) -> String? {
    var custom: String?
    var ai: String?
    for entry in entries {
        if let value = entry["customTitle"]?.stringValue, !value.isEmpty { custom = value }
        if let value = entry["aiTitle"]?.stringValue, !value.isEmpty { ai = value }
    }
    if let custom { return custom }
    if let ai { return ai }
    let jsonl = entriesToJSONL(entries)
    return extractFirstPrompt(from: jsonl.split(separator: "\n", omittingEmptySubsequences: false))
}

func iso8601Timestamp() -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: Date())
}

/// Loads sessions in parallel (bounded) and parses their metadata. A failed
/// load still yields a placeholder entry so the session stays visible.
private func deriveSessionInfos(
    store: any SessionStore,
    listing: [SessionStoreListEntry],
    projectKey: String,
    projectPath: String
) async -> [SDKSessionInfo] {
    enum Outcome: Sendable {
        case loaded([SessionStoreEntry]?)
        case failed
    }
    var outcomes = [Outcome?](repeating: nil, count: listing.count)
    await withTaskGroup(of: (Int, Outcome).self) { group in
        var next = 0
        func addNext() {
            guard next < listing.count else { return }
            let index = next
            let sessionID = listing[index].sessionID
            next += 1
            group.addTask {
                do {
                    return (index, .loaded(try await store.load(SessionKey(projectKey: projectKey, sessionID: sessionID))))
                } catch {
                    return (index, .failed)
                }
            }
        }
        for _ in 0..<min(storeListLoadConcurrency, listing.count) { addNext() }
        for await (index, outcome) in group {
            outcomes[index] = outcome
            addNext()
        }
    }
    var results: [SDKSessionInfo] = []
    for (entry, outcome) in zip(listing, outcomes) {
        switch outcome {
        case .failed?:
            results.append(SDKSessionInfo(sessionID: entry.sessionID, summary: "", lastModified: entry.mtime, fileSize: 0))
        case .loaded(let entries?)? where !entries.isEmpty:
            let jsonl = entriesToJSONL(entries)
            if let info = parseSessionInfo(text: jsonl, sessionID: entry.sessionID, lastModified: entry.mtime, fileSize: jsonl.utf8.count, projectPath: projectPath) {
                results.append(info)
            }
        default:
            continue
        }
    }
    return results
}

private func appendJSONLFile(_ file: URL, key: SessionKey, store: any SessionStore, batchSize: Int) async throws {
    let text = try String(contentsOf: file, encoding: .utf8)
    var batch: [SessionStoreEntry] = []
    var bytes = 0
    for line in text.split(separator: "\n") where !line.isEmpty {
        batch.append(try JSONDecoder().decode([String: JSONValue].self, from: Data(line.utf8)))
        bytes += line.utf8.count
        if batch.count >= batchSize || bytes >= mirrorMaxPendingBytes {
            try await store.append(batch, for: key)
            batch.removeAll()
            bytes = 0
        }
    }
    if !batch.isEmpty {
        try await store.append(batch, for: key)
    }
}

/// All `*.jsonl` files under `directory`, recursively, in name order.
private func collectJSONLFiles(in directory: URL) -> [URL] {
    guard let entries = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey]) else {
        return []
    }
    return entries.sorted { $0.lastPathComponent < $1.lastPathComponent }.flatMap { url -> [URL] in
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            return collectJSONLFiles(in: url)
        }
        return url.pathExtension == "jsonl" ? [url] : []
    }
}
