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

@Test
func hookCallbacksAreInvokedThroughControlProtocol() async throws {
    let fixture = try #require(mockClaudeCLIPath())
    let tracker = Tracker()

    let options = ClaudeAgentOptions(
        cliPath: fixture,
        env: ["MOCK_HOOK": "1", "MOCK_RESULT_AFTER_ASSISTANT": "1"],
        skipVersionCheck: true,
        hooks: [
            .preToolUse: [
                HookMatcher(hooks: [{ input, toolUseID, _ in
                    await tracker.setHookInput(input)
                    await tracker.setToolUseID(toolUseID)
                    return HookOutput(
                        shouldContinue: true,
                        hookSpecificOutput: .object([
                            "hookEventName": .string("PreToolUse"),
                            "permissionDecision": .string("allow"),
                        ])
                    )
                }]),
            ]
        ]
    )

    var messages: [Message] = []
    for try await message in query(prompt: "hook-test", options: options) {
        messages.append(message)
    }

    #expect(await tracker.toolUseID == "tool-123")
    #expect(await tracker.hookInput?["tool_name"]?.stringValue == "Bash")
    #expect(messages.count == 2)
}

@Test
func canUseToolCallbacksAreInvokedThroughControlProtocol() async throws {
    let fixture = try #require(mockClaudeCLIPath())
    let tracker = Tracker()

    let options = ClaudeAgentOptions(
        cliPath: fixture,
        env: ["MOCK_CAN_USE_TOOL": "1", "MOCK_RESULT_AFTER_ASSISTANT": "1"],
        skipVersionCheck: true,
        canUseTool: { toolName, input, context in
            await tracker.setToolName(toolName)
            await tracker.setHookInput(input)
            await tracker.setSuggestionCount(context.suggestions.count)
            return .allow(updatedInput: input, updatedPermissions: nil)
        }
    )

    var messages: [Message] = []
    for try await message in query(prompt: "permission-test", options: options) {
        messages.append(message)
    }

    #expect(await tracker.toolName == "Bash")
    #expect(await tracker.hookInput?["command"]?.stringValue == "echo test")
    #expect(await tracker.suggestionCount == 1)
    #expect(messages.count == 2)
}

@Test
func sdkMCPServerReceivesToolCalls() async throws {
    let fixture = try #require(mockClaudeCLIPath())
    let tracker = Tracker()

    let server = createSDKMCPServer(
        name: "tools",
        tools: [
            SDKMCPTool(
                name: "echo_tool",
                description: "Echo text",
                inputSchema: [
                    "type": .string("object"),
                    "properties": .object([
                        "text": .object(["type": .string("string")]),
                    ]),
                ],
                handler: { args in
                    await tracker.setToolArgument(args["text"]?.stringValue)
                    return SDKMCPToolResponse(content: [.object(["type": .string("text"), "text": .string("ok")])])
                }
            )
        ]
    )

    let options = ClaudeAgentOptions(
        cliPath: fixture,
        env: ["MOCK_MCP": "1", "MOCK_RESULT_AFTER_ASSISTANT": "1"],
        skipVersionCheck: true,
        mcpServers: [
            "tools": .sdk(name: "tools", server: server),
        ]
    )

    var messages: [Message] = []
    for try await message in query(prompt: "mcp-test", options: options) {
        messages.append(message)
    }

    #expect(await tracker.toolArgument == "mcp-test")
    #expect(messages.count == 2)
}

@Test
func clientControlCommandsRoundTrip() async throws {
    let fixture = try #require(mockClaudeCLIPath())
    let client = ClaudeAgentClient(
        options: ClaudeAgentOptions(
            cliPath: fixture,
            skipVersionCheck: true
        )
    )

    try await client.connect()
    let info = await client.getServerInfo()
    #expect(info?.outputStyle == "default")

    try await client.setModel("claude-sonnet-4-5")
    try await client.setPermissionMode(.acceptEdits)
    let status = try await client.getMCPStatus()
    #expect(status.mcpServers.first?.status == .connected)
    try await client.reconnectMCPServer("tools")
    try await client.toggleMCPServer("tools", enabled: false)
    try await client.stopTask("task-1")
    try await client.interrupt()
    try await client.disconnect()
}

@Test
func permissionSuggestionsDecodeToTypedUpdates() async throws {
    let fixture = try #require(mockClaudeCLIPath())
    let tracker = Tracker()

    let options = ClaudeAgentOptions(
        cliPath: fixture,
        env: ["MOCK_CAN_USE_TOOL": "1", "MOCK_RESULT_AFTER_ASSISTANT": "1"],
        skipVersionCheck: true,
        canUseTool: { _, _, context in
            await tracker.setPermissionUpdates(context.suggestions)
            return .allow()
        }
    )

    for try await _ in query(prompt: "typed-suggestions", options: options) {}

    let updates = await tracker.permissionUpdates
    #expect(updates.count == 1)
    #expect(updates.first?.type == .setMode)
    #expect(updates.first?.mode == .acceptEdits)
}

@Test
func agentsAndSettingSourcesAreAccepted() async throws {
    let fixture = try #require(mockClaudeCLIPath())
    let client = ClaudeAgentClient(
        options: ClaudeAgentOptions(
            cliPath: fixture,
            skipVersionCheck: true,
            agents: [
                "reviewer": AgentDefinition(
                    description: "Code reviewer",
                    prompt: "Review code carefully",
                    tools: ["Read"],
                    model: .sonnet
                )
            ],
            settingSources: [.user, .project]
        )
    )

    try await client.connect()
    let info = await client.getServerInfo()
    #expect(info?.outputStyle == "default")
    try await client.disconnect()
}

actor Tracker {
    var hookInput: [String: JSONValue]?
    var toolUseID: String?
    var toolName: String?
    var suggestionCount = 0
    var toolArgument: String?
    var permissionUpdates: [PermissionUpdate] = []

    func setHookInput(_ value: [String: JSONValue]) {
        hookInput = value
    }

    func setToolUseID(_ value: String?) {
        toolUseID = value
    }

    func setToolName(_ value: String) {
        toolName = value
    }

    func setSuggestionCount(_ value: Int) {
        suggestionCount = value
    }

    func setToolArgument(_ value: String?) {
        toolArgument = value
    }

    func setPermissionUpdates(_ value: [PermissionUpdate]) {
        permissionUpdates = value
    }
}

private func mockClaudeCLIPath() -> String? {
    let sourceRelativePath = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures")
        .appendingPathComponent("mock_claude.py")
        .path

    if FileManager.default.isExecutableFile(atPath: sourceRelativePath) {
        return sourceRelativePath
    }

    let cwdRelativePath = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("Tests")
        .appendingPathComponent("ClaudeAgentTests")
        .appendingPathComponent("Fixtures")
        .appendingPathComponent("mock_claude.py")
        .path

    return FileManager.default.isExecutableFile(atPath: cwdRelativePath) ? cwdRelativePath : nil
}
