import Foundation
import Testing
@testable import ClaudeAgent

// Ports upstream's parallel tool call tests (tests/test_sessions.py).
extension SessionHelperTests {
    private func entry(_ type: String, _ uuid: String, _ parent: String?, _ sid: String, content: Any, extras: [String: Any] = [:]) -> [String: Any] {
        var object: [String: Any] = [
            "type": type,
            "uuid": uuid,
            "parentUuid": parent ?? NSNull(),
            "sessionId": sid,
            "message": ["role": type, "content": content],
        ]
        object.merge(extras) { _, new in new }
        return object
    }

    private func parallelTurn(_ sid: String, parent: String, tools: Int, resultOrder: [Int]) -> (calls: [[String: Any]], results: [[String: Any]]) {
        var calls: [[String: Any]] = []
        for i in 0..<tools {
            var call = entry("assistant", "call-\(i)", calls.last?["uuid"] as? String ?? parent, sid,
                             content: [["type": "tool_use", "id": "toolu_\(i)", "name": "Read", "input": [String: Any]()]],
                             extras: ["timestamp": String(format: "2026-01-01T00:00:01.%03dZ", i)])
            var message = call["message"] as! [String: Any]
            message["id"] = "msg_parallel"
            call["message"] = message
            calls.append(call)
        }
        let results = resultOrder.enumerated().map { position, i in
            entry("user", "result-\(i)", "call-\(i)", sid,
                  content: [["type": "tool_result", "tool_use_id": "toolu_\(i)", "content": "ok"]],
                  extras: ["sourceToolAssistantUUID": "call-\(i)", "timestamp": String(format: "2026-01-01T00:00:02.%03dZ", position)])
        }
        return (calls, results)
    }

    private func blockIDs(_ messages: [SessionTranscriptMessage], type: String, field: String) -> [String] {
        messages.flatMap { message -> [String] in
            (message.message.objectValue?["content"]?.arrayValue ?? []).compactMap { block in
                guard block.objectValue?["type"]?.stringValue == type else { return nil }
                return block.objectValue?[field]?.stringValue
            }
        }
    }

    private func write(_ entries: [[String: Any]], sid: String, in projectDir: URL) throws {
        let lines = try entries.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }
        try (lines.joined(separator: "\n") + "\n").write(to: projectDir.appendingPathComponent("\(sid).jsonl"), atomically: true, encoding: .utf8)
    }

    @Test(arguments: [[0, 1, 2], [2, 1, 0], [1, 2, 0], [0, 2, 1]])
    func parallelToolCallsKeepEveryCallAndResult(resultOrder: [Int]) async throws {
        let configRoot = makeTemporaryDirectory()
        let projectPath = makeTemporaryDirectory().path
        let sid = "eeeeeeee-0000-0000-0000-000000000001"
        try await withEnvironment("CLAUDE_CONFIG_DIR", configRoot.path) {
            let projectDir = try makeSessionProjectDirectory(configRoot: configRoot, projectPath: projectPath)
            let (calls, results) = parallelTurn(sid, parent: "prompt", tools: 3, resultOrder: resultOrder)
            try write(
                [entry("user", "prompt", nil, sid, content: "read them")] + calls + results
                    + [entry("assistant", "answer", results.last!["uuid"] as? String, sid, content: "done")],
                sid: sid, in: projectDir
            )

            let messages = await ClaudeAgent.getSessionMessages(sessionID: sid, directory: projectPath)
            #expect(blockIDs(messages, type: "tool_use", field: "id") == ["toolu_0", "toolu_1", "toolu_2"])
            #expect(blockIDs(messages, type: "tool_result", field: "tool_use_id").sorted() == ["toolu_0", "toolu_1", "toolu_2"])
            #expect(Set(messages.map(\.uuid)).count == 8)
            #expect(messages.count == 8)
            #expect(messages.first?.uuid == "prompt")
            #expect(messages.dropFirst().prefix(6).map(\.type) == [.assistant, .assistant, .assistant, .user, .user, .user])
            #expect(messages.last?.uuid == "answer")
        }
    }

    @Test
    func parallelToolCallsAsLastTurn() async throws {
        let configRoot = makeTemporaryDirectory()
        let projectPath = makeTemporaryDirectory().path
        let sid = "eeeeeeee-0000-0000-0000-000000000002"
        try await withEnvironment("CLAUDE_CONFIG_DIR", configRoot.path) {
            let projectDir = try makeSessionProjectDirectory(configRoot: configRoot, projectPath: projectPath)
            let (calls, results) = parallelTurn(sid, parent: "prompt", tools: 2, resultOrder: [1, 0])
            try write([entry("user", "prompt", nil, sid, content: "read them")] + calls + results, sid: sid, in: projectDir)

            let messages = await ClaudeAgent.getSessionMessages(sessionID: sid, directory: projectPath)
            #expect(messages.map(\.uuid) == ["prompt", "call-0", "call-1", "result-1", "result-0"])
        }
    }

    @Test
    func cyclicParentsTerminate() async throws {
        let configRoot = makeTemporaryDirectory()
        let projectPath = makeTemporaryDirectory().path
        let sid = "eeeeeeee-0000-0000-0000-000000000003"
        try await withEnvironment("CLAUDE_CONFIG_DIR", configRoot.path) {
            let projectDir = try makeSessionProjectDirectory(configRoot: configRoot, projectPath: projectPath)
            try write([entry("user", "u1", "a1", sid, content: "hi"), entry("assistant", "a1", "u1", sid, content: "hello")], sid: sid, in: projectDir)
            #expect(await ClaudeAgent.getSessionMessages(sessionID: sid, directory: projectPath).isEmpty)
        }
    }
}
