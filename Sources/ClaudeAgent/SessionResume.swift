import Foundation
import Subprocess

/// A session loaded from a ``SessionStore`` into a temporary config directory
/// so the CLI can resume it (upstream `MaterializedResume`).
struct MaterializedResume: Sendable {
    let configDirectory: URL
    let resumeSessionID: String

    var projectsDirectory: URL { configDirectory.appendingPathComponent("projects", isDirectory: true) }

    func cleanup() {
        try? FileManager.default.removeItem(at: configDirectory)
    }
}

/// Rejects option combinations that cannot work with a session store.
func validateSessionStoreOptions(_ options: ClaudeAgentOptions) throws {
    guard options.sessionStore != nil else { return }
    if options.enableFileCheckpointing {
        throw ClaudeAgentError.invalidArgument(
            "sessionStore cannot be combined with enableFileCheckpointing: checkpoints are local-disk only and would diverge from the mirrored transcript."
        )
    }
}

/// For `resume` / `continueConversation` with a store: loads the session into
/// a temporary `CLAUDE_CONFIG_DIR` (transcript, subagent transcripts and
/// sidecars, plus auth and settings files) and returns it, or nil when there
/// is nothing to load. Store failures and timeouts throw.
func materializeResumeSession(_ options: ClaudeAgentOptions) async throws -> MaterializedResume? {
    guard let store = options.sessionStore, options.resume != nil || options.continueConversation else { return nil }
    // Clamped so huge values cannot overflow; 0 disables the deadline.
    let timeout = UInt64(min(max(options.loadTimeoutMS, 0), Int(Int32.max))) * 1_000_000
    let projectKey = ClaudeAgent.projectKey(forDirectory: options.cwd)

    let resolved: (sessionID: String, entries: [SessionStoreEntry])?
    if let resume = options.resume {
        guard isValidSessionUUID(resume) else { return nil }
        resolved = try await loadCandidate(store, projectKey: projectKey, sessionID: resume, timeout: timeout)
    } else {
        resolved = try await resolveContinueCandidate(store, projectKey: projectKey, timeout: timeout)
    }
    guard let resolved else { return nil }

    let base = FileManager.default.temporaryDirectory.appendingPathComponent("claude-resume-\(UUID().uuidString)", isDirectory: true)
    do {
        // Owner-only from the start: credentials are copied in below.
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let projectDirectory = base.appendingPathComponent("projects", isDirectory: true).appendingPathComponent(projectKey, isDirectory: true)
        try FileManager.default.createDirectory(at: projectDirectory, withIntermediateDirectories: true)
        try writeJSONL(resolved.entries, to: projectDirectory.appendingPathComponent("\(resolved.sessionID).jsonl"))
        await copyAuthFiles(to: base, optionEnvironment: options.env)
        try await materializeSubkeys(
            store,
            projectDirectory: projectDirectory,
            projectKey: projectKey,
            sessionID: resolved.sessionID,
            timeout: timeout
        )
    } catch {
        try? FileManager.default.removeItem(at: base)
        throw error
    }
    return MaterializedResume(configDirectory: base, resumeSessionID: resolved.sessionID)
}

private func withStoreTimeout<T: Sendable>(
    _ what: String,
    timeout: UInt64,
    _ operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    do {
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            if timeout > 0 {
                group.addTask {
                    try await Task.sleep(nanoseconds: timeout)
                    throw MirrorTimeoutError()
                }
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    } catch is MirrorTimeoutError {
        throw ClaudeAgentError.connectionFailed("\(what) timed out after \(timeout / 1_000_000)ms during resume materialization")
    } catch let error as CancellationError {
        throw error
    } catch {
        throw ClaudeAgentError.connectionFailed("\(what) failed during resume materialization: \(error.localizedDescription)")
    }
}

private func loadCandidate(
    _ store: any SessionStore,
    projectKey: String,
    sessionID: String,
    timeout: UInt64
) async throws -> (sessionID: String, entries: [SessionStoreEntry])? {
    let entries = try await withStoreTimeout("SessionStore.load() for session \(sessionID)", timeout: timeout) {
        try await store.load(SessionKey(projectKey: projectKey, sessionID: sessionID))
    }
    guard let entries, !entries.isEmpty else { return nil }
    return (sessionID, entries)
}

/// Newest non-sidechain session with entries, for `continueConversation`.
private func resolveContinueCandidate(
    _ store: any SessionStore,
    projectKey: String,
    timeout: UInt64
) async throws -> (sessionID: String, entries: [SessionStoreEntry])? {
    let listing = try await withStoreTimeout("SessionStore.listSessions()", timeout: timeout) {
        try await store.listSessions(projectKey: projectKey)
    }
    guard let listing else {
        throw ClaudeAgentError.invalidArgument("continueConversation with sessionStore requires the store to implement listSessions.")
    }
    for candidate in listing.sorted(by: { $0.mtime > $1.mtime }) where isValidSessionUUID(candidate.sessionID) {
        guard let loaded = try await loadCandidate(store, projectKey: projectKey, sessionID: candidate.sessionID, timeout: timeout) else {
            continue
        }
        if loaded.entries.first?["isSidechain"]?.boolValue == true {
            continue
        }
        return loaded
    }
    return nil
}

private func materializeSubkeys(
    _ store: any SessionStore,
    projectDirectory: URL,
    projectKey: String,
    sessionID: String,
    timeout: UInt64
) async throws {
    let sessionDirectory = projectDirectory.appendingPathComponent(sessionID, isDirectory: true)
    let subkeys = try await withStoreTimeout("SessionStore.listSubkeys() for session \(sessionID)", timeout: timeout) {
        try await store.listSubkeys(SessionListSubkeysKey(projectKey: projectKey, sessionID: sessionID))
    }
    for subpath in subkeys ?? [] where isSafeSubpath(subpath, sessionDirectory: sessionDirectory) {
        let key = SessionKey(projectKey: projectKey, sessionID: sessionID, subpath: subpath)
        let entries = try await withStoreTimeout("SessionStore.load() for session \(sessionID) subpath \(subpath)", timeout: timeout) {
            try await store.load(key)
        }
        guard let entries, !entries.isEmpty else { continue }
        let (metadata, transcript) = splitAgentMetadata(entries)
        let target = sessionDirectory.appendingPathComponent(subpath)
        let subFile = target.deletingLastPathComponent().appendingPathComponent(target.lastPathComponent + ".jsonl")
        if !transcript.isEmpty {
            try writeJSONL(transcript, to: subFile)
        }
        if var metadata {
            metadata.removeValue(forKey: "type")
            let metaFile = subFile.deletingLastPathComponent().appendingPathComponent(target.lastPathComponent + ".meta.json")
            try FileManager.default.createDirectory(at: metaFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: metadata.mapValues(\.foundationValue)).write(to: metaFile)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: metaFile.path)
        }
    }
}

/// Relative, without `.`/`..` segments or NUL, and resolving inside the session directory.
func isSafeSubpath(_ subpath: String, sessionDirectory: URL) -> Bool {
    guard !subpath.isEmpty, !subpath.hasPrefix("/"), !subpath.hasPrefix("\\"), !subpath.contains("\u{0}") else { return false }
    // Windows drive letters such as `C:`.
    if subpath.count >= 2, subpath[subpath.index(after: subpath.startIndex)] == ":" { return false }
    let segments = subpath.split(whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init)
    guard !segments.contains(where: { $0 == "." || $0 == ".." }) else { return false }
    let target = sessionDirectory.appendingPathComponent(subpath).standardizedFileURL.path
    return target.hasPrefix(sessionDirectory.standardizedFileURL.path + "/")
}

private func writeJSONL(_ entries: [SessionStoreEntry], to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    var data = Data()
    for entry in entries {
        data.append(try JSONSerialization.data(withJSONObject: entry.mapValues(\.foundationValue), options: [.withoutEscapingSlashes]))
        data.append(0x0A)
    }
    try data.write(to: url)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
}

// MARK: - Auth and settings

/// Copies what the CLI needs to authenticate and behave the same in the
/// temporary config directory: credentials (refresh token removed), the
/// macOS keychain credentials when nothing else applies, `.claude.json`, and
/// settings files without plugin and config-dir entries.
private func copyAuthFiles(to base: URL, optionEnvironment: [String: String]) async {
    let environment = ProcessInfo.processInfo.environment
    let callerConfigDirectory = optionEnvironment["CLAUDE_CONFIG_DIR"] ?? environment["CLAUDE_CONFIG_DIR"]
    let home = FileManager.default.homeDirectoryForCurrentUser
    let sourceDirectory = callerConfigDirectory.map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".claude")

    var credentials = readRegularFile(sourceDirectory.appendingPathComponent(".credentials.json")).map { String(decoding: $0, as: UTF8.self) }
    let hasAPIKey = (optionEnvironment["ANTHROPIC_API_KEY"] ?? environment["ANTHROPIC_API_KEY"]).map { !$0.isEmpty } ?? false
    let hasOAuthToken = (optionEnvironment["CLAUDE_CODE_OAUTH_TOKEN"] ?? environment["CLAUDE_CODE_OAUTH_TOKEN"]).map { !$0.isEmpty } ?? false
    if callerConfigDirectory == nil, !hasAPIKey, !hasOAuthToken, let keychain = await readKeychainCredentials() {
        credentials = keychain
    }
    if let credentials {
        writePrivate(Data(redactRefreshToken(credentials).utf8), to: base.appendingPathComponent(".credentials.json"))
    }

    let claudeJSON = callerConfigDirectory.map { URL(fileURLWithPath: $0).appendingPathComponent(".claude.json") } ?? home.appendingPathComponent(".claude.json")
    if let data = readRegularFile(claudeJSON) {
        writePrivate(data, to: base.appendingPathComponent(".claude.json"))
    }
    for name in ["settings.json", "cowork_settings.json"] {
        if let data = readRegularFile(sourceDirectory.appendingPathComponent(name)) {
            writePrivate(stripSettingsForResume(data), to: base.appendingPathComponent(name))
        }
    }
}

private func readRegularFile(_ url: URL) -> Data? {
    guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
    return try? Data(contentsOf: url)
}

private func writePrivate(_ data: Data, to url: URL) {
    guard (try? data.write(to: url)) != nil else {
        try? FileManager.default.removeItem(at: url)
        return
    }
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
}

/// The resumed CLI must not refresh (and so rotate) the caller's OAuth token.
func redactRefreshToken(_ credentials: String) -> String {
    guard var object = (try? JSONSerialization.jsonObject(with: Data(credentials.utf8))) as? [String: Any],
          var oauth = object["claudeAiOauth"] as? [String: Any],
          oauth["refreshToken"] != nil
    else { return credentials }
    oauth.removeValue(forKey: "refreshToken")
    object["claudeAiOauth"] = oauth
    return (try? JSONSerialization.data(withJSONObject: object)).map { String(decoding: $0, as: UTF8.self) } ?? credentials
}

/// Drops `enabledPlugins`, `extraKnownMarketplaces` and `env.CLAUDE_CONFIG_DIR`.
func stripSettingsForResume(_ data: Data) -> Data {
    var content = data
    if content.starts(with: [0xEF, 0xBB, 0xBF]) { content = content.dropFirst(3) }
    guard var object = (try? JSONSerialization.jsonObject(with: content)) as? [String: Any] else { return data }
    var stripped = false
    for key in ["enabledPlugins", "extraKnownMarketplaces"] where object[key] != nil {
        object.removeValue(forKey: key)
        stripped = true
    }
    if var env = object["env"] as? [String: Any], env["CLAUDE_CONFIG_DIR"] != nil {
        env.removeValue(forKey: "CLAUDE_CONFIG_DIR")
        object["env"] = env
        stripped = true
    }
    guard stripped else { return data }
    return (try? JSONSerialization.data(withJSONObject: object)) ?? data
}

private func readKeychainCredentials() async -> String? {
    #if os(macOS)
    let user = ProcessInfo.processInfo.environment["USER"] ?? NSUserName()
    guard let result = try? await Subprocess.run(
        .path("/usr/bin/security"),
        arguments: ["find-generic-password", "-a", user, "-w", "-s", "Claude Code-credentials"],
        output: .string(limit: 1 << 20),
        error: .discarded
    ), result.terminationStatus.isSuccess else {
        return nil
    }
    let output = result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
    return output.isEmpty ? nil : output
    #else
    return nil
    #endif
}
