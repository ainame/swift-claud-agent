import Foundation
import Testing
@testable import ClaudeAgent

private struct ToolFailure: LocalizedError {
    var errorDescription: String? { "tool exploded" }
}

@Suite
struct SDKMCPResultTests {
    /// Runs one query against the mock CLI's MCP flow and returns the SDK's
    /// `mcp_response` payloads keyed by control request ID.
    private func mcpResponses(prompt: String) async throws -> [String: [String: JSONValue]] {
        let fixture = try #require(mockClaudeCLIPath())
        let logURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("log")
        let server = createSDKMCPServer(
            name: "tools",
            tools: [
                SDKMCPTool(
                    name: "echo_tool",
                    description: "Echo text",
                    inputSchema: ["type": .string("object")],
                    annotations: SDKMCPToolAnnotations(readOnlyHint: true, maxResultSizeChars: 500_000),
                    handler: { args in
                        if args["text"]?.stringValue == "boom" {
                            throw ToolFailure()
                        }
                        return SDKMCPToolResponse(
                            content: [
                                .object(["type": .string("text"), "text": .string("plain")]),
                                .object(["type": .string("resource_link"), "name": .string("Spec"), "uri": .string("file:///spec.md")]),
                                .object(["type": .string("resource"), "resource": .object(["uri": .string("mem://a"), "text": .string("inline text")])]),
                                .object(["type": .string("resource"), "resource": .object(["uri": .string("mem://b"), "blob": .string("AAAA")])]),
                                .object(["type": .string("audio"), "data": .string("AAAA")]),
                            ],
                            isError: true
                        )
                    }
                )
            ]
        )
        let options = ClaudeAgentOptions(
            cliPath: fixture,
            env: ["MOCK_MCP": "1", "MOCK_RESULT_AFTER_ASSISTANT": "1", "MOCK_LOG_PATH": logURL.path],
            mcpServers: ["tools": .sdk(name: "tools", server: server)],
            skipVersionCheck: true
        )
        for try await _ in ClaudeAgent.query(prompt: prompt, options: options) {}

        var responses: [String: [String: JSONValue]] = [:]
        for entry in try readMockLogEntries(at: logURL) {
            guard let recv = entry["recv"]?.objectValue,
                  recv["type"]?.stringValue == "control_response",
                  let response = recv["response"]?.objectValue,
                  let requestID = response["request_id"]?.stringValue,
                  let mcp = response["response"]?.objectValue?["mcp_response"]?.objectValue
            else { continue }
            responses[requestID] = mcp
        }
        return responses
    }

    @Test
    func listsMaxResultSizeInMetaAndConvertsResultContent() async throws {
        let responses = try await mcpResponses(prompt: "hello")

        let tool = try #require(responses["mcp-list"]?["result"]?.objectValue?["tools"]?.arrayValue?.first?.objectValue)
        #expect(tool["_meta"]?.objectValue?["anthropic/maxResultSizeChars"] == .number(500_000))

        let result = try #require(responses["mcp-call"]?["result"]?.objectValue)
        #expect(result["isError"] == .bool(true))
        #expect(result["is_error"] == nil)
        #expect(result["content"] == .array([
            .object(["type": .string("text"), "text": .string("plain")]),
            .object(["type": .string("text"), "text": .string("Spec\nfile:///spec.md")]),
            .object(["type": .string("text"), "text": .string("inline text")]),
        ]))
    }

    @Test
    func handlerFailuresBecomeErrorResults() async throws {
        let responses = try await mcpResponses(prompt: "boom")
        let result = try #require(responses["mcp-call"]?["result"]?.objectValue)
        #expect(result["isError"] == .bool(true))
        #expect(result["content"] == .array([.object(["type": .string("text"), "text": .string("tool exploded")])]))
        #expect(responses["mcp-call"]?["error"] == nil)
    }
}
