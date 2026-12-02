import Foundation
import Subprocess
#if canImport(System)
import System
#else
import SystemPackage
#endif

private let sessionUUIDPattern = try! NSRegularExpression(pattern: "^[0-9a-fA-F-]{36}$")

func listSessionsImpl(
    directory: String? = nil,
    limit: Int? = nil,
    offset: Int = 0,
    includeWorktrees: Bool = true
) async -> [SDKSessionInfo] {
    let targets: [(path: String?, url: URL)]
    if let directory {
        let canonical = canonicalizePath(directory)
        var urls: [URL] = []
        if let url = findProjectDirectory(for: canonical) {
            urls.append(url)
        }
        if includeWorktrees {
            for worktree in await gitWorktreePaths(cwd: canonical) where worktree != canonical {
                if let url = findProjectDirectory(for: worktree), !urls.contains(url) {
                    urls.append(url)
                }
            }
        }
        targets = urls.map { (canonical, $0) }
    } else {
        targets = projectDirectories().map { (nil, $0) }
    }

    var sessions: [SDKSessionInfo] = []
    for (path, projectDirectory) in targets {
        let projectSessions = await readSessions(from: projectDirectory, projectPath: path)
        sessions.append(contentsOf: projectSessions)
    }

    var deduped: [String: SDKSessionInfo] = [:]
    for session in sessions {
        if let existing = deduped[session.sessionID], existing.lastModified > session.lastModified {
            continue
        }
        deduped[session.sessionID] = session
    }

    // Session ID breaks ties so pagination is stable across calls.
    var sorted = deduped.values.sorted {
        $0.lastModified != $1.lastModified ? $0.lastModified > $1.lastModified : $0.sessionID < $1.sessionID
    }
    if offset > 0 {
        sorted = Array(sorted.dropFirst(offset))
    }
    if let limit, limit > 0 {
        return Array(sorted.prefix(limit))
    }
    return sorted
}

func getSessionInfoImpl(sessionID: String, directory: String? = nil) async -> SDKSessionInfo? {
    guard isValidSessionUUID(sessionID) else { return nil }
    let fileName = "\(sessionID).jsonl"

    if let directory {
        let canonical = canonicalizePath(directory)
        if let projectDirectory = findProjectDirectory(for: canonical),
           let info = parseSessionInfo(at: projectDirectory.appendingPathComponent(fileName), sessionID: sessionID, projectPath: canonical) {
            return info
        }
        // Worktree fallback, matching getSessionMessages.
        for worktree in await gitWorktreePaths(cwd: canonical) where worktree != canonical {
            if let projectDirectory = findProjectDirectory(for: worktree),
               let info = parseSessionInfo(at: projectDirectory.appendingPathComponent(fileName), sessionID: sessionID, projectPath: worktree) {
                return info
            }
        }
        return nil
    }

    for projectDirectory in projectDirectories() {
        if let info = parseSessionInfo(at: projectDirectory.appendingPathComponent(fileName), sessionID: sessionID, projectPath: nil) {
            return info
        }
    }
    return nil
}

func listSubagentsImpl(sessionID: String, directory: String? = nil) async -> [String] {
    guard isValidSessionUUID(sessionID),
          let subagentsDirectory = await resolveSubagentsDirectory(sessionID: sessionID, directory: directory)
    else {
        return []
    }
    return collectAgentFiles(in: subagentsDirectory).map(\.agentID)
}

func getSubagentMessagesImpl(
    sessionID: String,
    agentID: String,
    directory: String? = nil,
    limit: Int? = nil,
    offset: Int = 0
) async -> [SessionTranscriptMessage] {
    guard isValidSessionUUID(sessionID), !agentID.isEmpty,
          let subagentsDirectory = await resolveSubagentsDirectory(sessionID: sessionID, directory: directory),
          let match = collectAgentFiles(in: subagentsDirectory).first(where: { $0.agentID == agentID }),
          let content = try? String(contentsOf: match.url, encoding: .utf8),
          !content.isEmpty
    else {
        return []
    }

    // The `.meta.json` sidecar records which Agent tool_use (and, for nested
    // subagents, which parent agent) spawned this subagent. Any problem
    // reading it degrades to "no metadata".
    let metadata = readAgentMetadataSidecar(transcriptURL: match.url)
    let parentToolUseID = metadata?["toolUseId"]?.stringValue
    let parentAgentID = metadata?["parentAgentId"]?.stringValue

    let messages = buildSubagentChain(parseTranscriptEntries(content))
        .filter { ["user", "assistant"].contains($0["type"]?.stringValue) }
        .map { makeSessionTranscriptMessage($0, parentToolUseID: parentToolUseID, parentAgentID: parentAgentID) }
    let sliced = offset > 0 ? Array(messages.dropFirst(offset)) : messages
    if let limit, limit > 0 {
        return Array(sliced.prefix(limit))
    }
    return sliced
}

func getSessionMessagesImpl(
    sessionID: String,
    directory: String? = nil,
    limit: Int? = nil,
    offset: Int = 0
) async -> [SessionTranscriptMessage] {
    guard isValidSessionUUID(sessionID), let content = await readSessionFile(sessionID: sessionID, directory: directory) else {
        return []
    }

    let entries = parseTranscriptEntries(content)
    let chain = buildConversationChain(entries)
    let visible = chain.filter(isVisibleTranscriptEntry(_:)).map { makeSessionTranscriptMessage($0) }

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

func projectsDirectory() -> URL {
    claudeConfigHomeDirectory().appendingPathComponent("projects", isDirectory: true)
}

private func projectDirectories() -> [URL] {
    let urls = (try? FileManager.default.contentsOfDirectory(
        at: projectsDirectory(),
        includingPropertiesForKeys: [.isDirectoryKey]
    )) ?? []
    return urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
}

/// Resolves symlinks and normalizes to NFC, like upstream's realpath + NFC.
func canonicalizePath(_ path: String) -> String {
    URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path.precomposedStringWithCanonicalMapping
}

/// Replaces every code point outside ASCII `[a-zA-Z0-9]` with `-`, like the
/// CLI's project folder names; long names are truncated with a hash suffix.
func sanitizePath(_ path: String) -> String {
    let scalars = path.unicodeScalars.map { scalar -> Character in
        let isASCIIAlphanumeric = (0x30...0x39).contains(scalar.value) || (0x41...0x5A).contains(scalar.value) || (0x61...0x7A).contains(scalar.value)
        return isASCIIAlphanumeric ? Character(scalar) : "-"
    }
    if scalars.count <= 200 {
        return String(scalars)
    }
    return "\(String(scalars.prefix(200)))-\(simpleHash(path))"
}

/// Splits JSONL text into lines on LF only (CRLF-safe; raw U+2028 inside JSON stays intact).
func jsonlLines(_ text: String) -> [String] {
    // Split on unicode scalars: "\r\n" is a single Character, and
    // swift-corelibs-foundation's components(separatedBy:) does not split it.
    text.unicodeScalars.split(separator: "\n").compactMap { scalars in
        let line = scalars.last == "\r" ? scalars.dropLast() : scalars[...]
        return line.isEmpty ? nil : String(String.UnicodeScalarView(line))
    }
}

private func findProjectDirectory(for path: String) -> URL? {
    let exact = projectsDirectory().appendingPathComponent(sanitizePath(path), isDirectory: true)
    if FileManager.default.fileExists(atPath: exact.path) {
        return exact
    }
    return nil
}

private func gitWorktreePaths(cwd: String) async -> [String] {
    do {
        let result = try await Subprocess.run(
            .name("env"),
            arguments: ["git", "worktree", "list", "--porcelain"],
            workingDirectory: FilePath(cwd),
            output: .string(limit: 131_072),
            error: .discarded
        )
        guard result.terminationStatus.isSuccess else {
            return []
        }
        return result.standardOutput.split(separator: "\n").compactMap {
            $0.hasPrefix("worktree ") ? String($0.dropFirst("worktree ".count)) : nil
        }
    } catch {
        return []
    }
}

private func readSessions(from directory: URL, projectPath: String?) async -> [SDKSessionInfo] {
    guard let entries = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles]) else {
        return []
    }

    return entries.compactMap { url in
        guard url.pathExtension == "jsonl" else { return nil }
        let sessionID = url.deletingPathExtension().lastPathComponent
        guard isValidSessionUUID(sessionID) else { return nil }
        return parseSessionInfo(at: url, sessionID: sessionID, projectPath: projectPath)
    }
}

/// Reads one session file's metadata. Returns `nil` for missing or empty
/// files, sidechain sessions, and metadata-only sessions with no summary.
private func parseSessionInfo(at url: URL, sessionID: String, projectPath: String?) -> SDKSessionInfo? {
    guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
    let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
    let lastModified = Int((values?.contentModificationDate ?? .distantPast).timeIntervalSince1970 * 1000)
    return parseSessionInfo(
        text: String(decoding: data, as: UTF8.self),
        sessionID: sessionID,
        lastModified: lastModified,
        fileSize: values?.fileSize ?? data.count,
        projectPath: projectPath
    )
}

/// Session metadata from JSONL text (a local file or entries loaded from a store).
func parseSessionInfo(text: String, sessionID: String, lastModified: Int, fileSize: Int, projectPath: String?) -> SDKSessionInfo? {
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    let firstLine = lines.first.map(String.init) ?? ""
    if firstLine.contains("\"isSidechain\": true") || firstLine.contains("\"isSidechain\":true") {
        return nil
    }

    // Like upstream's `or` chains, empty values fall through to the next source.
    func nonEmpty(_ value: String?) -> String? { value?.isEmpty == false ? value : nil }
    // A user-set title wins over an AI-generated one.
    let customTitle = nonEmpty(extractLastJSONStringField(from: text, key: "customTitle"))
        ?? nonEmpty(extractLastJSONStringField(from: text, key: "aiTitle"))
    let firstPrompt = nonEmpty(extractFirstPrompt(from: lines))
    let summary = customTitle
        ?? nonEmpty(extractLastJSONStringField(from: text, key: "lastPrompt"))
        ?? nonEmpty(extractLastJSONStringField(from: text, key: "summary"))
        ?? firstPrompt
    guard let summary else { return nil }

    // Only `{"type":"tag"}` lines carry the session tag; a bare scan would
    // match tool inputs such as git or Docker tags.
    let tag = lines.last(where: { $0.hasPrefix("{\"type\":\"tag\"") })
        .flatMap { extractLastJSONStringField(from: String($0), key: "tag") }
        .flatMap { $0.isEmpty ? nil : $0 }

    return SDKSessionInfo(
        sessionID: sessionID,
        summary: summary,
        lastModified: lastModified,
        fileSize: fileSize,
        customTitle: customTitle,
        firstPrompt: firstPrompt,
        gitBranch: nonEmpty(extractLastJSONStringField(from: text, key: "gitBranch")),
        // The first record may be metadata without `cwd`; take the first one found.
        cwd: nonEmpty(extractFirstJSONStringField(from: text, key: "cwd")) ?? projectPath,
        tag: tag,
        createdAt: extractFirstJSONStringField(from: text, key: "timestamp").flatMap(parseISO8601Milliseconds)
    )
}

private func extractFirstJSONStringField(from text: String, key: String) -> String? {
    guard let regex = jsonStringFieldRegex(key: key),
          let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
          let range = Range(match.range(at: 1), in: text)
    else {
        return nil
    }
    return decodeJSONStringLiteralContents(String(text[range]))
}

func parseISO8601Milliseconds(_ value: String) -> Int? {
    let withFraction = ISO8601DateFormatter()
    withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    guard let date = withFraction.date(from: value) ?? plain.date(from: value) else { return nil }
    return Int((date.timeIntervalSince1970 * 1000).rounded(.down))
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

/// Matches `"key": "value"`, allowing escaped characters (such as `\\"`) in the value.
private func jsonStringFieldRegex(key: String) -> NSRegularExpression? {
    let pattern = "\"\(NSRegularExpression.escapedPattern(for: key))\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\""
    return try? NSRegularExpression(pattern: pattern)
}

func extractLastJSONStringField(from text: String, key: String) -> String? {
    guard let regex = jsonStringFieldRegex(key: key) else { return nil }
    let nsRange = NSRange(text.startIndex..., in: text)
    let matches = regex.matches(in: text, range: nsRange)
    guard let match = matches.last, let range = Range(match.range(at: 1), in: text) else { return nil }
    return decodeJSONStringLiteralContents(String(text[range]))
}

func extractFirstPrompt(from lines: [Substring]) -> String? {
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

typealias TranscriptEntry = [String: JSONValue]

private func readSessionFile(sessionID: String, directory: String?) async -> String? {
    guard let url = await resolveSessionFileURL(sessionID: sessionID, directory: directory) else { return nil }
    return try? String(contentsOf: url, encoding: .utf8)
}

/// Finds the first non-empty `<sessionID>.jsonl`: in the project directory
/// and its git worktrees when `directory` is given, otherwise in every
/// project directory.
func resolveSessionFileURL(sessionID: String, directory: String?) async -> URL? {
    let fileName = "\(sessionID).jsonl"
    func candidate(in projectDirectory: URL) -> URL? {
        let url = projectDirectory.appendingPathComponent(fileName)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return size > 0 ? url : nil
    }

    if let directory {
        let canonical = canonicalizePath(directory)
        if let projectDirectory = findProjectDirectory(for: canonical), let found = candidate(in: projectDirectory) {
            return found
        }
        for worktree in await gitWorktreePaths(cwd: canonical) where worktree != canonical {
            if let projectDirectory = findProjectDirectory(for: worktree), let found = candidate(in: projectDirectory) {
                return found
            }
        }
        return nil
    }

    for projectDirectory in projectDirectories() {
        if let found = candidate(in: projectDirectory) {
            return found
        }
    }
    return nil
}

/// `<projectDir>/<sessionID>/subagents`, next to the session file.
private func resolveSubagentsDirectory(sessionID: String, directory: String?) async -> URL? {
    guard let sessionFile = await resolveSessionFileURL(sessionID: sessionID, directory: directory) else { return nil }
    return sessionFile.deletingPathExtension().appendingPathComponent("subagents", isDirectory: true)
}

/// Recursively collects `agent-<id>.jsonl` files (they may be nested, for
/// example under `workflows/<runId>/`), visiting entries in name order.
func collectAgentFiles(in directory: URL) -> [(agentID: String, url: URL)] {
    guard let entries = try? FileManager.default.contentsOfDirectory(
        at: directory,
        includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey]
    ) else {
        return []
    }
    var results: [(agentID: String, url: URL)] = []
    for url in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
        let name = url.lastPathComponent
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
        if values?.isRegularFile == true, name.hasPrefix("agent-"), name.hasSuffix(".jsonl") {
            results.append((String(name.dropFirst("agent-".count).dropLast(".jsonl".count)), url))
        } else if values?.isDirectory == true {
            results.append(contentsOf: collectAgentFiles(in: url))
        }
    }
    return results
}

func readAgentMetadataSidecar(transcriptURL: URL) -> [String: JSONValue]? {
    let name = String(transcriptURL.lastPathComponent.dropLast(".jsonl".count)) + ".meta.json"
    let url = transcriptURL.deletingLastPathComponent().appendingPathComponent(name)
    guard let data = try? Data(contentsOf: url),
          let value = try? JSONDecoder().decode(JSONValue.self, from: data)
    else {
        return nil
    }
    return value.objectValue
}

/// Subagent transcripts are linear: walk `parentUuid` links back from the
/// last user/assistant entry.
func buildSubagentChain(_ entries: [TranscriptEntry]) -> [TranscriptEntry] {
    var byUUID: [String: TranscriptEntry] = [:]
    for entry in entries {
        if let uuid = entry["uuid"]?.stringValue {
            byUUID[uuid] = entry
        }
    }
    guard let leaf = entries.last(where: { ["user", "assistant"].contains($0["type"]?.stringValue) }) else {
        return []
    }
    var chain: [TranscriptEntry] = []
    var seen = Set<String>()
    var current: TranscriptEntry? = leaf
    while let entry = current, let uuid = entry["uuid"]?.stringValue, !seen.contains(uuid) {
        seen.insert(uuid)
        chain.append(entry)
        current = entry["parentUuid"]?.stringValue.flatMap { byUUID[$0] }
    }
    return chain.reversed()
}

func parseTranscriptEntries(_ content: String) -> [TranscriptEntry] {
    jsonlLines(content)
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

/// Rebuilds the main conversation: picks the newest main-thread user or
/// assistant leaf, walks `parentUuid` links back to the root, then restores
/// parallel tool calls and results that the single chain skips (upstream
/// `_build_conversation_chain`).
func buildConversationChain(_ entries: [TranscriptEntry]) -> [TranscriptEntry] {
    guard !entries.isEmpty else { return [] }
    var byUUID: [String: TranscriptEntry] = [:]
    var orderedUUIDs: [String] = []
    var entryIndex: [String: Int] = [:]
    for (index, entry) in entries.enumerated() {
        guard let uuid = entry["uuid"]?.stringValue else { continue }
        if byUUID[uuid] == nil {
            orderedUUIDs.append(uuid)
        }
        byUUID[uuid] = entry
        entryIndex[uuid] = index
    }
    let parentUUIDs = Set(entries.compactMap { $0["parentUuid"]?.stringValue })

    // From each terminal, walk up to the nearest user/assistant entry.
    var leaves: [TranscriptEntry] = []
    for terminal in entries where !parentUUIDs.contains(terminal["uuid"]?.stringValue ?? "") {
        var current: TranscriptEntry? = terminal
        var seen = Set<String>()
        while let entry = current, let uuid = entry["uuid"]?.stringValue, !seen.contains(uuid) {
            seen.insert(uuid)
            if ["user", "assistant"].contains(entry["type"]?.stringValue) {
                leaves.append(entry)
                break
            }
            current = entry["parentUuid"]?.stringValue.flatMap { byUUID[$0] }
        }
    }
    guard !leaves.isEmpty else { return [] }

    let mainLeaves = leaves.filter {
        $0["isSidechain"]?.boolValue != true && !isTruthy($0["teamName"]) && $0["isMeta"]?.boolValue != true
    }
    let candidates = mainLeaves.isEmpty ? leaves : mainLeaves
    let leaf = candidates.max { (entryIndex[$0["uuid"]?.stringValue ?? ""] ?? -1) < (entryIndex[$1["uuid"]?.stringValue ?? ""] ?? -1) }!

    var chain: [TranscriptEntry] = []
    var chainSeen = Set<String>()
    var current: TranscriptEntry? = leaf
    while let entry = current, let uuid = entry["uuid"]?.stringValue, !chainSeen.contains(uuid) {
        chainSeen.insert(uuid)
        chain.append(entry)
        current = entry["parentUuid"]?.stringValue.flatMap { byUUID[$0] }
    }
    chain.reverse()
    return recoverOrphanedParallelToolResults(byUUID: byUUID, orderedUUIDs: orderedUUIDs, chain: chain, seen: &chainSeen)
}

private func isTruthy(_ value: JSONValue?) -> Bool {
    switch value {
    case nil, .null?: return false
    case .bool(let flag)?: return flag
    case .string(let text)?: return !text.isEmpty
    case .number(let number)?: return number != 0
    case .array(let array)?: return !array.isEmpty
    case .object(let object)?: return !object.isEmpty
    }
}

private func assistantMessageID(_ entry: TranscriptEntry) -> String? {
    guard entry["type"]?.stringValue == "assistant",
          let id = entry["message"]?.objectValue?["id"]?.stringValue, !id.isEmpty
    else { return nil }
    return id
}

private func contentBlockIDs(_ entry: TranscriptEntry, blockType: String, idField: String) -> [String] {
    guard let content = entry["message"]?.objectValue?["content"]?.arrayValue else { return [] }
    return content.compactMap { block in
        guard let object = block.objectValue, object["type"]?.stringValue == blockType else { return nil }
        return object[idField]?.stringValue
    }
}

private func isToolResultEntry(_ entry: TranscriptEntry) -> Bool {
    guard entry["type"]?.stringValue == "user",
          let parent = entry["parentUuid"]?.stringValue, !parent.isEmpty,
          let content = entry["message"]?.objectValue?["content"]?.arrayValue
    else { return false }
    return content.contains { $0.objectValue?["type"]?.stringValue == "tool_result" }
}

private func sameWriter(_ a: TranscriptEntry, _ b: TranscriptEntry) -> Bool {
    (a["isSidechain"]?.boolValue == true) == (b["isSidechain"]?.boolValue == true)
        && a["agentId"] == b["agentId"]
}

/// Parallel tool calls are written as sibling assistant entries (one per
/// `tool_use`) sharing a message ID, each answered by its own tool-result
/// entry, but `parentUuid` links only one of them into the chain. Re-insert
/// the skipped siblings and results after the chain's anchor for that message.
private func recoverOrphanedParallelToolResults(
    byUUID: [String: TranscriptEntry],
    orderedUUIDs: [String],
    chain: [TranscriptEntry],
    seen: inout Set<String>
) -> [TranscriptEntry] {
    let chainAssistants = chain.filter { $0["type"]?.stringValue == "assistant" }
    var anchorByMessageID: [String: TranscriptEntry] = [:]
    for entry in chainAssistants {
        if let id = assistantMessageID(entry) {
            anchorByMessageID[id] = entry
        }
    }
    guard !anchorByMessageID.isEmpty else { return chain }

    var siblingsByMessageID: [String: [TranscriptEntry]] = [:]
    // nil marks a call ID claimed by different responses (ambiguous).
    var callOwner: [String: TranscriptEntry?] = [:]
    var toolResultEntries: [TranscriptEntry] = []
    for uuid in orderedUUIDs {
        guard let entry = byUUID[uuid] else { continue }
        if let messageID = assistantMessageID(entry) {
            siblingsByMessageID[messageID, default: []].append(entry)
            for callID in contentBlockIDs(entry, blockType: "tool_use", idField: "id") {
                guard let existing = callOwner[callID] else {
                    callOwner[callID] = entry
                    continue
                }
                let sameResponse = existing.map { assistantMessageID($0) == messageID } ?? false
                callOwner[callID] = sameResponse ? entry : TranscriptEntry?.none
            }
        } else if isToolResultEntry(entry) {
            toolResultEntries.append(entry)
        }
    }

    var resultsByAssistant: [String: [TranscriptEntry]] = [:]
    for result in toolResultEntries {
        resultsByAssistant[result["parentUuid"]!.stringValue!, default: []].append(result)
        if let source = result["sourceToolAssistantUUID"]?.stringValue,
           let sourceEntry = byUUID[source], sameWriter(result, sourceEntry) {
            resultsByAssistant[source, default: []].append(result)
        }
        for callID in contentBlockIDs(result, blockType: "tool_result", idField: "tool_use_id") {
            if let owner = callOwner[callID] ?? nil, sameWriter(result, owner), let ownerUUID = owner["uuid"]?.stringValue {
                resultsByAssistant[ownerUUID, default: []].append(result)
            }
        }
    }

    var answeredOnChain: Set<String>?
    var filePosition: [String: Int]?
    var processed = Set<String>()
    var inserts: [String: [TranscriptEntry]] = [:]
    for assistant in chainAssistants {
        guard let messageID = assistantMessageID(assistant), !processed.contains(messageID) else { continue }
        processed.insert(messageID)
        let group = siblingsByMessageID[messageID] ?? [assistant]
        let memberUUIDs = Set(group.compactMap { $0["uuid"]?.stringValue })
        var orphanedSiblings = group.filter { !seen.contains($0["uuid"]?.stringValue ?? "") }
        var orphanedResults: [TranscriptEntry] = []
        var strays: [TranscriptEntry] = []
        var collected = Set<String>()
        for member in group {
            for result in resultsByAssistant[member["uuid"]?.stringValue ?? ""] ?? [] {
                let uuid = result["uuid"]?.stringValue ?? ""
                if seen.contains(uuid) || collected.contains(uuid) { continue }
                collected.insert(uuid)
                if memberUUIDs.contains(result["parentUuid"]?.stringValue ?? "") {
                    orphanedResults.append(result)
                } else {
                    strays.append(result)
                }
            }
        }
        if !strays.isEmpty {
            if answeredOnChain == nil || filePosition == nil {
                answeredOnChain = Set(chain.flatMap { contentBlockIDs($0, blockType: "tool_result", idField: "tool_use_id") })
                filePosition = Dictionary(uniqueKeysWithValues: orderedUUIDs.enumerated().map { ($1, $0) })
            }
            var answered = answeredOnChain!
            for result in orphanedResults {
                answered.formUnion(contentBlockIDs(result, blockType: "tool_result", idField: "tool_use_id"))
            }
            let positions = filePosition!
            strays.sort { (positions[$0["uuid"]?.stringValue ?? ""] ?? 0) < (positions[$1["uuid"]?.stringValue ?? ""] ?? 0) }
            for result in strays {
                let callIDs = contentBlockIDs(result, blockType: "tool_result", idField: "tool_use_id")
                let answersOpenCall = callIDs.contains { callID in
                    guard !answered.contains(callID), let owner = callOwner[callID] ?? nil else { return false }
                    return memberUUIDs.contains(owner["uuid"]?.stringValue ?? "")
                }
                guard answersOpenCall else { continue }
                answered.formUnion(callIDs)
                orphanedResults.append(result)
            }
        }
        guard !orphanedSiblings.isEmpty || !orphanedResults.isEmpty else { continue }
        let timestamp: (TranscriptEntry) -> String = { $0["timestamp"]?.stringValue ?? "" }
        orphanedSiblings = stableSorted(orphanedSiblings, by: timestamp)
        orphanedResults = stableSorted(orphanedResults, by: timestamp)
        let recovered = orphanedSiblings + orphanedResults
        for entry in recovered {
            if let uuid = entry["uuid"]?.stringValue { seen.insert(uuid) }
        }
        if let anchorUUID = anchorByMessageID[messageID]?["uuid"]?.stringValue {
            inserts[anchorUUID] = recovered
        }
    }
    guard !inserts.isEmpty else { return chain }

    var result: [TranscriptEntry] = []
    for entry in chain {
        result.append(entry)
        result.append(contentsOf: inserts[entry["uuid"]?.stringValue ?? ""] ?? [])
    }
    return result
}

/// Sort that keeps the original order for equal keys, like Python's `sort`.
private func stableSorted(_ entries: [TranscriptEntry], by key: (TranscriptEntry) -> String) -> [TranscriptEntry] {
    entries.enumerated()
        .sorted { lhs, rhs in
            let (a, b) = (key(lhs.element), key(rhs.element))
            return a != b ? a < b : lhs.offset < rhs.offset
        }
        .map(\.element)
}

func isVisibleTranscriptEntry(_ entry: TranscriptEntry) -> Bool {
    guard let type = entry["type"]?.stringValue else { return false }
    guard type == "user" || type == "assistant" else { return false }
    if entry["isMeta"]?.boolValue == true { return false }
    if entry["isSidechain"]?.boolValue == true { return false }
    if isTruthy(entry["teamName"]) { return false }
    return true
}

func makeSessionTranscriptMessage(
    _ entry: TranscriptEntry,
    parentToolUseID: String? = nil,
    parentAgentID: String? = nil
) -> SessionTranscriptMessage {
    SessionTranscriptMessage(
        type: entry["type"]?.stringValue == "user" ? .user : .assistant,
        uuid: entry["uuid"]?.stringValue ?? "",
        sessionID: entry["sessionId"]?.stringValue ?? "",
        message: entry["message"] ?? .null,
        parentToolUseID: parentToolUseID,
        parentAgentID: parentAgentID
    )
}

func isValidSessionUUID(_ value: String) -> Bool {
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
          let decoded = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? String
    else {
        return value
    }
    return decoded
}
