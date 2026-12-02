import Foundation
import Testing
@testable import ClaudeAgent

private struct StoreFailure: LocalizedError {
    var errorDescription: String? { "store offline" }
}

/// Supports only the required methods, and can fail appends.
private actor MinimalStore: SessionStore {
    var entries: [SessionKey: [SessionStoreEntry]] = [:]
    var appendAttempts = 0
    let failAppends: Bool

    init(failAppends: Bool = false) {
        self.failAppends = failAppends
    }

    func append(_ entries: [SessionStoreEntry], for key: SessionKey) async throws {
        appendAttempts += 1
        if failAppends { throw StoreFailure() }
        self.entries[key, default: []].append(contentsOf: entries)
    }

    func load(_ key: SessionKey) async throws -> [SessionStoreEntry]? {
        entries[key]
    }
}

private func jsonEntry(_ json: String) -> SessionStoreEntry {
    try! JSONDecoder().decode(SessionStoreEntry.self, from: Data(json.utf8))
}

private let sid = "99999999-0000-0000-0000-000000000001"

private func sampleEntries(_ id: String = sid) -> [SessionStoreEntry] {
    [
        jsonEntry(#"{"type":"user","uuid":"aaaaaaaa-1111-0000-0000-000000000001","parentUuid":null,"sessionId":"\#(id)","timestamp":"2026-11-30T10:00:00.000Z","cwd":"/work","message":{"role":"user","content":"Plan the trip"}}"#),
        jsonEntry(#"{"type":"assistant","uuid":"aaaaaaaa-1111-0000-0000-000000000002","parentUuid":"aaaaaaaa-1111-0000-0000-000000000001","sessionId":"\#(id)","timestamp":"2026-11-30T10:00:01.000Z","message":{"role":"assistant","content":"Sure"}}"#),
    ]
}

@Suite
struct SessionStoreTests {
    @Test
    func inMemoryStoreAppendsListsSummarizesAndCascadesDeletes() async throws {
        let store = InMemorySessionStore()
        let main = SessionKey(projectKey: "proj", sessionID: sid)
        let sub = SessionKey(projectKey: "proj", sessionID: sid, subpath: "subagents/agent-x")
        try await store.append(sampleEntries(), for: main)
        try await store.append([jsonEntry(#"{"type":"tag","tag":"trip"}"#)], for: main)
        try await store.append([jsonEntry(#"{"type":"user","uuid":"s1","message":{"role":"user","content":"sub"}}"#)], for: sub)

        #expect(try await store.load(main)?.count == 3)
        #expect(try await store.listSessions(projectKey: "proj")?.map(\.sessionID) == [sid])
        #expect(try await store.listSubkeys(SessionListSubkeysKey(projectKey: "proj", sessionID: sid)) == ["subagents/agent-x"])
        #expect(await store.size == 1)

        let summary = try #require(try await store.listSessionSummaries(projectKey: "proj")?.first)
        #expect(summary.data["first_prompt"] == .string("Plan the trip"))
        #expect(summary.data["tag"] == .string("trip"))
        #expect(summary.data["cwd"] == .string("/work"))

        try await store.delete(main)
        #expect(try await store.load(sub) == nil)
        #expect(try await store.listSessions(projectKey: "proj")?.isEmpty == true)
    }

    @Test
    func foldsCommandsAndTruncatesFirstPrompt() {
        let key = SessionKey(projectKey: "p", sessionID: sid)
        let long = String(repeating: "x", count: 250)
        let summary = ClaudeAgent.foldSessionSummary(nil, key: key, entries: [
            jsonEntry(#"{"type":"user","message":{"content":"<command-name>/review</command-name>"}}"#),
            jsonEntry(#"{"type":"user","message":{"content":"<local-command-stdout>ok</local-command-stdout>"}}"#),
            jsonEntry(#"{"type":"user","message":{"content":"\#(long)"}}"#),
            jsonEntry(#"{"type":"user","message":{"content":"later prompt"}}"#),
        ])
        #expect(summary.data["command_fallback"] == .string("/review"))
        #expect(summary.data["first_prompt"]?.stringValue == String(repeating: "x", count: 200) + "\u{2026}")
    }

    @Test
    func mapsTranscriptPathsToKeys() {
        let projects = "/tmp/cfg/projects"
        #expect(sessionKey(forFilePath: "/tmp/cfg/projects/p/\(sid).jsonl", projectsDirectory: projects) == SessionKey(projectKey: "p", sessionID: sid))
        #expect(sessionKey(forFilePath: "/tmp/cfg/projects/p/\(sid)/subagents/workflows/r1/agent-a.jsonl", projectsDirectory: projects)
            == SessionKey(projectKey: "p", sessionID: sid, subpath: "subagents/workflows/r1/agent-a"))
        #expect(sessionKey(forFilePath: "/elsewhere/p/\(sid).jsonl", projectsDirectory: projects) == nil)
        #expect(sessionKey(forFilePath: "/tmp/cfg/projects/p/\(sid)/x.jsonl", projectsDirectory: projects) == nil)
    }

    @Test
    func readsSessionsBackFromAStore() async throws {
        let directory = makeTemporaryDirectory().path
        let projectKey = ClaudeAgent.projectKey(forDirectory: directory)
        let store = InMemorySessionStore()
        try await store.append(sampleEntries(), for: SessionKey(projectKey: projectKey, sessionID: sid))
        try await store.append(
            [jsonEntry(#"{"type":"agent_metadata","toolUseId":"toolu_p","parentAgentId":"root"}"#),
             jsonEntry(#"{"type":"user","uuid":"s1","message":{"role":"user","content":"sub"}}"#)],
            for: SessionKey(projectKey: projectKey, sessionID: sid, subpath: "subagents/agent-abc")
        )

        let listed = try await ClaudeAgent.listSessionsFromStore(store, directory: directory)
        #expect(listed.map(\.summary) == ["Plan the trip"])
        #expect(try await ClaudeAgent.getSessionInfoFromStore(store, sessionID: sid, directory: directory)?.firstPrompt == "Plan the trip")
        let messages = try await ClaudeAgent.getSessionMessagesFromStore(store, sessionID: sid, directory: directory)
        #expect(messages.map(\.type) == [.user, .assistant])
        #expect(try await ClaudeAgent.listSubagentsFromStore(store, sessionID: sid, directory: directory) == ["abc"])
        let sub = try await ClaudeAgent.getSubagentMessagesFromStore(store, sessionID: sid, agentID: "abc", directory: directory)
        #expect(sub.map(\.uuid) == ["s1"])
        #expect(sub.first?.parentToolUseID == "toolu_p")
        #expect(sub.first?.parentAgentID == "root")
    }

    @Test
    func listingRequiresSomeListingSupport() async throws {
        let store = MinimalStore()
        await #expect(throws: ClaudeAgentError.self) {
            _ = try await ClaudeAgent.listSessionsFromStore(store, directory: "/tmp")
        }
        await #expect(throws: ClaudeAgentError.self) {
            _ = try await ClaudeAgent.listSubagentsFromStore(store, sessionID: sid, directory: "/tmp")
        }
    }

    @Test
    func mutatesSessionsViaStore() async throws {
        let directory = makeTemporaryDirectory().path
        let projectKey = ClaudeAgent.projectKey(forDirectory: directory)
        let store = InMemorySessionStore()
        try await store.append(sampleEntries(), for: SessionKey(projectKey: projectKey, sessionID: sid))

        try await ClaudeAgent.renameSessionViaStore(store, sessionID: sid, title: "Japan", directory: directory)
        try await ClaudeAgent.tagSessionViaStore(store, sessionID: sid, tag: "travel", directory: directory)
        let info = try #require(try await ClaudeAgent.getSessionInfoFromStore(store, sessionID: sid, directory: directory))
        #expect(info.customTitle == "Japan")
        #expect(info.tag == "travel")

        let fork = try await ClaudeAgent.forkSessionViaStore(store, sessionID: sid, directory: directory)
        let forked = try await ClaudeAgent.getSessionMessagesFromStore(store, sessionID: fork.sessionID, directory: directory)
        #expect(forked.count == 2)
        #expect(forked.allSatisfy { $0.sessionID == fork.sessionID })
        #expect(try await ClaudeAgent.getSessionInfoFromStore(store, sessionID: fork.sessionID, directory: directory)?.customTitle == "Japan (fork)")

        try await ClaudeAgent.deleteSessionViaStore(store, sessionID: sid, directory: directory)
        #expect(try await store.load(SessionKey(projectKey: projectKey, sessionID: sid)) == nil)
        // Stores without delete support make this a no-op.
        try await ClaudeAgent.deleteSessionViaStore(MinimalStore(), sessionID: sid, directory: directory)
    }

    @Test
    func mirrorsTranscriptFramesIntoTheStore() async throws {
        let fixture = try #require(mockClaudeCLIPath())
        let configDirectory = makeTemporaryDirectory()
        let logURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("log")
        let store = InMemorySessionStore()
        let options = ClaudeAgentOptions(
            cliPath: fixture,
            env: ["MOCK_RESULT_AFTER_ASSISTANT": "1", "CLAUDE_CONFIG_DIR": configDirectory.path, "MOCK_LOG_PATH": logURL.path],
            skipVersionCheck: true,
            sessionStore: store
        )
        var messages: [Message] = []
        for try await message in ClaudeAgent.query(prompt: "mirror me", options: options) {
            messages.append(message)
            if case .result = message {
                // The batcher flushes before the result is delivered.
                let key = SessionKey(projectKey: "mock-project", sessionID: "11111111-2222-3333-4444-555555555555")
                #expect(await store.entries(for: key).map { $0["uuid"]?.stringValue } == ["mirror-u-1", "mirror-a-1"])
            }
        }
        #expect(messages.count == 2)
        let sub = await store.entries(for: SessionKey(projectKey: "mock-project", sessionID: "11111111-2222-3333-4444-555555555555", subpath: "subagents/agent-sub"))
        #expect(sub.count == 1)

        let argv = try #require(readMockLogEntries(at: logURL).first { $0["argv"] != nil }?["argv"]?.arrayValue).compactMap(\.stringValue)
        #expect(argv.contains("--session-mirror"))
    }

    @Test
    func reportsDroppedMirrorBatches() async throws {
        let fixture = try #require(mockClaudeCLIPath())
        let store = MinimalStore(failAppends: true)
        let options = ClaudeAgentOptions(
            cliPath: fixture,
            env: ["MOCK_RESULT_AFTER_ASSISTANT": "1", "CLAUDE_CONFIG_DIR": makeTemporaryDirectory().path],
            skipVersionCheck: true,
            sessionStore: store,
            sessionStoreFlush: .eager
        )
        var errors: [MirrorErrorMessage] = []
        for try await message in ClaudeAgent.query(prompt: "fail", options: options) {
            if case let .mirrorError(error) = message {
                errors.append(error)
            }
        }
        #expect(!errors.isEmpty)
        #expect(errors.first?.error == "store offline")
        #expect(errors.first?.key?.projectKey == "mock-project")
        // Three attempts per dropped batch.
        #expect(await store.appendAttempts >= 3)
    }

    @Test
    func resumesFromAStoreThroughAMaterializedConfigDirectory() async throws {
        let fixture = try #require(mockClaudeCLIPath())
        let workspace = makeTemporaryDirectory().path
        let projectKey = ClaudeAgent.projectKey(forDirectory: workspace)
        let logURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("log")
        let store = InMemorySessionStore()
        try await store.append(sampleEntries(), for: SessionKey(projectKey: projectKey, sessionID: sid))
        try await store.append(
            [jsonEntry(#"{"type":"agent_metadata","toolUseId":"toolu_p"}"#), jsonEntry(#"{"type":"user","uuid":"s1","message":{"role":"user","content":"sub"}}"#)],
            for: SessionKey(projectKey: projectKey, sessionID: sid, subpath: "subagents/agent-abc")
        )
        try await store.append(sampleEntries(), for: SessionKey(projectKey: projectKey, sessionID: sid, subpath: "../escape"))

        let options = ClaudeAgentOptions(
            cliPath: fixture,
            cwd: workspace,
            continueConversation: true,
            // An empty caller config dir keeps the test away from the real ~/.claude.
            env: ["MOCK_RESULT_AFTER_ASSISTANT": "1", "MOCK_LOG_PATH": logURL.path, "CLAUDE_CONFIG_DIR": makeTemporaryDirectory().path],
            skipVersionCheck: true,
            sessionStore: store
        )
        for try await _ in ClaudeAgent.query(prompt: "resume", options: options) {}

        let entries = try readMockLogEntries(at: logURL)
        let argv = try #require(entries.first { $0["argv"] != nil }?["argv"]?.arrayValue).compactMap(\.stringValue)
        #expect(argv.contains("--resume=\(sid)"))
        #expect(!argv.contains("--continue"))
        let resume = try #require(entries.first { $0["resume"] != nil }?["resume"]?.objectValue)
        let files = resume["files"]?.arrayValue?.compactMap(\.stringValue) ?? []
        #expect(files.contains("\(projectKey)/\(sid).jsonl"))
        #expect(files.contains("\(projectKey)/\(sid)/subagents/agent-abc.jsonl"))
        #expect(files.contains("\(projectKey)/\(sid)/subagents/agent-abc.meta.json"))
        #expect(!files.contains { $0.contains("escape") })
    }

    @Test
    func rejectsFileCheckpointingWithAStore() async throws {
        let fixture = try #require(mockClaudeCLIPath())
        let options = ClaudeAgentOptions(cliPath: fixture, enableFileCheckpointing: true, skipVersionCheck: true, sessionStore: InMemorySessionStore())
        await #expect(throws: ClaudeAgentError.self) {
            for try await _ in ClaudeAgent.query(prompt: "x", options: options) {}
        }
    }

    @Test
    func redactsRefreshTokensAndStripsResumeSettings() throws {
        let redacted = redactRefreshToken(#"{"claudeAiOauth":{"accessToken":"a","refreshToken":"r"}}"#)
        #expect(!redacted.contains("refreshToken"))
        #expect(redacted.contains("accessToken"))

        let stripped = stripSettingsForResume(Data(#"{"enabledPlugins":{"x":true},"model":"opus","env":{"CLAUDE_CONFIG_DIR":"/x","A":"1"}}"#.utf8))
        let object = try #require(try JSONSerialization.jsonObject(with: stripped) as? [String: Any])
        #expect(object["enabledPlugins"] == nil)
        #expect(object["model"] as? String == "opus")
        #expect((object["env"] as? [String: String]) == ["A": "1"])
    }
}

// Disk-backed import changes CLAUDE_CONFIG_DIR, so it joins the serialized suite.
extension SessionHelperTests {
    @Test
    func importsALocalSessionIntoAStore() async throws {
        let configRoot = makeTemporaryDirectory()
        let projectPath = makeTemporaryDirectory().path
        try await withEnvironment("CLAUDE_CONFIG_DIR", configRoot.path) {
            let projectDir = try makeSessionProjectDirectory(configRoot: configRoot, projectPath: projectPath)
            let lines = sampleEntries().map { entriesToJSONL([$0]) }.joined()
            try lines.write(to: projectDir.appendingPathComponent("\(sid).jsonl"), atomically: true, encoding: .utf8)
            let subagents = projectDir.appendingPathComponent("\(sid)/subagents", isDirectory: true)
            try FileManager.default.createDirectory(at: subagents, withIntermediateDirectories: true)
            try #"{"type":"user","uuid":"s1","message":{"role":"user","content":"sub"}}"#.appending("\n").write(to: subagents.appendingPathComponent("agent-abc.jsonl"), atomically: true, encoding: .utf8)
            try #"{"toolUseId":"toolu_p","type":"stray"}"#.write(to: subagents.appendingPathComponent("agent-abc.meta.json"), atomically: true, encoding: .utf8)

            let store = InMemorySessionStore()
            try await ClaudeAgent.importSessionToStore(sessionID: sid, store: store, directory: projectPath, batchSize: 1)

            let projectKey = projectDir.lastPathComponent
            #expect(await store.entries(for: SessionKey(projectKey: projectKey, sessionID: sid)).count == 2)
            let sub = await store.entries(for: SessionKey(projectKey: projectKey, sessionID: sid, subpath: "subagents/agent-abc"))
            #expect(sub.count == 2)
            #expect(sub.last?["type"] == .string("agent_metadata"))
            #expect(sub.last?["toolUseId"] == .string("toolu_p"))

            await #expect(throws: ClaudeAgentError.self) {
                try await ClaudeAgent.importSessionToStore(sessionID: "99999999-0000-0000-0000-00000000000f", store: store, directory: projectPath)
            }
        }
    }
}

@Suite
struct SessionStoreConformanceTests {
    @Test
    func inMemoryStorePassesConformance() async throws {
        try await SessionStoreConformance.run { InMemorySessionStore() }
    }

    @Test
    func minimalStorePassesRequiredContracts() async throws {
        try await SessionStoreConformance.run(skipOptional: [.delete]) { MinimalStore() }
    }

    @Test
    func brokenStoreFails() async throws {
        actor ReversingStore: SessionStore {
            var entries: [SessionKey: [SessionStoreEntry]] = [:]
            func append(_ new: [SessionStoreEntry], for key: SessionKey) async throws {
                entries[key, default: []].insert(contentsOf: new.reversed(), at: 0)
            }
            func load(_ key: SessionKey) async throws -> [SessionStoreEntry]? { entries[key] }
        }
        await #expect(throws: SessionStoreConformanceFailure.self) {
            try await SessionStoreConformance.run(skipOptional: [.delete]) { ReversingStore() }
        }
    }
}

@Suite
struct SessionStoreReviewFixTests {
    @Test
    func projectKeysReplaceNonASCIICharactersLikeTheCLI() {
        #expect(sanitizePath("/work/caf\u{00E9}") == "-work-caf-")
        #expect(sanitizePath("/work/日本") == "-work---")
    }

    @Test
    func jsonlLinesHandleCRLF() {
        #expect(jsonlLines("{\"a\":1}\r\n{\"b\":\"x\u{2028}y\"}\r\n\n") == ["{\"a\":1}", "{\"b\":\"x\u{2028}y\"}"])
    }
}
