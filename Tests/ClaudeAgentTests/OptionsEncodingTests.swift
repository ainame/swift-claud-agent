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

    @Test
    func encodesFullAgentDefinition() async throws {
        let capture = try await run { options in
            options.agents = [
                "reviewer": AgentDefinition(
                    description: "Reviews code",
                    prompt: "Review carefully",
                    tools: ["Read"],
                    model: "claude-opus-5-5",
                    disallowedTools: ["Bash"],
                    skills: ["pdf"],
                    memory: .project,
                    mcpServers: [.name("github"), .inline(["docs": .object(["type": .string("http"), "url": .string("https://example.com")])])],
                    initialPrompt: "Start by reading README",
                    maxTurns: 3,
                    background: true,
                    effort: .level(.high),
                    permissionMode: .plan
                ),
                "counter": AgentDefinition(description: "c", prompt: "p", model: .haiku, effort: .value(5)),
            ]
        }
        let agents = try #require(capture.initialize["agents"]?.objectValue)
        let reviewer = try #require(agents["reviewer"]?.objectValue)
        #expect(reviewer["model"] == .string("claude-opus-5-5"))
        #expect(reviewer["disallowedTools"] == .array([.string("Bash")]))
        #expect(reviewer["skills"] == .array([.string("pdf")]))
        #expect(reviewer["memory"] == .string("project"))
        #expect(reviewer["mcpServers"]?.arrayValue?.first == .string("github"))
        #expect(reviewer["mcpServers"]?.arrayValue?.last?.objectValue?["docs"]?.objectValue?["type"] == .string("http"))
        #expect(reviewer["initialPrompt"] == .string("Start by reading README"))
        #expect(reviewer["maxTurns"] == .number(3))
        #expect(reviewer["background"] == .bool(true))
        #expect(reviewer["effort"] == .string("high"))
        #expect(reviewer["permissionMode"] == .string("plan"))
        let counter = try #require(agents["counter"]?.objectValue)
        #expect(counter["model"] == .string("haiku"))
        #expect(counter["effort"] == .number(5))
        #expect(counter["maxTurns"] == nil)
    }

    @Test
    func encodesSandboxNetworkDomains() throws {
        let network = SandboxNetworkConfig.values(
            allowLocalBinding: true,
            allowedDomains: ["github.com", "*.npmjs.org"],
            deniedDomains: ["evil.example"],
            allowManagedDomainsOnly: false,
            allowMachLookup: ["com.apple.*"]
        )
        let object = network.jsonObject
        #expect(object["allowedDomains"] as? [String] == ["github.com", "*.npmjs.org"])
        #expect(object["deniedDomains"] as? [String] == ["evil.example"])
        #expect(object["allowManagedDomainsOnly"] as? Bool == false)
        #expect(object["allowMachLookup"] as? [String] == ["com.apple.*"])
        #expect(object["allowLocalBinding"] as? Bool == true)
        #expect(object["httpProxyPort"] == nil)
    }

    private func runWithBlockingHook(mode: String?) async throws -> (initialize: [String: JSONValue]?, error: Error?) {
        let fixture = try #require(mockClaudeCLIPath())
        let logURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("log")
        var env = ["MOCK_LOG_PATH": logURL.path, "MOCK_RESULT_AFTER_ASSISTANT": "1"]
        if let mode { env["MOCK_HOOK_ON_FAILURE"] = mode }
        let options = ClaudeAgentOptions(
            cliPath: fixture,
            env: env,
            hooks: [.preToolUse: [HookMatcher(matcher: "Bash", hooks: [{ _, _, _ in HookOutput() }], onFailure: .block)]],
            skipVersionCheck: true
        )
        var thrown: Error?
        do {
            for try await _ in ClaudeAgent.query(prompt: "hook", options: options) {}
        } catch {
            thrown = error
        }
        let entries = try readMockLogEntries(at: logURL)
        let initialize = entries.compactMap { $0["recv"]?.objectValue }.first {
            $0["request"]?.objectValue?["subtype"]?.stringValue == "initialize"
        }?["request"]?.objectValue
        return (initialize, thrown)
    }

    @Test
    func blockingHookIsSentAndAcceptedWhenSupported() async throws {
        let (initialize, error) = try await runWithBlockingHook(mode: "supported")
        #expect(error == nil)
        let matcher = initialize?["hooks"]?.objectValue?["PreToolUse"]?.arrayValue?.first?.objectValue
        #expect(matcher?["onFailure"] == .string("block"))
    }

    @Test(arguments: [nil, "not_applied"] as [String?])
    func blockingHookFailsClosedWhenCLICannotHonorIt(mode: String?) async throws {
        let (_, error) = try await runWithBlockingHook(mode: mode)
        guard case .connectionFailed? = error as? ClaudeAgentError else {
            Issue.record("Expected connectionFailed, got \(String(describing: error))")
            return
        }
    }
}
