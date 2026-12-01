import Foundation
import Testing
@testable import ClaudeAgent

@Suite
struct MessageParserContentBlockTests {
    private func parseAssistant(_ line: String) throws -> AssistantMessage {
        let message = try #require(try MessageParser.parse(line: line))
        guard case let .assistant(assistant) = message else {
            Issue.record("Expected assistant message, got \(message)")
            throw ClaudeAgentError.invalidMessage("not an assistant message")
        }
        return assistant
    }

    @Test
    func parsesServerToolUseBlock() throws {
        let message = try parseAssistant(#"""
        {"type":"assistant","message":{"model":"claude-sonnet-4-5","content":[{"type":"server_tool_use","id":"srvtoolu_01ABC","name":"advisor","input":{}}]}}
        """#)

        #expect(message.content == [
            .serverToolUse(ServerToolUseBlock(id: "srvtoolu_01ABC", name: .advisor, input: [:])),
        ])
    }

    @Test
    func keepsUnknownServerToolNames() throws {
        let message = try parseAssistant(#"""
        {"type":"assistant","message":{"model":"m","content":[{"type":"server_tool_use","id":"srvtoolu_1","name":"future_tool","input":{"q":"x"}}]}}
        """#)

        guard case let .serverToolUse(block) = try #require(message.content.first) else {
            Issue.record("Expected server tool use block")
            return
        }
        #expect(block.name.rawValue == "future_tool")
        #expect(block.input == ["q": .string("x")])
    }

    @Test
    func parsesAdvisorToolResultBlock() throws {
        let message = try parseAssistant(#"""
        {"type":"assistant","message":{"model":"claude-sonnet-4-5","content":[{"type":"advisor_tool_result","tool_use_id":"srvtoolu_01ABC","content":{"type":"advisor_result","text":"Consider edge cases around empty input."}}]}}
        """#)

        #expect(message.content == [
            .serverToolResult(
                ServerToolResultBlock(
                    toolUseID: "srvtoolu_01ABC",
                    content: [
                        "type": .string("advisor_result"),
                        "text": .string("Consider edge cases around empty input."),
                    ]
                )
            ),
        ])
    }

    @Test
    func parsesRedactedAdvisorResult() throws {
        let message = try parseAssistant(#"""
        {"type":"assistant","message":{"model":"m","content":[{"type":"advisor_tool_result","tool_use_id":"srvtoolu_01ABC","content":{"type":"advisor_redacted_result","encrypted_content":"EuYDCioIDhgC..."}}]}}
        """#)

        guard case let .serverToolResult(block) = try #require(message.content.first) else {
            Issue.record("Expected server tool result block")
            return
        }
        #expect(block.content["type"] == .string("advisor_redacted_result"))
        #expect(block.content["encrypted_content"] == .string("EuYDCioIDhgC..."))
    }

    @Test
    func skipsUnknownBlockTypesInsteadOfFailing() throws {
        let message = try parseAssistant(#"""
        {"type":"assistant","message":{"model":"m","content":[{"type":"text","text":"before"},{"type":"web_search_tool_result","tool_use_id":"srvtoolu_2","content":[]},{"type":"text","text":"after"}]}}
        """#)

        #expect(message.content == [
            .text(TextBlock(text: "before")),
            .text(TextBlock(text: "after")),
        ])
    }

    @Test
    func skipsUnknownBlockTypesInUserMessages() throws {
        let message = try #require(try MessageParser.parse(line: #"""
        {"type":"user","message":{"role":"user","content":[{"type":"image","source":{"type":"base64","media_type":"image/png","data":"AAAA"}},{"type":"text","text":"describe"}]}}
        """#))

        guard case let .user(user) = message, case let .blocks(blocks) = user.content else {
            Issue.record("Expected user message with blocks, got \(message)")
            return
        }
        #expect(blocks == [.text(TextBlock(text: "describe"))])
    }

    @Test
    func userMessagesOnlyReadUpstreamUserBlockTypes() throws {
        // Python reads only text, tool_use and tool_result from user messages;
        // server tool and thinking blocks there are skipped, even if malformed.
        let message = try #require(try MessageParser.parse(line: #"""
        {"type":"user","message":{"role":"user","content":[{"type":"server_tool_use","id":"srvtoolu_1"},{"type":"advisor_tool_result","tool_use_id":"srvtoolu_1","content":{"type":"advisor_result"}},{"type":"thinking","thinking":"t"},{"type":"tool_result","tool_use_id":"toolu_1","content":"ok"}]}}
        """#))

        guard case let .user(user) = message, case let .blocks(blocks) = user.content else {
            Issue.record("Expected user message with blocks, got \(message)")
            return
        }
        #expect(blocks == [.toolResult(ToolResultBlock(toolUseID: "toolu_1", content: .string("ok")))])
    }

    @Test
    func stillRejectsMalformedKnownBlocks() {
        #expect(throws: ClaudeAgentError.self) {
            _ = try MessageParser.parse(line: #"""
            {"type":"assistant","message":{"model":"m","content":[{"type":"server_tool_use","id":"srvtoolu_1"}]}}
            """#)
        }
    }
}
