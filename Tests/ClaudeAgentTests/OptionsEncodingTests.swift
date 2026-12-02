import Foundation
import Testing
@testable import ClaudeAgent

@Suite
struct OptionsEncodingTests {
    private struct Capture {
        let argv: [String]
        let env: [String: JSONValue]
        let initialize: [String: JSONValue]
        let userMessages: [[String: JSONValue]]
    }

    private func run(_ configure: (inout ClaudeAgentOptions) -> Void) async throws -> Capture {
        let fixture = try #require(mockClaudeCLIPath())
        let logURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("log")
        var options = ClaudeAgentOptions(
            cliPath: fixture,
            env: ["MOCK_LOG_PATH": logURL.path, "MOCK_RESULT_AFTER_ASSISTANT": "1"],
            skipVersionCheck: true
        )
        configure(&options)

        for try await _ in ClaudeAgent.query(prompt: "options", options: options) {}

        let entries = try readMockLogEntries(at: logURL)
        let argv = try #require(entries.first(where: { $0["argv"] != nil })?["argv"]?.arrayValue).compactMap(\.stringValue)
        let env = try #require(entries.first(where: { $0["env"] != nil })?["env"]?.objectValue)
        let received = entries.compactMap { $0["recv"]?.objectValue }
        let initialize = try #require(received.first {
            $0["type"]?.stringValue == "control_request"
                && $0["request"]?.objectValue?["subtype"]?.stringValue == "initialize"
        }?["request"]?.objectValue)
        let userMessages = received.filter { $0["type"]?.stringValue == "user" }
        return Capture(argv: argv, env: env, initialize: initialize, userMessages: userMessages)
    }

    @Test
    func encodesNewFlagsAndEqualsFormValues() async throws {
        let capture = try await run { options in
            options.strictMCPConfig = true
            options.includeHookEvents = true
            options.sessionID = "8c1f6c1e-7b52-4c0c-9a51-1f5c2f0f4a11"
            options.resume = "-looks-like-a-flag"
            options.forkSession = true
            options.resumeSessionAt = "msg-uuid"
            options.resumeDropsTurn = ""
            options.taskBudget = TaskBudget(total: 50_000)
            options.permissionMode = .auto
            options.effort = .xhigh
            options.systemPrompt = .file(path: "/tmp/prompt.md")
            options.extraArguments = ["dash-value": .value("-x"), "plain": .value("y")]
        }
        let argv = capture.argv

        #expect(argv.contains("--strict-mcp-config"))
        #expect(argv.contains("--include-hook-events"))
        #expect(argv.contains("--session-id=8c1f6c1e-7b52-4c0c-9a51-1f5c2f0f4a11"))
        #expect(argv.contains("--resume=-looks-like-a-flag"))
        #expect(!argv.contains("--resume"))
        #expect(argv.contains("--resume-session-at=msg-uuid"))
        #expect(argv.contains("--resume-drops-turn="))
        #expect(argumentValue("--task-budget", in: argv) == "50000")
        #expect(argumentValue("--permission-mode", in: argv) == "auto")
        #expect(argumentValue("--effort", in: argv) == "xhigh")
        #expect(argumentValue("--system-prompt-file", in: argv) == "/tmp/prompt.md")
        #expect(!argv.contains("--system-prompt"))
        #expect(argv.contains("--dash-value=-x"))
        #expect(argumentValue("--plain", in: argv) == "y")
    }

    @Test
    func omitsSettingSourcesWhenUnset() async throws {
        let capture = try await run { _ in }
        #expect(!capture.argv.contains { $0.hasPrefix("--setting-sources") })
        #expect(!capture.argv.contains("--resume-drops-turn="))
    }

    @Test(arguments: [
        (ThinkingConfig.adaptive, ["--thinking", "adaptive"]),
        (ThinkingConfig.adaptive(display: .summarized), ["--thinking", "adaptive", "--thinking-display", "summarized"]),
        (ThinkingConfig.enabled(budgetTokens: 2048, display: .omitted), ["--max-thinking-tokens", "2048", "--thinking-display", "omitted"]),
        (ThinkingConfig.disabled, ["--thinking", "disabled"]),
    ])
    func mapsThinkingConfig(config: ThinkingConfig, expected: [String]) {
        #expect(config.cliArguments == expected)
    }

    @Test
    func thinkingTakesPrecedenceOverMaxThinkingTokens() async throws {
        let capture = try await run { options in
            options.thinking = .adaptive
            options.maxThinkingTokens = 999
        }
        #expect(argumentValue("--thinking", in: capture.argv) == "adaptive")
        #expect(!capture.argv.contains("--max-thinking-tokens"))
    }

    @Test
    func skillsListAddsRulesSettingSourcesAndInitializeFilter() async throws {
        let capture = try await run { options in
            options.allowedTools = ["Read", "Skill(pdf)"]
            options.skills = .list(["pdf", "docs:review"])
            options.forwardSubagentText = true
        }
        #expect(argumentValue("--allowedTools", in: capture.argv) == "Read,Skill(pdf),Skill(docs:review)")
        #expect(argumentValue("--setting-sources", in: capture.argv) == "user,project")
        #expect(capture.initialize["skills"] == .array([.string("pdf"), .string("docs:review")]))
        #expect(capture.initialize["forwardSubagentText"] == .bool(true))
    }

    @Test
    func skillsAllAddsBareSkillToolAndKeepsExplicitSources() throws {
        var options = ClaudeAgentOptions(settingSources: [.local], skills: .all)
        var (tools, sources) = try ClaudeAgentProcess.applySkillsDefaults(options)
        #expect(tools == ["Skill"])
        #expect(sources == [.local])

        options.skills = nil
        (tools, sources) = try ClaudeAgentProcess.applySkillsDefaults(options)
        #expect(tools.isEmpty)
        #expect(sources == [.local])
    }

    @Test(arguments: ["", " pdf", "a,b", "a(b)", "*", "plugin:*", "/pdf", "a\\\\b", "trailing\\"])
    func rejectsInvalidSkillNames(name: String) {
        #expect(throws: ClaudeAgentError.self) {
            try ClaudeAgentProcess.validateSkillName(name)
        }
    }

    @Test
    func acceptsValidSkillNames() throws {
        try ClaudeAgentProcess.validateSkillName("pdf")
        try ClaudeAgentProcess.validateSkillName("plugin:skill-name")
    }

    @Test
    func systemPromptPresetAndCustomFieldsGoToInitialize() async throws {
        let preset = try await run { options in
            options.systemPrompt = .preset(SystemPromptPreset(append: "x", excludeDynamicSections: true, snapshot: false))
        }
        #expect(preset.initialize["excludeDynamicSections"] == .bool(true))
        #expect(preset.initialize["systemPromptSnapshot"] == .bool(false))

        let custom = try await run { options in
            options.systemPrompt = .custom(prompt: "You are terse.", snapshot: true)
        }
        #expect(argumentValue("--system-prompt", in: custom.argv) == "You are terse.")
        #expect(custom.initialize["systemPromptSnapshot"] == .bool(true))
        #expect(custom.initialize["excludeDynamicSections"] == nil)
    }

    @Test
    func verbatimPromptsMarksUserMessages() async throws {
        let verbatim = try await run { $0.verbatimPrompts = true }
        #expect(verbatim.userMessages.first?["client_composed"] == .bool(true))

        let plain = try await run { _ in }
        #expect(plain.userMessages.first?["client_composed"] == nil)
    }

    @Test
    func clientAppSetsEnvironment() async throws {
        let capture = try await run { $0.clientApp = "my-app/1.0.0" }
        #expect(capture.env["CLAUDE_AGENT_SDK_CLIENT_APP"] == .string("my-app/1.0.0"))
    }

    @Test
    func encodesIgnoreViolationsAsPatternMap() throws {
        let settings = SandboxSettings(ignoreViolations: ["*": ["/usr/bin"], "git push": ["ssh"]])
        let object = try #require(settings.jsonObject["ignoreViolations"] as? [String: [String]])
        #expect(object == ["*": ["/usr/bin"], "git push": ["ssh"]])
    }

    @Test
    func skipsNonJSONStdoutLines() async throws {
        let fixture = try #require(mockClaudeCLIPath())
        let options = ClaudeAgentOptions(
            cliPath: fixture,
            env: ["MOCK_STDOUT_NOISE": "1", "MOCK_RESULT_AFTER_ASSISTANT": "1"],
            skipVersionCheck: true
        )
        var messages: [Message] = []
        for try await message in ClaudeAgent.query(prompt: "noise", options: options) {
            messages.append(message)
        }
        #expect(messages.count == 2)
    }

    @Test
    func rawLineSeparatorsInsideJSONDoNotSplitLines() async throws {
        let fixture = try #require(mockClaudeCLIPath())
        let options = ClaudeAgentOptions(
            cliPath: fixture,
            env: ["MOCK_RAW_UNICODE": "1", "MOCK_RESULT_AFTER_ASSISTANT": "1"],
            skipVersionCheck: true
        )
        var messages: [Message] = []
        for try await message in ClaudeAgent.query(prompt: "a\u{2028}b\u{2029}c", options: options) {
            messages.append(message)
        }
        guard case let .assistant(assistant)? = messages.first else {
            Issue.record("Expected assistant message, got \(messages)")
            return
        }
        #expect(assistant.content == [.text(TextBlock(text: "echo: a\u{2028}b\u{2029}c"))])
    }
}
