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
    for try await message in ClaudeAgent.query(prompt: "hello", options: options) {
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
        ],
        skipVersionCheck: true
    )

    var messages: [Message] = []
    for try await message in ClaudeAgent.query(prompt: "hook-test", options: options) {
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
        canUseTool: { toolName, input, context in
            await tracker.setToolName(toolName)
            await tracker.setHookInput(input)
            await tracker.setSuggestionCount(context.suggestions.count)
            #expect(context.toolUseID == "toolu_mock_1")
            #expect(context.agentID == "agent-7")
            #expect(context.blockedPath == "/etc/hosts")
            #expect(context.decisionReason == "Hook asked")
            #expect(context.title == "Claude wants to run echo test")
            #expect(context.displayName == "Run command")
            #expect(context.description == "Runs a shell command")
            return .allow(updatedInput: input, updatedPermissions: nil)
        },
        skipVersionCheck: true
    )

    var messages: [Message] = []
    for try await message in ClaudeAgent.query(prompt: "permission-test", options: options) {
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
        mcpServers: [
            "tools": .sdk(name: "tools", server: server),
        ],
        skipVersionCheck: true
    )

    var messages: [Message] = []
    for try await message in ClaudeAgent.query(prompt: "mcp-test", options: options) {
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
    #expect(status.mcpServers.first?.serverInfo?.name == "mock-server")
    #expect(status.mcpServers.first?.config == .sdk(name: "mock-server"))
    #expect(status.mcpServers.first?.tools?.first?.annotations?.readOnly == true)
    let usage = try await client.getContextUsage()
    #expect(usage.categories == [
        ContextUsageCategory(name: "System prompt", tokens: 3000, color: "gray"),
        ContextUsageCategory(name: "MCP tools", tokens: 1200, color: "cyan", isDeferred: true),
    ])
    #expect(usage.totalTokens == 4200)
    #expect(usage.maxTokens == 200_000)
    #expect(usage.percentage == 2.1)
    #expect(usage.model == "mock-claude")
    #expect(usage.isAutoCompactEnabled == true)
    #expect(usage.autoCompactThreshold == nil)
    #expect(usage.memoryFiles?.count == 1)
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
        canUseTool: { _, _, context in
            await tracker.setPermissionUpdates(context.suggestions)
            return .allow()
        },
        skipVersionCheck: true
    )

    for try await _ in ClaudeAgent.query(prompt: "typed-suggestions", options: options) {}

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
            agents: [
                "reviewer": AgentDefinition(
                    description: "Code reviewer",
                    prompt: "Review code carefully",
                    tools: ["Read"],
                    model: .sonnet
                )
            ],
            settingSources: [.user, .project],
            skipVersionCheck: true
        )
    )

    try await client.connect()
    let info = await client.getServerInfo()
    #expect(info?.outputStyle == "default")
    try await client.disconnect()
}

@Test
func clientReceiveResponseStopsAtResult() async throws {
    let fixture = try #require(mockClaudeCLIPath())
    let client = ClaudeAgentClient(
        options: ClaudeAgentOptions(
            cliPath: fixture,
            env: ["MOCK_RESULT_AFTER_ASSISTANT": "1"],
            skipVersionCheck: true
        )
    )

    try await client.connect()

    async let collected: [Message] = {
        var messages: [Message] = []
        for try await message in await client.receiveResponse() {
            messages.append(message)
        }
        return messages
    }()

    try await client.query(prompt: "receive-response", sessionID: "session-r")
    let messages = try await collected
    try await client.disconnect()

    #expect(messages.count == 2)
    if case let .assistant(message) = messages.first {
        #expect(message.content == [.text(TextBlock(text: "echo: receive-response"))])
    } else {
        Issue.record("Expected assistant message before result")
    }
    if case let .result(result) = messages.last {
        #expect(result.sessionID == "session-r")
    } else {
        Issue.record("Expected trailing result message")
    }
}

@Test
func queryParsesTypedTaskAndStreamMessages() async throws {
    let fixture = try #require(mockClaudeCLIPath())
    let options = ClaudeAgentOptions(
        cliPath: fixture,
        env: [
            "MOCK_RESULT_AFTER_ASSISTANT": "1",
            "MOCK_TASK_EVENTS": "1",
            "MOCK_STREAM_EVENT": "1",
        ],
        skipVersionCheck: true
    )

    let messages = try await collectMessages(from: ClaudeAgent.query(prompt: "events", options: options))
    #expect(messages.count == 6)

    if case let .taskStarted(message) = messages[0] {
        #expect(message.taskID == "task-1")
        #expect(message.taskType == "mock")
    } else {
        Issue.record("Expected task_started message")
    }

    if case let .taskProgress(message) = messages[1] {
        #expect(message.usage.totalTokens == 12)
        #expect(message.lastToolName == "Bash")
    } else {
        Issue.record("Expected task_progress message")
    }

    if case let .taskNotification(message) = messages[2] {
        #expect(message.status == .completed)
        #expect(message.usage?.toolUses == 2)
    } else {
        Issue.record("Expected task_notification message")
    }

    if case let .streamEvent(message) = messages[3] {
        #expect(message.event.objectValue?["type"]?.stringValue == "content_block_delta")
    } else {
        Issue.record("Expected stream_event message")
    }
}

@Test
func commandLineAndInitializePayloadEncodeParityOptions() async throws {
    let fixture = try #require(mockClaudeCLIPath())
    let workspace = makeTemporaryDirectory()
    let subdirectory = workspace.appendingPathComponent("subdir", isDirectory: true)
    let pluginDirectory = workspace.appendingPathComponent("plugin", isDirectory: true)
    try FileManager.default.createDirectory(at: subdirectory, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: pluginDirectory, withIntermediateDirectories: true)
    let logURL = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
        .appendingPathExtension("log")

    let options = ClaudeAgentOptions(
        tools: .list(["Read", "Edit"]),
        cliPath: fixture,
        cwd: workspace.path,
        systemPrompt: .preset(SystemPromptPreset(append: "Be concise.")),
        allowedTools: ["Read", "Write"],
        disallowedTools: ["Bash"],
        maxTurns: 5,
        maxBudgetUSD: 1.25,
        model: "claude-sonnet-4-5",
        fallbackModel: "claude-haiku-4-5",
        betas: [.context1M20250807],
        permissionPromptToolName: "Bash",
        permissionMode: .acceptEdits,
        continueConversation: true,
        resume: "session-123",
        settings: "{\"existing\":true}",
        addDirectories: [workspace.path, subdirectory.path],
        env: [
            "MOCK_LOG_PATH": logURL.path,
            "MOCK_RESULT_AFTER_ASSISTANT": "1",
        ],
        extraArguments: [
            "debug-to-stderr": .flag,
            "custom-flag": .value("custom-value"),
        ],
        includePartialMessages: true,
        forkSession: true,
        agents: [
            "reviewer": AgentDefinition(
                description: "Code reviewer",
                prompt: "Review carefully",
                tools: ["Read"],
                model: .sonnet
            )
        ],
        settingSources: [.user, .project],
        sandbox: SandboxSettings(
            enabled: true,
            autoAllowBashIfSandboxed: true,
            excludedCommands: ["git"],
            network: .values(allowLocalBinding: true)
        ),
        plugins: [SdkPluginConfig(path: pluginDirectory.path)],
        thinking: .enabled(budgetTokens: 1234),
        effort: .high,
        outputFormat: .jsonSchema([
            "type": .string("object"),
            "properties": .object([
                "answer": .object(["type": .string("string")]),
            ]),
        ]),
        mcpServers: [
            "tools": .stdio(command: "uvx", args: ["mcp-server"], env: ["TOKEN": "1"]),
        ],
        enableFileCheckpointing: true,
        skipVersionCheck: true
    )

    for try await _ in ClaudeAgent.query(prompt: "argv", options: options) {}

    let entries = try readMockLogEntries(at: logURL)
    let argv = try #require(entries.first(where: { $0["argv"] != nil })?["argv"]?.arrayValue).compactMap(\.stringValue)
    let env = try #require(entries.first(where: { $0["env"] != nil })?["env"]?.objectValue)
    let initializeCandidates = entries.compactMap { entry -> [String: JSONValue]? in
        guard let recv = entry["recv"]?.objectValue,
              recv["type"]?.stringValue == "control_request",
              recv["request"]?.objectValue?["subtype"]?.stringValue == "initialize"
        else {
            return nil
        }
        return recv
    }
    let initialize = try #require(initializeCandidates.first)

    #expect(argv.contains("--append-system-prompt"))
    #expect(argv.contains("Be concise."))
    #expect(argumentValue("--tools", in: argv) == "Read,Edit")
    #expect(argumentValue("--allowedTools", in: argv) == "Read,Write")
    #expect(argumentValue("--disallowedTools", in: argv) == "Bash")
    #expect(argumentValue("--model", in: argv) == "claude-sonnet-4-5")
    #expect(argumentValue("--fallback-model", in: argv) == "claude-haiku-4-5")
    #expect(argumentValue("--betas", in: argv) == "context-1m-2025-08-07")
    #expect(argumentValue("--permission-prompt-tool", in: argv) == "Bash")
    #expect(argumentValue("--permission-mode", in: argv) == "acceptEdits")
    #expect(argumentValue("--max-turns", in: argv) == "5")
    #expect(argumentValue("--max-budget-usd", in: argv) == "1.25")
    #expect(argv.contains("--continue"))
    #expect(argumentValue("--resume", in: argv) == "session-123")
    #expect(argv.contains("--resume=session-123"))
    #expect(argv.contains("--include-partial-messages"))
    #expect(argv.contains("--fork-session"))
    #expect(argumentValue("--setting-sources", in: argv) == "user,project")
    #expect(argumentValue("--plugin-dir", in: argv) == pluginDirectory.path)
    #expect(argumentValue("--max-thinking-tokens", in: argv) == "1234")
    #expect(argumentValue("--effort", in: argv) == "high")
    #expect(argv.contains("--debug-to-stderr"))
    #expect(argumentValue("--custom-flag", in: argv) == "custom-value")
    #expect(argumentValue("--add-dir", in: argv) == workspace.path)

    let settingsValue = try #require(argumentValue("--settings", in: argv))
    let settingsJSON = try parseJSONObject(settingsValue)
    #expect(settingsJSON["existing"]?.boolValue == true)
    #expect(settingsJSON["sandbox"]?.objectValue?["enabled"]?.boolValue == true)
    #expect(settingsJSON["sandbox"]?.objectValue?["network"]?.objectValue?["allowLocalBinding"]?.boolValue == true)

    let mcpConfig = try #require(argumentValue("--mcp-config", in: argv))
    let mcpJSON = try parseJSONObject(mcpConfig)
    #expect(mcpJSON["mcpServers"]?.objectValue?["tools"]?.objectValue?["command"]?.stringValue == "uvx")

    let jsonSchema = try #require(argumentValue("--json-schema", in: argv))
    let schemaJSON = try parseJSONObject(jsonSchema)
    #expect(schemaJSON["properties"]?.objectValue?["answer"]?.objectValue?["type"]?.stringValue == "string")

    #expect(env["CLAUDE_CODE_ENTRYPOINT"]?.stringValue == "sdk-swift")
    #expect(env["CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING"] == nil)
    #expect(env["CLAUDE_CODE_SDK_READS_SESSION_STATE"]?.stringValue == "1")
    #expect(env["CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING"]?.stringValue == "true")
    #expect(env["PWD"]?.stringValue == workspace.path)

    let initializeRequest = try #require(initialize["request"]?.objectValue)
    #expect(initializeRequest["agents"]?.objectValue?["reviewer"]?.objectValue?["description"]?.stringValue == "Code reviewer")
}

@Suite(.serialized)
struct SessionHelperTests {
    @Test
    func listSessionsReturnsTypedMetadata() async throws {
        let configRoot = makeTemporaryDirectory()
        let projectPath = makeTemporaryDirectory().path
        try await withEnvironment("CLAUDE_CONFIG_DIR", configRoot.path) {
            let projectDir = try makeSessionProjectDirectory(configRoot: configRoot, projectPath: projectPath)
            let sessionID = "11111111-1111-1111-1111-111111111111"
            try writeSessionFile(
                in: projectDir,
                sessionID: sessionID,
                lines: [
                    [
                        "type": "user",
                        "uuid": "u1",
                        "sessionId": sessionID,
                        "message": ["role": "user", "content": "What is 2+2?"],
                        "cwd": projectPath,
                        "gitBranch": "main",
                    ],
                    [
                        "type": "summary",
                        "summary": "Math session",
                        "customTitle": "Quick Math",
                        "gitBranch": "feature",
                    ],
                ],
                modificationDate: Date(timeIntervalSince1970: 3_000)
            )

            let sessions = await ClaudeAgent.listSessions(directory: projectPath, includeWorktrees: false)
            #expect(sessions.count == 1)
            guard let session = sessions.first else { return }
            #expect(session.sessionID == sessionID)
            #expect(session.summary == "Quick Math")
            #expect(session.firstPrompt == "What is 2+2?")
            #expect(session.gitBranch == "feature")
            #expect(session.cwd == projectPath)
            #expect(session.lastModified == 3_000_000)
        }
    }

    @Test
    func getSessionMessagesReconstructsMainConversationChain() async throws {
        let configRoot = makeTemporaryDirectory()
        let projectPath = makeTemporaryDirectory().path
        let sessionID = "22222222-2222-2222-2222-222222222222"

        try await withEnvironment("CLAUDE_CONFIG_DIR", configRoot.path) {
            let projectDir = try makeSessionProjectDirectory(configRoot: configRoot, projectPath: projectPath)
            try writeSessionFile(
                in: projectDir,
                sessionID: sessionID,
                lines: [
                    [
                        "type": "user",
                        "uuid": "u1",
                        "sessionId": sessionID,
                        "message": ["role": "user", "content": "hello"],
                    ],
                    [
                        "type": "progress",
                        "uuid": "p1",
                        "parentUuid": "u1",
                        "sessionId": sessionID,
                    ],
                    [
                        "type": "assistant",
                        "uuid": "a1",
                        "parentUuid": "p1",
                        "sessionId": sessionID,
                        "message": ["role": "assistant", "content": "hi"],
                    ],
                    [
                        "type": "assistant",
                        "uuid": "side",
                        "parentUuid": "u1",
                        "sessionId": sessionID,
                        "isSidechain": true,
                        "message": ["role": "assistant", "content": "ignore me"],
                    ],
                ],
                modificationDate: Date()
            )

            let messages = await ClaudeAgent.getSessionMessages(sessionID: sessionID, directory: projectPath)
            #expect(messages.count == 2)
            guard messages.count == 2 else { return }
            #expect(messages[0].type == .user)
            #expect(messages[0].uuid == "u1")
            #expect(messages[1].type == .assistant)
            #expect(messages[1].uuid == "a1")
            #expect(messages[1].message.objectValue?["content"]?.stringValue == "hi")
        }
    }

    @Test
    func getSessionMessagesReturnsEmptyArrayForUnknownSession() async throws {
        let configRoot = makeTemporaryDirectory()
        let projectPath = makeTemporaryDirectory().path

        try await withEnvironment("CLAUDE_CONFIG_DIR", configRoot.path) {
            let messages = await ClaudeAgent.getSessionMessages(
                sessionID: "33333333-3333-3333-3333-333333333333",
                directory: projectPath
            )
            #expect(messages.isEmpty)
        }
    }

    @Test
    func listSessionsSkipsMalformedEntries() async throws {
        let configRoot = makeTemporaryDirectory()
        let projectPath = makeTemporaryDirectory().path

        try await withEnvironment("CLAUDE_CONFIG_DIR", configRoot.path) {
            let projectDir = try makeSessionProjectDirectory(configRoot: configRoot, projectPath: projectPath)
            try writeSessionFile(
                in: projectDir,
                sessionID: "44444444-4444-4444-4444-444444444444",
                lines: [
                    [
                        "type": "user",
                        "uuid": "u1",
                        "sessionId": "44444444-4444-4444-4444-444444444444",
                        "message": ["role": "user", "content": "valid prompt"],
                    ]
                ],
                modificationDate: Date(timeIntervalSince1970: 4_000)
            )

            let malformedURL = projectDir.appendingPathComponent("55555555-5555-5555-5555-555555555555.jsonl")
            try "{not json}\n".write(to: malformedURL, atomically: true, encoding: .utf8)

            let sessions = await ClaudeAgent.listSessions(directory: projectPath, includeWorktrees: false)
            #expect(sessions.count == 1)
            #expect(sessions.first?.sessionID == "44444444-4444-4444-4444-444444444444")
        }
    }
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

private func collectMessages(from stream: AsyncThrowingStream<Message, Error>) async throws -> [Message] {
    var messages: [Message] = []
    for try await message in stream {
        messages.append(message)
    }
    return messages
}

/// Value of `flag`, given either as two tokens or in `--flag=value` form.
func argumentValue(_ flag: String, in arguments: [String]) -> String? {
    if let joined = arguments.first(where: { $0.hasPrefix(flag + "=") }) {
        return String(joined.dropFirst(flag.count + 1))
    }
    guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
        return nil
    }
    return arguments[index + 1]
}

func readMockLogEntries(at url: URL) throws -> [[String: JSONValue]] {
    let text = try String(contentsOf: url, encoding: .utf8)
    return try text
        .split(separator: "\n")
        .map(String.init)
        .compactMap { line in
            if line.hasPrefix("recv ") {
                return ["recv": .object(try parseJSONObject(String(line.dropFirst(5))))]
            }
            if line.hasPrefix("{") {
                return try parseJSONObject(line)
            }
            return nil
        }
}

private func parseJSONObject(_ string: String) throws -> [String: JSONValue] {
    let data = Data(string.utf8)
    let object = try JSONSerialization.jsonObject(with: data)
    guard let dictionary = object as? [String: Any] else {
        throw ClaudeAgentError.invalidJSONLine(string)
    }
    return try dictionary.mapValues(JSONValue.init(any:))
}

func makeTemporaryDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func withEnvironment<T>(
    _ key: String,
    _ value: String,
    body: () async throws -> T
) async throws -> T {
    let previous = getenv(key).flatMap { pointer in
        String(validatingCString: pointer)
    }
    setenv(key, value, 1)
    defer {
        if let previous {
            setenv(key, previous, 1)
        } else {
            unsetenv(key)
        }
    }
    return try await body()
}

func makeSessionProjectDirectory(configRoot: URL, projectPath: String) throws -> URL {
    let projectDir = configRoot
        .appendingPathComponent("projects", isDirectory: true)
        .appendingPathComponent(sanitizeSessionProjectPath(projectPath), isDirectory: true)
    try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
    return projectDir
}

func writeSessionFile(
    in projectDir: URL,
    sessionID: String,
    lines: [[String: Any]],
    modificationDate: Date
) throws {
    let fileURL = projectDir.appendingPathComponent("\(sessionID).jsonl")
    let content = try lines.map { line -> String in
        let data = try JSONSerialization.data(withJSONObject: line)
        return String(decoding: data, as: UTF8.self)
    }.joined(separator: "\n") + "\n"
    try content.write(to: fileURL, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.modificationDate: modificationDate], ofItemAtPath: fileURL.path)
}

private func sanitizeSessionProjectPath(_ path: String) -> String {
    let canonical = URL(fileURLWithPath: path).standardizedFileURL.path
    let sanitized = canonical.map { $0.isLetter || $0.isNumber ? $0 : "-" }
    let value = String(sanitized)
    if value.count <= 200 {
        return value
    }
    return "\(String(value.prefix(200)))-\(simpleHash(canonical))"
}

private func simpleHash(_ value: String) -> String {
    var hash = Int32(0)
    for scalar in value.unicodeScalars {
        hash = (hash << 5) &- hash &+ Int32(scalar.value)
    }
    return String(abs(Int(hash)), radix: 36)
}

func mockClaudeCLIPath() -> String? {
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
