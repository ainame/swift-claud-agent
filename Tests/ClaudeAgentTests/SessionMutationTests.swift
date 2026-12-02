import Foundation
import Testing
@testable import ClaudeAgent

// Extends the serialized suite: these tests change CLAUDE_CONFIG_DIR.
extension SessionHelperTests {
    private func writeLines(_ lines: [String], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func sessionLines(_ id: String) -> [String] {
        [
            #"{"type":"user","uuid":"aaaaaaaa-0000-0000-0000-000000000001","parentUuid":null,"sessionId":"\#(id)","timestamp":"2026-11-30T10:00:00.000Z","teamName":"t","message":{"role":"user","content":"Plan the trip"}}"#,
            #"{"type":"progress","uuid":"aaaaaaaa-0000-0000-0000-000000000002","parentUuid":"aaaaaaaa-0000-0000-0000-000000000001","sessionId":"\#(id)"}"#,
            #"{"type":"assistant","uuid":"aaaaaaaa-0000-0000-0000-000000000003","parentUuid":"aaaaaaaa-0000-0000-0000-000000000002","sessionId":"\#(id)","timestamp":"2026-11-30T10:00:01.000Z","message":{"role":"assistant","content":"Sure"}}"#,
            #"{"type":"assistant","uuid":"aaaaaaaa-0000-0000-0000-000000000009","parentUuid":"aaaaaaaa-0000-0000-0000-000000000001","isSidechain":true,"sessionId":"\#(id)","message":{"role":"assistant","content":"side"}}"#,
            #"{"type":"user","uuid":"aaaaaaaa-0000-0000-0000-000000000004","parentUuid":"aaaaaaaa-0000-0000-0000-000000000003","sessionId":"\#(id)","timestamp":"2026-11-30T10:00:02.000Z","message":{"role":"user","content":"Book it"}}"#,
            #"{"type":"content-replacement","sessionId":"\#(id)","replacements":[{"id":"r1"}]}"#,
            #"{"type":"ai-title","aiTitle":"Trip planning"}"#,
        ]
    }

    @Test
    func renameAndTagAppendMetadataReadBackByListing() async throws {
        let configRoot = makeTemporaryDirectory()
        let projectPath = makeTemporaryDirectory().path
        let id = "bbbbbbbb-0000-0000-0000-000000000001"
        try await withEnvironment("CLAUDE_CONFIG_DIR", configRoot.path) {
            let projectDir = try makeSessionProjectDirectory(configRoot: configRoot, projectPath: projectPath)
            let file = projectDir.appendingPathComponent("\(id).jsonl")
            try writeLines(sessionLines(id), to: file)

            try await ClaudeAgent.renameSession(sessionID: id, title: "  Japan trip  ", directory: projectPath)
            try await ClaudeAgent.tagSession(sessionID: id, tag: "trav\u{200B}el\u{FEFF}", directory: projectPath)

            let info = try #require(await ClaudeAgent.getSessionInfo(sessionID: id, directory: projectPath))
            #expect(info.customTitle == "Japan trip")
            #expect(info.tag == "travel")

            let lastLines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").suffix(2)
            #expect(lastLines.first?.hasPrefix(#"{"type":"custom-title""#) == true)
            #expect(lastLines.last == #"{"type":"tag","tag":"travel","sessionId":"\#(id)"}"#)

            try await ClaudeAgent.tagSession(sessionID: id, tag: nil)
            #expect(await ClaudeAgent.getSessionInfo(sessionID: id)?.tag == nil)

            await #expect(throws: ClaudeAgentError.self) {
                try await ClaudeAgent.renameSession(sessionID: id, title: "   ")
            }
            await #expect(throws: ClaudeAgentError.self) {
                try await ClaudeAgent.tagSession(sessionID: id, tag: "\u{200B}")
            }
            await #expect(throws: ClaudeAgentError.self) {
                try await ClaudeAgent.renameSession(sessionID: "cccccccc-0000-0000-0000-000000000001", title: "x", directory: projectPath)
            }
        }
    }

    @Test
    func deleteRemovesSessionAndSubagents() async throws {
        let configRoot = makeTemporaryDirectory()
        let projectPath = makeTemporaryDirectory().path
        let id = "bbbbbbbb-0000-0000-0000-000000000002"
        try await withEnvironment("CLAUDE_CONFIG_DIR", configRoot.path) {
            let projectDir = try makeSessionProjectDirectory(configRoot: configRoot, projectPath: projectPath)
            try writeLines(sessionLines(id), to: projectDir.appendingPathComponent("\(id).jsonl"))
            try writeLines([#"{"type":"user","uuid":"s1","message":{"role":"user","content":"x"}}"#],
                           to: projectDir.appendingPathComponent("\(id)/subagents/agent-a.jsonl"))

            try await ClaudeAgent.deleteSession(sessionID: id, directory: projectPath)
            #expect(!FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("\(id).jsonl").path))
            #expect(!FileManager.default.fileExists(atPath: projectDir.appendingPathComponent(id).path))

            await #expect(throws: ClaudeAgentError.self) {
                try await ClaudeAgent.deleteSession(sessionID: id, directory: projectPath)
            }
        }
    }

    @Test
    func forkCopiesChainWithFreshUUIDsAndTitle() async throws {
        let configRoot = makeTemporaryDirectory()
        let projectPath = makeTemporaryDirectory().path
        let id = "bbbbbbbb-0000-0000-0000-000000000003"
        try await withEnvironment("CLAUDE_CONFIG_DIR", configRoot.path) {
            let projectDir = try makeSessionProjectDirectory(configRoot: configRoot, projectPath: projectPath)
            try writeLines(sessionLines(id), to: projectDir.appendingPathComponent("\(id).jsonl"))

            let full = try await ClaudeAgent.forkSession(sessionID: id, directory: projectPath)
            #expect(full.sessionID != id)
            let messages = await ClaudeAgent.getSessionMessages(sessionID: full.sessionID, directory: projectPath)
            #expect(messages.map(\.type) == [.user, .assistant, .user])
            #expect(Set(messages.map(\.uuid)).isDisjoint(with: ["aaaaaaaa-0000-0000-0000-000000000001", "aaaaaaaa-0000-0000-0000-000000000003"]))
            #expect(messages.allSatisfy { $0.sessionID == full.sessionID })
            #expect(await ClaudeAgent.getSessionInfo(sessionID: full.sessionID)?.customTitle == "Trip planning (fork)")

            let forkText = try String(contentsOf: projectDir.appendingPathComponent("\(full.sessionID).jsonl"), encoding: .utf8)
            #expect(!forkText.contains("\"teamName\""))
            #expect(!forkText.contains("\"progress\""))
            #expect(forkText.contains("\"forkedFrom\""))
            #expect(forkText.contains("\"content-replacement\""))

            let truncated = try await ClaudeAgent.forkSession(
                sessionID: id,
                directory: projectPath,
                upToMessageID: "aaaaaaaa-0000-0000-0000-000000000003",
                title: "Branch"
            )
            let truncatedMessages = await ClaudeAgent.getSessionMessages(sessionID: truncated.sessionID, directory: projectPath)
            #expect(truncatedMessages.map(\.type) == [.user, .assistant])
            #expect(await ClaudeAgent.getSessionInfo(sessionID: truncated.sessionID)?.customTitle == "Branch")

            await #expect(throws: ClaudeAgentError.self) {
                _ = try await ClaudeAgent.forkSession(sessionID: id, upToMessageID: "dddddddd-0000-0000-0000-000000000001")
            }
        }
    }
}
