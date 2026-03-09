import Foundation
import Testing
@testable import ClaudeAgent

@Test
func queryStreamsAssistantAndResultMessages() async throws {
    let fixture = try #require(mockClaudeCLIPath())
    let options = ClaudeAgentOptions(
        cliPath: fixture,
        skipVersionCheck: true
    )

    var received: [Message] = []
    for try await message in query(prompt: "hello", options: options) {
        received.append(message)
    }

    #expect(received.count == 2)
    #expect(received.first == .assistant(AssistantMessage(content: [.text(TextBlock(text: "echo: hello"))], model: "mock-claude")))
    #expect(received.last == .result(ResultMessage(subtype: "success", durationMS: 1, durationAPIMS: 1, isError: false, numberOfTurns: 1, sessionID: "mock-session")))
}

@Test
func clientSupportsMultipleTurns() async throws {
    let fixture = try #require(mockClaudeCLIPath())
    let client = ClaudeAgentClient(
        options: ClaudeAgentOptions(
            cliPath: fixture,
            skipVersionCheck: true
        )
    )

    try await client.connect()
    let stream = await client.receiveMessages()

    async let collector: [Message] = {
        var messages: [Message] = []
        for try await message in stream {
            messages.append(message)
        }
        return messages
    }()

    try await client.query(prompt: "first", sessionID: "session-a")
    try await client.query(prompt: "second", sessionID: "session-a")
    try await client.disconnect()

    let messages = try await collector

    #expect(messages.count == 3)

    if case let .assistant(message) = messages[0] {
        #expect(message.content == [.text(TextBlock(text: "echo: first"))])
    } else {
        Issue.record("Expected first assistant message")
    }

    if case let .assistant(message) = messages[1] {
        #expect(message.content == [.text(TextBlock(text: "echo: second"))])
    } else {
        Issue.record("Expected second assistant message")
    }

    if case let .result(message) = messages[2] {
        #expect(message.numberOfTurns == 2)
        #expect(message.sessionID == "session-a")
    } else {
        Issue.record("Expected result message")
    }
}

@Test
func optionsEqualityIgnoresHandlerClosure() {
    let lhs = ClaudeAgentOptions(stderrHandler: { _ in })
    let rhs = ClaudeAgentOptions()
    #expect(lhs == rhs)
}

private func mockClaudeCLIPath() -> String? {
    let path = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures")
        .appendingPathComponent("mock_claude.py")
        .path

    return FileManager.default.isExecutableFile(atPath: path) ? path : nil
}
