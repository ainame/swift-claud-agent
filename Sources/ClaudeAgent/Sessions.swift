import Foundation

private let sessionUUIDPattern = try! NSRegularExpression(pattern: "^[0-9a-fA-F-]{36}$")

extension ClaudeAgent {
    public static func listSessions(
        directory: String? = nil,
        limit: Int? = nil,
        includeWorktrees: Bool = true
    ) -> [SDKSessionInfo] {
        listSessionsImpl(directory: directory, limit: limit, includeWorktrees: includeWorktrees)
    }

    public static func getSessionMessages(
        sessionID: String,
        directory: String? = nil,
        limit: Int? = nil,
        offset: Int = 0
    ) -> [SessionTranscriptMessage] {
        getSessionMessagesImpl(sessionID: sessionID, directory: directory, limit: limit, offset: offset)
    }
}

@available(*, deprecated, message: "Use ClaudeAgent.listSessions(directory:limit:includeWorktrees:) instead.")
public func listSessions(
    directory: String? = nil,
    limit: Int? = nil,
    includeWorktrees: Bool = true
) -> [SDKSessionInfo] {
    ClaudeAgent.listSessions(directory: directory, limit: limit, includeWorktrees: includeWorktrees)
}

@available(*, deprecated, message: "Use ClaudeAgent.getSessionMessages(sessionID:directory:limit:offset:) instead.")
public func getSessionMessages(
    sessionID: String,
    directory: String? = nil,
    limit: Int? = nil,
    offset: Int = 0
) -> [SessionTranscriptMessage] {
    ClaudeAgent.getSessionMessages(sessionID: sessionID, directory: directory, limit: limit, offset: offset)
}

func listSessionsImpl(
    directory: String? = nil,
    limit: Int? = nil,
    includeWorktrees: Bool = true
) -> [SDKSessionInfo] {
    let projectDirectories: [(path: String?, url: URL)] = {
        if let directory {
            let canonical = canonicalizePath(directory)
            var urls: [URL] = []
            if let url = findProjectDirectory(for: canonical) {
                urls.append(url)
            }
            if includeWorktrees {
                for worktree in gitWorktreePaths(cwd: canonical) where worktree != canonical {
                    if let url = findProjectDirectory(for: worktree), !urls.contains(url) {
                        urls.append(url)
                    }
                }
            }
            return urls.map { (canonical, $0) }
        }

        let base = projectsDirectory()
        let urls = (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? []
        return urls.map { (nil, $0) }
    }()

    var sessions: [SDKSessionInfo] = []
    for (path, projectDirectory) in projectDirectories {
        sessions.append(contentsOf: readSessions(from: projectDirectory, projectPath: path))
    }

    var deduped: [String: SDKSessionInfo] = [:]
    for session in sessions {
        if let existing = deduped[session.sessionID], existing.lastModified > session.lastModified {
            continue
        }
        deduped[session.sessionID] = session
    }

    let sorted = deduped.values.sorted { $0.lastModified > $1.lastModified }
    if let limit, limit > 0 {
        return Array(sorted.prefix(limit))
    }
    return sorted
}

func getSessionMessagesImpl(
    sessionID: String,
    directory: String? = nil,
    limit: Int? = nil,
    offset: Int = 0
) -> [SessionTranscriptMessage] {
    guard isValidSessionUUID(sessionID), let content = readSessionFile(sessionID: sessionID, directory: directory) else {
        return []
    }

    let entries = parseTranscriptEntries(content)
    let chain = buildConversationChain(entries)
    let visible = chain.filter(isVisibleTranscriptEntry(_:)).map(makeSessionTranscriptMessage(_:))

    let sliced: ArraySlice<SessionTranscriptMessage>
    if offset > 0 {
        sliced = visible.dropFirst(offset)
    } else {
        sliced = visible[...]
    }
    if let limit, limit > 0 {
        return Array(sliced.prefix(limit))
    }
    return Array(sliced)
}

private func claudeConfigHomeDirectory() -> URL {
    if let value = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !value.isEmpty {
        return URL(fileURLWithPath: value)
    }
    return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true)
}

private func projectsDirectory() -> URL {
    claudeConfigHomeDirectory().appendingPathComponent("projects", isDirectory: true)
}

private func canonicalizePath(_ path: String) -> String {
    URL(fileURLWithPath: path).standardizedFileURL.path
}

private func sanitizePath(_ path: String) -> String {
    let sanitized = path.map { $0.isLetter || $0.isNumber ? $0 : "-" }
    let string = String(sanitized)
    if string.count <= 200 {
        return string
    }
    return "\(String(string.prefix(200)))-\(simpleHash(path))"
}

private func findProjectDirectory(for path: String) -> URL? {
    let exact = projectsDirectory().appendingPathComponent(sanitizePath(path), isDirectory: true)
    if FileManager.default.fileExists(atPath: exact.path) {
        return exact
    }
    return nil
}

private func gitWorktreePaths(cwd: String) -> [String] {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["git", "worktree", "list", "--porcelain"]
    process.currentDirectoryURL = URL(fileURLWithPath: cwd)

    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = Pipe()

    do {
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8) else { return [] }
        return output.split(separator: "\n").compactMap {
            $0.hasPrefix("worktree ") ? String($0.dropFirst("worktree ".count)) : nil
        }
    } catch {
        return []
    }
}

private func readSessions(from directory: URL, projectPath: String?) -> [SDKSessionInfo] {
    guard let entries = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles]) else {
        return []
    }

    return entries.compactMap { url in
        guard url.pathExtension == "jsonl" else { return nil }
        let sessionID = url.deletingPathExtension().lastPathComponent
        guard isValidSessionUUID(sessionID) else { return nil }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let firstLine = lines.first.map(String.init) ?? ""
        if firstLine.contains("\"isSidechain\": true") || firstLine.contains("\"isSidechain\":true") {
            return nil
        }
        let customTitle = extractLastJSONStringField(from: text, key: "customTitle")
        let firstPrompt = extractFirstPrompt(from: lines)
        let summary = customTitle ?? extractLastJSONStringField(from: text, key: "summary") ?? firstPrompt
        guard let summary, !summary.isEmpty else { return nil }

        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let lastModified = Int((values?.contentModificationDate ?? .distantPast).timeIntervalSince1970 * 1000)
        let fileSize = values?.fileSize ?? data.count

        return SDKSessionInfo(
            sessionID: sessionID,
            summary: summary,
            lastModified: lastModified,
            fileSize: fileSize,
            customTitle: customTitle,
            firstPrompt: firstPrompt,
            gitBranch: extractLastJSONStringField(from: text, key: "gitBranch"),
            cwd: extractJSONStringField(from: firstLine, key: "cwd") ?? projectPath
        )
    }
}

private func extractJSONStringField(from text: String, key: String) -> String? {
    if let data = text.data(using: .utf8),
       let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
       let value = object[key] as? String {
        return value
    }
    guard let range = text.range(of: "\"\(key)\":") ?? text.range(of: "\"\(key)\" :") else { return nil }
    let suffix = text[range.upperBound...]
    guard let firstQuote = suffix.firstIndex(of: "\"") else { return nil }
    let afterQuote = suffix.index(after: firstQuote)
    guard let endQuote = suffix[afterQuote...].firstIndex(of: "\"") else { return nil }
    return decodeJSONStringLiteralContents(String(suffix[afterQuote..<endQuote]))
}

private func extractLastJSONStringField(from text: String, key: String) -> String? {
    let pattern = "\"\(NSRegularExpression.escapedPattern(for: key))\"\\s*:\\s*\"([^\"]*)\""
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
    let nsRange = NSRange(text.startIndex..., in: text)
    let matches = regex.matches(in: text, range: nsRange)
    guard let match = matches.last, let range = Range(match.range(at: 1), in: text) else { return nil }
    return decodeJSONStringLiteralContents(String(text[range]))
}

private func extractFirstPrompt(from lines: [Substring]) -> String? {
    for line in lines {
        guard line.contains("\"type\":\"user\"") || line.contains("\"type\": \"user\"") else { continue }
        guard !line.contains("\"tool_result\""),
              !line.contains("\"isMeta\":true"),
              !line.contains("\"isMeta\": true"),
              !line.contains("\"isCompactSummary\":true"),
              !line.contains("\"isCompactSummary\": true") else { continue }
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = object["message"] as? [String: Any]
        else {
            continue
        }

        if let content = message["content"] as? String, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return content
        }
        if let blocks = message["content"] as? [[String: Any]] {
            let texts = blocks.compactMap { block -> String? in
                guard block["type"] as? String == "text" else { return nil }
                return block["text"] as? String
            }
            if let first = texts.first, !first.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return first
            }
        }
    }
    return nil
}

private typealias TranscriptEntry = [String: JSONValue]

private func readSessionFile(sessionID: String, directory: String?) -> String? {
    let fileName = "\(sessionID).jsonl"
    if let directory, let projectDirectory = findProjectDirectory(for: canonicalizePath(directory)) {
        let url = projectDirectory.appendingPathComponent(fileName)
        return try? String(contentsOf: url, encoding: .utf8)
    }

    let base = projectsDirectory()
    let projectDirectories = (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? []
    for projectDirectory in projectDirectories {
        let url = projectDirectory.appendingPathComponent(fileName)
        if let content = try? String(contentsOf: url, encoding: .utf8) {
            return content
        }
    }
    return nil
}

private func parseTranscriptEntries(_ content: String) -> [TranscriptEntry] {
    content
        .split(separator: "\n")
        .compactMap { line in
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                return nil
            }
            return try? object.mapValues(JSONValue.init(any:))
        }
        .filter { entry in
            guard let type = entry["type"]?.stringValue else { return false }
            return ["user", "assistant", "progress", "system", "attachment"].contains(type) && entry["uuid"]?.stringValue != nil
        }
}

private func buildConversationChain(_ entries: [TranscriptEntry]) -> [TranscriptEntry] {
    guard !entries.isEmpty else { return [] }
    let byUUID = Dictionary(uniqueKeysWithValues: entries.compactMap { entry in
        entry["uuid"]?.stringValue.map { ($0, entry) }
    })
    let parentUUIDs = Set(entries.compactMap { $0["parentUuid"]?.stringValue })
    let terminals = entries.filter { entry in
        guard let uuid = entry["uuid"]?.stringValue else { return false }
        return !parentUUIDs.contains(uuid)
    }
    guard let leaf = terminals.last(where: {
        let type = $0["type"]?.stringValue
        return (type == "user" || type == "assistant") && $0["isSidechain"]?.boolValue != true
    }) ?? terminals.last else {
        return []
    }

    var chain: [TranscriptEntry] = []
    var current: TranscriptEntry? = leaf
    var seen = Set<String>()
    while let entry = current, let uuid = entry["uuid"]?.stringValue, !seen.contains(uuid) {
        seen.insert(uuid)
        chain.append(entry)
        if let parentUUID = entry["parentUuid"]?.stringValue {
            current = byUUID[parentUUID]
        } else {
            current = nil
        }
    }
    return chain.reversed()
}

private func isVisibleTranscriptEntry(_ entry: TranscriptEntry) -> Bool {
    guard let type = entry["type"]?.stringValue else { return false }
    guard type == "user" || type == "assistant" else { return false }
    if entry["isMeta"]?.boolValue == true { return false }
    if entry["isSidechain"]?.boolValue == true { return false }
    if entry["teamName"] != nil { return false }
    return true
}

private func makeSessionTranscriptMessage(_ entry: TranscriptEntry) -> SessionTranscriptMessage {
    SessionTranscriptMessage(
        type: entry["type"]?.stringValue == "user" ? .user : .assistant,
        uuid: entry["uuid"]?.stringValue ?? "",
        sessionID: entry["sessionId"]?.stringValue ?? "",
        message: entry["message"] ?? .null,
        parentToolUseID: nil
    )
}

private func isValidSessionUUID(_ value: String) -> Bool {
    let range = NSRange(location: 0, length: value.utf16.count)
    return sessionUUIDPattern.firstMatch(in: value, options: [], range: range) != nil
}

private func simpleHash(_ value: String) -> String {
    var hash = Int32(0)
    for scalar in value.unicodeScalars {
        hash = (hash << 5) &- hash &+ Int32(scalar.value)
    }
    return String(abs(Int(hash)), radix: 36)
}

private func decodeJSONStringLiteralContents(_ value: String) -> String {
    let wrapped = "\"\(value)\""
    guard let data = wrapped.data(using: .utf8),
          let decoded = try? JSONSerialization.jsonObject(with: data) as? String
    else {
        return value
    }
    return decoded
}
