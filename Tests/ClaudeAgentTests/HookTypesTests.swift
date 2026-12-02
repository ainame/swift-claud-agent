import Foundation
import Testing
@testable import ClaudeAgent

private actor HookRecorder {
    var typed: TypedHookInput?
    func record(_ input: TypedHookInput) { typed = input }
}

@Suite
struct HookTypesTests {
    @Test
    func decodesHookInputsByEventName() {
        let stop = TypedHookInput([
            "hook_event_name": .string("Stop"),
            "session_id": .string("s"),
            "stop_hook_active": .bool(true),
            "background_tasks": .array([.object(["id": .string("t1"), "type": .string("local_agent"), "status": .string("running"), "description": .string("Research")])]),
            "session_crons": .array([.object(["id": .string("c1"), "schedule": .string("0 9 * * *"), "recurring": .bool(true), "prompt": .string("brief")])]),
        ])
        guard case let .stop(input) = stop else {
            Issue.record("Expected stop, got \(stop)")
            return
        }
        #expect(input.sessionID == "s")
        #expect(input.stopHookActive == true)
        #expect(input.backgroundTasks?.first?.type == "local_agent")
        #expect(input.sessionCrons?.first?.recurring == true)

        let failure = TypedHookInput([
            "hook_event_name": .string("PostToolUseFailure"),
            "tool_name": .string("Bash"),
            "error": .string("exit 1"),
            "is_interrupt": .bool(false),
            "duration_ms": .number(42),
        ])
        guard case let .postToolUseFailure(failureInput) = failure else {
            Issue.record("Expected postToolUseFailure, got \(failure)")
            return
        }
        #expect(failureInput.error == "exit 1")
        #expect(failureInput.durationMS == 42)

        let unknown: HookInput = ["hook_event_name": .string("FutureEvent"), "x": .number(1)]
        #expect(TypedHookInput(unknown) == .other(unknown))
    }

    @Test
    func encodesHookSpecificOutputs() {
        #expect(HookSpecificOutput.preToolUse(permissionDecision: .defer, permissionDecisionReason: "needs review").jsonValue == .object([
            "hookEventName": .string("PreToolUse"),
            "permissionDecision": .string("defer"),
            "permissionDecisionReason": .string("needs review"),
        ]))
        #expect(HookSpecificOutput.postToolUse(updatedToolOutput: .string("redacted")).jsonValue == .object([
            "hookEventName": .string("PostToolUse"),
            "updatedToolOutput": .string("redacted"),
        ]))
        #expect(HookSpecificOutput.sessionStart(watchPaths: ["/a"], reloadSkills: true).jsonValue == .object([
            "hookEventName": .string("SessionStart"),
            "watchPaths": .array([.string("/a")]),
            "reloadSkills": .bool(true),
        ]))
        #expect(HookSpecificOutput.worktreeCreate(worktreePath: "/wt").jsonValue == .object([
            "hookEventName": .string("WorktreeCreate"),
            "worktreePath": .string("/wt"),
        ]))
        let output = HookOutput(hookSpecificOutput: .stop(additionalContext: "keep going"), shouldContinue: true)
        #expect(output.shouldContinue == true)
        #expect(output.hookSpecificOutput == .object(["hookEventName": .string("Stop"), "additionalContext": .string("keep going")]))
    }

    @Test
    func typedHooksRoundTripThroughTheControlProtocol() async throws {
        let fixture = try #require(mockClaudeCLIPath())
        let recorder = HookRecorder()
        let logURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("log")
        let options = ClaudeAgentOptions(
            cliPath: fixture,
            env: ["MOCK_HOOK": "1", "MOCK_RESULT_AFTER_ASSISTANT": "1", "MOCK_LOG_PATH": logURL.path],
            hooks: [.preToolUse: [HookMatcher(hooks: [{ input, _, _ in
                await recorder.record(TypedHookInput(input))
                return HookOutput(hookSpecificOutput: .preToolUse(permissionDecision: .ask, additionalContext: "check"))
            }])]],
            skipVersionCheck: true
        )
        for try await _ in ClaudeAgent.query(prompt: "typed-hook", options: options) {}

        guard case let .preToolUse(input)? = await recorder.typed else {
            Issue.record("Expected a PreToolUse input")
            return
        }
        #expect(input.toolName == "Bash")
        #expect(input.toolInput == ["command": .string("ls")])
        #expect(input.toolUseID == "tool-123")
        #expect(input.effort == HookEffort(level: "high"))
        #expect(input.agentID == "sub-1")

        let response = try readMockLogEntries(at: logURL).compactMap { $0["recv"]?.objectValue }.first {
            $0["response"]?.objectValue?["request_id"]?.stringValue == "hook-1"
        }
        let specific = response?["response"]?.objectValue?["response"]?.objectValue?["hookSpecificOutput"]
        #expect(specific == .object([
            "hookEventName": .string("PreToolUse"),
            "permissionDecision": .string("ask"),
            "additionalContext": .string("check"),
        ]))
    }
}
