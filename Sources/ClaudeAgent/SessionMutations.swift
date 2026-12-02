import Foundation

/// The result of ``ClaudeAgent/forkSession(sessionID:directory:upToMessageID:title:)``.
public struct ForkSessionResult: Sendable, Equatable {
    /// The new session's ID; resume it with `ClaudeAgentOptions.resume`.
    public let sessionID: String

    public init(sessionID: String) {
        self.sessionID = sessionID
    }
}

/// Transcript entry types that carry `uuid` / `parentUuid` links.
private let forkTranscriptTypes: Set<String> = ["user", "assistant", "attachment", "system", "progress"]

func renameSessionImpl(sessionID: String, title: String, directory: String?) async throws {
    try validateSessionIDForMutation(sessionID)
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
        throw ClaudeAgentError.invalidArgument("title must be non-empty")
    }
    // `type` first: readers detect metadata lines by their prefix.
    let line = "{\"type\":\"custom-title\",\"customTitle\":\(try jsonStringLiteral(trimmed)),\"sessionId\":\(try jsonStringLiteral(sessionID))}\n"
    try await appendToSession(sessionID: sessionID, line: line, directory: directory)
}

func tagSessionImpl(sessionID: String, tag: String?, directory: String?) async throws {
    try validateSessionIDForMutation(sessionID)
    var value = ""
    if let tag {
        value = sanitizeUnicode(tag).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            throw ClaudeAgentError.invalidArgument("tag must be non-empty (pass nil to clear)")
        }
    }
    // `type` first: session listing finds tags by the `{"type":"tag"` prefix.
    let line = "{\"type\":\"tag\",\"tag\":\(try jsonStringLiteral(value)),\"sessionId\":\(try jsonStringLiteral(sessionID))}\n"
    try await appendToSession(sessionID: sessionID, line: line, directory: directory)
}

func deleteSessionImpl(sessionID: String, directory: String?) async throws {
    try validateSessionIDForMutation(sessionID)
    guard let url = await resolveSessionFileURL(sessionID: sessionID, directory: directory) else {
        throw ClaudeAgentError.sessionNotFound(sessionNotFoundMessage(sessionID, directory))
    }
    do {
        try FileManager.default.removeItem(at: url)
    } catch CocoaError.fileNoSuchFile {
        throw ClaudeAgentError.sessionNotFound("Session \(sessionID) not found")
    }
    // Subagent transcripts live next to the session file; remove them too.
    try? FileManager.default.removeItem(at: url.deletingPathExtension())
}

func forkSessionImpl(
    sessionID: String,
    directory: String?,
    upToMessageID: String?,
    title: String?
) async throws -> ForkSessionResult {
    try validateSessionIDForMutation(sessionID)
    if let upToMessageID, !upToMessageID.isEmpty, !isValidSessionUUID(upToMessageID) {
        throw ClaudeAgentError.invalidArgument("Invalid upToMessageID: \(upToMessageID)")
    }
    guard let source = await resolveSessionFileURL(sessionID: sessionID, directory: directory) else {
        throw ClaudeAgentError.sessionNotFound(sessionNotFoundMessage(sessionID, directory))
    }
    let data = try Data(contentsOf: source)
    guard !data.isEmpty else {
        throw ClaudeAgentError.invalidArgument("Session \(sessionID) has no messages to fork")
    }
    let text = String(decoding: data, as: UTF8.self)

    var entries: [[String: Any]] = []
    for rawLine in text.split(separator: "\n") {
        if let object = try? JSONSerialization.jsonObject(with: Data(rawLine.utf8)) as? [String: Any] {
            entries.append(object)
        }
    }
    let (forkedSessionID, lines) = try buildForkLines(
        entries: entries,
        sessionID: sessionID,
        upToMessageID: upToMessageID,
        title: title,
        deriveTitle: {
            let sourceLines = text.split(separator: "\n", omittingEmptySubsequences: false)
            return [
                extractLastJSONStringField(from: text, key: "customTitle"),
                extractLastJSONStringField(from: text, key: "aiTitle"),
                extractFirstPrompt(from: sourceLines),
            ].compactMap { $0 }.first { !$0.isEmpty }
        }
    )

    let forkURL = source.deletingLastPathComponent().appendingPathComponent("\(forkedSessionID).jsonl")
    let payload = Data((lines.joined(separator: "\n") + "\n").utf8)
    // Owner-only permissions, like upstream; the new UUID makes the name unique.
    guard FileManager.default.createFile(atPath: forkURL.path, contents: payload, attributes: [.posixPermissions: 0o600]) else {
        throw ClaudeAgentError.invalidArgument("Could not write forked session at \(forkURL.path)")
    }
    return ForkSessionResult(sessionID: forkedSessionID)
}

/// Builds the JSONL lines of a fork from the source session's parsed entries
/// (upstream `_build_fork_lines`). Shared by the disk and store-backed forks.
func buildForkLines(
    entries: [[String: Any]],
    sessionID: String,
    upToMessageID: String?,
    title: String?,
    deriveTitle: () -> String?
) throws -> (sessionID: String, lines: [String]) {
    var transcript: [[String: Any]] = []
    var contentReplacements: [Any] = []
    for object in entries {
        guard let type = object["type"] as? String else { continue }
        if forkTranscriptTypes.contains(type), object["uuid"] is String {
            transcript.append(object)
        } else if type == "content-replacement",
                  object["sessionId"] as? String == sessionID,
                  let replacements = object["replacements"] as? [Any] {
            contentReplacements.append(contentsOf: replacements)
        }
    }

    transcript.removeAll { $0["isSidechain"] as? Bool == true }
    guard !transcript.isEmpty else {
        throw ClaudeAgentError.invalidArgument("Session \(sessionID) has no messages to fork")
    }
    if let upToMessageID, !upToMessageID.isEmpty {
        guard let cutoff = transcript.firstIndex(where: { $0["uuid"] as? String == upToMessageID }) else {
            throw ClaudeAgentError.invalidArgument("Message \(upToMessageID) not found in session \(sessionID)")
        }
        transcript = Array(transcript[...cutoff])
    }

    var uuidMapping: [String: String] = [:]
    var byUUID: [String: [String: Any]] = [:]
    for entry in transcript {
        let uuid = entry["uuid"] as! String
        uuidMapping[uuid] = UUID().uuidString.lowercased()
        byUUID[uuid] = entry
    }
    // Progress entries are not written; parents skip over them.
    let writable = transcript.filter { $0["type"] as? String != "progress" }
    guard !writable.isEmpty else {
        throw ClaudeAgentError.invalidArgument("Session \(sessionID) has no messages to fork")
    }

    let forkedSessionID = UUID().uuidString.lowercased()
    let now = iso8601Now()
    var lines: [String] = []
    for (index, original) in writable.enumerated() {
        let originalUUID = original["uuid"] as! String
        var newParentUUID: String?
        var parentID = original["parentUuid"] as? String
        while let currentParent = parentID, let parent = byUUID[currentParent] {
            if parent["type"] as? String != "progress" {
                newParentUUID = uuidMapping[currentParent]
                break
            }
            parentID = parent["parentUuid"] as? String
        }
        var forked = original
        forked["uuid"] = uuidMapping[originalUUID]
        forked["parentUuid"] = newParentUUID ?? NSNull()
        if let logicalParent = original["logicalParentUuid"] as? String {
            forked["logicalParentUuid"] = uuidMapping[logicalParent] ?? NSNull()
        } else {
            forked["logicalParentUuid"] = original["logicalParentUuid"] ?? NSNull()
        }
        forked["sessionId"] = forkedSessionID
        forked["timestamp"] = index == writable.count - 1 ? now : (original["timestamp"] ?? now)
        forked["isSidechain"] = false
        forked["forkedFrom"] = ["sessionId": sessionID, "messageUuid": originalUUID]
        for key in ["teamName", "agentName", "slug", "sourceToolAssistantUUID"] {
            forked.removeValue(forKey: key)
        }
        lines.append(try jsonLine(forked))
    }

    if !contentReplacements.isEmpty {
        lines.append(try jsonLine([
            "type": "content-replacement",
            "sessionId": forkedSessionID,
            "replacements": contentReplacements,
            "uuid": UUID().uuidString.lowercased(),
            "timestamp": now,
        ]))
    }

    var forkTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
    if forkTitle?.isEmpty ?? true {
        forkTitle = "\(deriveTitle() ?? "Forked session") (fork)"
    }
    lines.append(
        "{\"type\":\"custom-title\",\"sessionId\":\(try jsonStringLiteral(forkedSessionID)),\"customTitle\":\(try jsonStringLiteral(forkTitle!)),\"uuid\":\(try jsonStringLiteral(UUID().uuidString.lowercased())),\"timestamp\":\(try jsonStringLiteral(now))}"
    )

    return (forkedSessionID, lines)
}

// MARK: Helpers

private func validateSessionIDForMutation(_ sessionID: String) throws {
    guard isValidSessionUUID(sessionID) else {
        throw ClaudeAgentError.invalidArgument("Invalid sessionID: \(sessionID)")
    }
}

private func sessionNotFoundMessage(_ sessionID: String, _ directory: String?) -> String {
    "Session \(sessionID) not found" + (directory.map { " in project directory for \($0)" } ?? "")
}

/// Appends to the first non-empty session file found (project directory and
/// its worktrees, or every project when `directory` is nil).
private func appendToSession(sessionID: String, line: String, directory: String?) async throws {
    guard let url = await resolveSessionFileURL(sessionID: sessionID, directory: directory) else {
        throw ClaudeAgentError.sessionNotFound(
            directory == nil
                ? "Session \(sessionID) not found in any project directory"
                : sessionNotFoundMessage(sessionID, directory)
        )
    }
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(line.utf8))
}

private func jsonStringLiteral(_ value: String) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])
    return String(decoding: data, as: UTF8.self)
}

private func jsonLine(_ object: [String: Any]) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
    return String(decoding: data, as: UTF8.self)
}

private func iso8601Now() -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: Date())
}

/// NFKC-normalizes and strips format, private-use and unassigned characters
/// (zero-width, directional and BOM characters among them), repeating until
/// the value is stable, like upstream's tag sanitizer.
func sanitizeUnicode(_ value: String) -> String {
    var current = value
    for _ in 0..<10 {
        let previous = current
        current = current.precomposedStringWithCompatibilityMapping
        let scalars = current.unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .format, .privateUse, .unassigned:
                return false
            default:
                break
            }
            switch scalar.value {
            case 0x200B...0x200F, 0x202A...0x202E, 0x2066...0x2069, 0xFEFF, 0xE000...0xF8FF:
                return false
            default:
                return true
            }
        }
        current = String(String.UnicodeScalarView(scalars))
        if current == previous {
            break
        }
    }
    return current
}
