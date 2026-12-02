import Foundation
import Testing
@testable import ClaudeAgent

// Extends the serialized suite: these tests change CLAUDE_CONFIG_DIR.
extension SessionHelperTests {
    private func writeRaw(_ lines: [String], to url: URL, modified: Date = Date(timeIntervalSince1970: 5_000)) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    }

    @Test
    func getSessionInfoReadsTitleTagAndCreatedAt() async throws {
        let configRoot = makeTemporaryDirectory()
        let projectPath = makeTemporaryDirectory().path
        let sessionID = "33333333-3333-3333-3333-333333333333"
        try await withEnvironment("CLAUDE_CONFIG_DIR", configRoot.path) {
            let projectDir = try makeSessionProjectDirectory(configRoot: configRoot, projectPath: projectPath)
            try writeRaw([
                #"{"type":"permission-mode","mode":"default"}"#,
                #"{"type":"user","uuid":"u1","sessionId":"\#(sessionID)","timestamp":"2026-11-30T10:00:00.250Z","cwd":"/work","message":{"role":"user","content":"Fix the bug"}}"#,
                #"{"type":"assistant","uuid":"a1","parentUuid":"u1","message":{"role":"assistant","content":[{"type":"tool_use","name":"Bash","input":{"command":"git tag","tag":"v1"}}]}}"#,
                #"{"type":"ai-title","aiTitle":"Bug fixing"}"#,
                #"{"type":"tag","tag":"urgent","sessionId":"\#(sessionID)"}"#,
            ], to: projectDir.appendingPathComponent("\(sessionID).jsonl"))

            let info = try #require(await ClaudeAgent.getSessionInfo(sessionID: sessionID, directory: projectPath))
            #expect(info.sessionID == sessionID)
            #expect(info.summary == "Bug fixing")
            #expect(info.customTitle == "Bug fixing")
            #expect(info.firstPrompt == "Fix the bug")
            #expect(info.tag == "urgent")
            #expect(info.createdAt == 1_796_032_800_250)
            #expect(info.lastModified == 5_000_000)

            // Without a directory every project is searched.
            let anywhere = await ClaudeAgent.getSessionInfo(sessionID: sessionID)
            #expect(anywhere?.summary == "Bug fixing")
            #expect(anywhere?.cwd == "/work" || anywhere?.cwd == nil)

            #expect(await ClaudeAgent.getSessionInfo(sessionID: "not-a-uuid") == nil)
            #expect(await ClaudeAgent.getSessionInfo(sessionID: "44444444-4444-4444-4444-444444444444", directory: projectPath) == nil)
        }
    }

    @Test
    func lastPromptBeatsSummaryAndListSessionsPaginates() async throws {
        let configRoot = makeTemporaryDirectory()
        let projectPath = makeTemporaryDirectory().path
        try await withEnvironment("CLAUDE_CONFIG_DIR", configRoot.path) {
            let projectDir = try makeSessionProjectDirectory(configRoot: configRoot, projectPath: projectPath)
            for index in 1...3 {
                let id = "5555555\(index)-5555-5555-5555-555555555555"
                try writeRaw([
                    #"{"type":"user","uuid":"u","message":{"role":"user","content":"prompt \#(index)"}}"#,
                    #"{"type":"summary","summary":"old summary"}"#,
                    #"{"type":"last-prompt","lastPrompt":"latest \#(index)"}"#,
                ], to: projectDir.appendingPathComponent("\(id).jsonl"), modified: Date(timeIntervalSince1970: Double(index * 1_000)))
            }

            let all = await ClaudeAgent.listSessions(directory: projectPath, includeWorktrees: false)
            #expect(all.map(\.summary) == ["latest 3", "latest 2", "latest 1"])

            let page = await ClaudeAgent.listSessions(directory: projectPath, limit: 1, offset: 1, includeWorktrees: false)
            #expect(page.map(\.summary) == ["latest 2"])
        }
    }

    @Test
    func listsAndReadsSubagentsWithMetadataSidecar() async throws {
        let configRoot = makeTemporaryDirectory()
        let projectPath = makeTemporaryDirectory().path
        let sessionID = "66666666-6666-6666-6666-666666666666"
        try await withEnvironment("CLAUDE_CONFIG_DIR", configRoot.path) {
            let projectDir = try makeSessionProjectDirectory(configRoot: configRoot, projectPath: projectPath)
            try writeRaw([
                #"{"type":"user","uuid":"u1","sessionId":"\#(sessionID)","message":{"role":"user","content":"spawn agents"}}"#,
            ], to: projectDir.appendingPathComponent("\(sessionID).jsonl"))

            let subagents = projectDir.appendingPathComponent(sessionID).appendingPathComponent("subagents")
            try writeRaw([
                #"{"type":"user","uuid":"s1","sessionId":"\#(sessionID)","message":{"role":"user","content":"task"}}"#,
                #"{"type":"progress","uuid":"p1","parentUuid":"s1"}"#,
                #"{"type":"assistant","uuid":"s2","parentUuid":"p1","sessionId":"\#(sessionID)","message":{"role":"assistant","content":"done"}}"#,
            ], to: subagents.appendingPathComponent("agent-alpha.jsonl"))
            try #"{"toolUseId":"toolu_parent","parentAgentId":"root-agent","agentType":"general"}"#
                .write(to: subagents.appendingPathComponent("agent-alpha.meta.json"), atomically: true, encoding: .utf8)
            try writeRaw([
                #"{"type":"user","uuid":"n1","message":{"role":"user","content":"nested"}}"#,
            ], to: subagents.appendingPathComponent("workflows/run-1/agent-beta.jsonl"))
            try "not json".write(to: subagents.appendingPathComponent("workflows/run-1/agent-beta.meta.json"), atomically: true, encoding: .utf8)

            let ids = await ClaudeAgent.listSubagents(sessionID: sessionID, directory: projectPath)
            #expect(ids == ["alpha", "beta"])

            let alpha = await ClaudeAgent.getSubagentMessages(sessionID: sessionID, agentID: "alpha", directory: projectPath)
            #expect(alpha.map(\.uuid) == ["s1", "s2"])
            #expect(alpha.allSatisfy { $0.parentToolUseID == "toolu_parent" && $0.parentAgentID == "root-agent" })

            let paged = await ClaudeAgent.getSubagentMessages(sessionID: sessionID, agentID: "alpha", directory: projectPath, limit: 1, offset: 1)
            #expect(paged.map(\.uuid) == ["s2"])

            let beta = await ClaudeAgent.getSubagentMessages(sessionID: sessionID, agentID: "beta")
            #expect(beta.map(\.uuid) == ["n1"])
            #expect(beta.first?.parentToolUseID == nil)

            #expect(await ClaudeAgent.getSubagentMessages(sessionID: sessionID, agentID: "missing", directory: projectPath).isEmpty)
            #expect(await ClaudeAgent.getSubagentMessages(sessionID: sessionID, agentID: "", directory: projectPath).isEmpty)
            #expect(await ClaudeAgent.listSubagents(sessionID: "77777777-7777-7777-7777-777777777777").isEmpty)

            // Top-level session messages never carry parent IDs.
            let main = await ClaudeAgent.getSessionMessages(sessionID: sessionID, directory: projectPath)
            #expect(main.first?.parentToolUseID == nil)
            #expect(main.first?.parentAgentID == nil)
        }
    }

    @Test
    func sessionInfoHandlesEmptyFallbacksEscapesAndLateCwd() async throws {
        let configRoot = makeTemporaryDirectory()
        let projectPath = makeTemporaryDirectory().path
        let sessionID = "88888888-8888-8888-8888-888888888888"
        try await withEnvironment("CLAUDE_CONFIG_DIR", configRoot.path) {
            let projectDir = try makeSessionProjectDirectory(configRoot: configRoot, projectPath: projectPath)
            try writeRaw([
                #"{"type":"permission-mode","mode":"default"}"#,
                #"{"type":"user","uuid":"u1","cwd":"\/late\/cwd","message":{"role":"user","content":"hi"}}"#,
                #"{"type":"summary","summary":"Say \"hello\" twice"}"#,
                #"{"type":"last-prompt","lastPrompt":""}"#,
            ], to: projectDir.appendingPathComponent("\(sessionID).jsonl"))

            let info = try #require(await ClaudeAgent.getSessionInfo(sessionID: sessionID))
            #expect(info.summary == #"Say "hello" twice"#)
            #expect(info.cwd == "/late/cwd")
        }
    }

    @Test
    func listSessionsBreaksModificationTimeTiesBySessionID() async throws {
        let configRoot = makeTemporaryDirectory()
        let projectPath = makeTemporaryDirectory().path
        try await withEnvironment("CLAUDE_CONFIG_DIR", configRoot.path) {
            let projectDir = try makeSessionProjectDirectory(configRoot: configRoot, projectPath: projectPath)
            let ids = ["99999999-9999-9999-9999-99999999999b", "99999999-9999-9999-9999-99999999999a"]
            for id in ids {
                try writeRaw([#"{"type":"user","uuid":"u","message":{"role":"user","content":"same"}}"#],
                             to: projectDir.appendingPathComponent("\(id).jsonl"), modified: Date(timeIntervalSince1970: 7_000))
            }
            let sessions = await ClaudeAgent.listSessions(directory: projectPath, includeWorktrees: false)
            #expect(sessions.map(\.sessionID) == ids.sorted())
        }
    }
}
