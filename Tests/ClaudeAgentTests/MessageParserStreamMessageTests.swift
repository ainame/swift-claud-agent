import Foundation
import Subprocess
import Testing
@testable import ClaudeAgent

@Suite
struct MessageParserStreamMessageTests {
    private func parse(_ line: String) throws -> Message {
        try #require(try MessageParser.parse(line: line))
    }

    @Test
    func parsesRateLimitEvent() throws {
        let message = try parse(#"""
        {"type":"rate_limit_event","uuid":"u1","session_id":"s1","rate_limit_info":{"status":"allowed_warning","resetsAt":1700000000,"rateLimitType":"five_hour","utilization":0.85,"overageStatus":"rejected","overageDisabledReason":"out_of_credits","newField":true}}
        """#)

        guard case let .rateLimit(event) = message else {
            Issue.record("Expected rate limit event, got \(message)")
            return
        }
        #expect(event.uuid == "u1")
        #expect(event.sessionID == "s1")
        let info = event.rateLimitInfo
        #expect(info.status == .allowedWarning)
        #expect(info.resetsAt == 1_700_000_000)
        #expect(info.rateLimitType == .fiveHour)
        #expect(info.utilization == 0.85)
        #expect(info.overageStatus == .rejected)
        #expect(info.overageResetsAt == nil)
        #expect(info.overageDisabledReason == "out_of_credits")
        #expect(info.raw["newField"] == .bool(true))
    }

    @Test
    func rateLimitEventRequiresStatus() {
        #expect(throws: ClaudeAgentError.self) {
            _ = try MessageParser.parse(line: #"{"type":"rate_limit_event","uuid":"u","session_id":"s","rate_limit_info":{}}"#)
        }
    }

    @Test
    func parsesConversationReset() throws {
        let message = try parse(#"{"type":"conversation_reset","new_conversation_id":"c2","uuid":"u","session_id":"s1"}"#)
        #expect(message == .conversationReset(ConversationResetMessage(newConversationID: "c2", uuid: "u", sessionID: "s1")))
    }

    @Test
    func parsesTaskUpdatedDefensively() throws {
        let message = try parse(#"{"type":"system","subtype":"task_updated","task_id":"t1","patch":{"status":"killed","end_time":5}}"#)
        guard case let .taskUpdated(update) = message else {
            Issue.record("Expected task_updated, got \(message)")
            return
        }
        #expect(update.taskID == "t1")
        #expect(update.status == .killed)
        #expect(update.status?.isTerminal == true)
        #expect(update.patch["end_time"] == .number(5))
        #expect(update.sessionID == nil)
        #expect(update.raw.subtype == "task_updated")

        let bare = try parse(#"{"type":"system","subtype":"task_updated","patch":"oops"}"#)
        guard case let .taskUpdated(bareUpdate) = bare else {
            Issue.record("Expected task_updated, got \(bare)")
            return
        }
        #expect(bareUpdate.taskID == "")
        #expect(bareUpdate.patch.isEmpty)
        #expect(bareUpdate.status == nil)
    }

    @Test
    func terminalStatusesCoverBothVocabularies() {
        #expect(TaskUpdatedStatus.running.isTerminal == false)
        #expect(TaskUpdatedStatus.completed.isTerminal)
        #expect(TaskNotificationStatus.stopped.isTerminal)
        #expect(terminalTaskStatuses == ["completed", "failed", "stopped", "killed"])
    }

    @Test
    func parsesHookEvents() throws {
        let started = try parse(#"{"type":"system","subtype":"hook_started","hook_event":"PreToolUse","session_id":"s","uuid":"u"}"#)
        guard case let .hookEvent(event) = started else {
            Issue.record("Expected hook event, got \(started)")
            return
        }
        #expect(event.subtype == "hook_started")
        #expect(event.hookEventName == "PreToolUse")
        #expect(event.sessionID == "s")
        #expect(event.uuid == "u")

        let response = try parse(#"{"type":"system","subtype":"hook_response","hook_name":"Stop","exit_code":0}"#)
        guard case let .hookEvent(responseEvent) = response else {
            Issue.record("Expected hook event, got \(response)")
            return
        }
        #expect(responseEvent.hookEventName == "Stop")
        #expect(responseEvent.raw.data["exit_code"] == .number(0))
    }

    @Test
    func hookEventNameSkipsEmptyValues() throws {
        let message = try parse(#"{"type":"system","subtype":"hook_response","hook_event":"","hook_name":"Stop"}"#)
        guard case let .hookEvent(event) = message else {
            Issue.record("Expected hook event, got \(message)")
            return
        }
        #expect(event.hookEventName == "Stop")
    }

    @Test
    func emptyDeferredToolUseIsAbsent() throws {
        let message = try parse(#"{"type":"result","subtype":"success","duration_ms":1,"duration_api_ms":1,"is_error":false,"num_turns":1,"session_id":"s","deferred_tool_use":{}}"#)
        guard case let .result(result) = message else {
            Issue.record("Expected result, got \(message)")
            return
        }
        #expect(result.deferredToolUse == nil)
    }

    @Test
    func skipsUnknownTopLevelTypes() throws {
        #expect(try MessageParser.parse(line: #"{"type":"brand_new_message","x":1}"#) == nil)
    }

    @Test
    func parsesAssistantMetadata() throws {
        let message = try parse(#"""
        {"type":"assistant","session_id":"s","uuid":"u","user_message_uuid":"um1","user_message_uuids":["um0","um1"],"message":{"id":"msg_1","model":"m","stop_reason":"end_turn","usage":{"input_tokens":100,"output_tokens":50},"content":[{"type":"text","text":"hi"}]}}
        """#)
        guard case let .assistant(assistant) = message else {
            Issue.record("Expected assistant, got \(message)")
            return
        }
        #expect(assistant.messageID == "msg_1")
        #expect(assistant.stopReason == "end_turn")
        #expect(assistant.usage?["input_tokens"] == .number(100))
        #expect(assistant.sessionID == "s")
        #expect(assistant.uuid == "u")
        #expect(assistant.userMessageUUID == "um1")
        #expect(assistant.userMessageUUIDs == ["um0", "um1"])
    }

    @Test
    func parsesUserOriginAndIgnoresMalformedOrigin() throws {
        let message = try parse(#"""
        {"type":"user","origin":{"kind":"task-notification","subkind":"scheduled-trigger","verifiedPeerPid":42,"future":"x"},"message":{"role":"user","content":"ping"}}
        """#)
        guard case let .user(user) = message, let origin = user.origin else {
            Issue.record("Expected user with origin, got \(message)")
            return
        }
        #expect(origin.kind == .taskNotification)
        #expect(origin.subkind == .scheduledTrigger)
        #expect(origin.verifiedPeerPID == 42)
        #expect(origin.raw["future"] == .string("x"))

        let malformed = try parse(#"{"type":"user","origin":{"kind":7},"message":{"role":"user","content":"ping"}}"#)
        guard case let .user(plain) = malformed else {
            Issue.record("Expected user, got \(malformed)")
            return
        }
        #expect(plain.origin == nil)
    }

    @Test
    func parsesResultDetails() throws {
        let message = try parse(#"""
        {"type":"result","subtype":"success","duration_ms":10,"duration_api_ms":8,"is_error":false,"num_turns":2,"session_id":"s","uuid":"r1","terminal_reason":"completed","api_error_status":null,"errors":[" first ",3,""],"permission_denials":[{"tool_name":"Bash"}],"deferred_tool_use":{"id":"toolu_1","name":"Bash","input":{"command":"ls"}},"modelUsage":{"claude-opus":{"inputTokens":10,"outputTokens":5,"costUSD":0.25,"canonicalModel":"claude-opus-4-7"}},"origin":{"kind":"human"},"user_message_uuid":"um1","user_message_uuids":["um1"]}
        """#)
        guard case let .result(result) = message else {
            Issue.record("Expected result, got \(message)")
            return
        }
        #expect(result.uuid == "r1")
        #expect(result.terminalReason == "completed")
        #expect(result.apiErrorStatus == nil)
        #expect(result.errors == ["first"])
        #expect(result.permissionDenials?.count == 1)
        #expect(result.deferredToolUse == DeferredToolUse(id: "toolu_1", name: "Bash", input: ["command": .string("ls")]))
        let usage = try #require(result.modelUsage?["claude-opus"])
        #expect(usage.inputTokens == 10)
        #expect(usage.outputTokens == 5)
        #expect(usage.costUSD == 0.25)
        #expect(usage.canonicalModel == "claude-opus-4-7")
        #expect(usage.contextWindow == nil)
        #expect(result.origin?.kind == .human)
        #expect(result.userMessageUUID == "um1")
        #expect(result.userMessageUUIDs == ["um1"])
    }

    @Test
    func parsesStreamEventUserMessageUUIDs() throws {
        let message = try parse(#"{"type":"stream_event","uuid":"u","session_id":"s","event":{"type":"ping"},"user_message_uuid":"um","user_message_uuids":["um"]}"#)
        guard case let .streamEvent(event) = message else {
            Issue.record("Expected stream event, got \(message)")
            return
        }
        #expect(event.userMessageUUID == "um")
        #expect(event.userMessageUUIDs == ["um"])
    }

    @Test
    func exposesTypedSystemInitData() throws {
        let message = try parse(#"""
        {"type":"system","subtype":"init","uuid":"u","session_id":"s","apiKeySource":"none","claude_code_version":"2.1.332","cwd":"/tmp","tools":["Bash","Read"],"mcp_servers":[{"name":"sdk-server","status":"connected","source":"sdk"},{"bad":true}],"model":"claude-opus","permissionMode":"default","slash_commands":["compact"],"output_style":"default","skills":[],"plugins":[{"name":"p","path":"/p","version":"1.0"}],"plugin_errors":[{"plugin":"inline[0]","type":"path-not-found","message":"missing","path":"/x"}],"fast_mode_state":"cooldown","fast_mode_disabled_reason":"brand_new_reason","capabilities":["interrupt_receipt_v1"]}
        """#)
        guard case let .system(system) = message, let initData = system.initData else {
            Issue.record("Expected system init, got \(message)")
            return
        }
        #expect(initData.sessionID == "s")
        #expect(initData.claudeCodeVersion == "2.1.332")
        #expect(initData.tools == ["Bash", "Read"])
        #expect(initData.mcpServers == [SystemInitData.MCPServer(name: "sdk-server", status: "connected", source: "sdk")])
        #expect(initData.plugins == [SystemInitData.Plugin(name: "p", path: "/p", version: "1.0")])
        #expect(initData.pluginErrors?.first?.path == "/x")
        #expect(initData.fastModeState == .cooldown)
        #expect(initData.fastModeDisabledReason?.rawValue == "brand_new_reason")
        #expect(initData.capabilities == ["interrupt_receipt_v1"])
        #expect(initData.betas == nil)

        let other = SystemMessage(subtype: "status", data: [:])
        #expect(other.initData == nil)
    }

    @Test
    func errorResultTextPrefersErrorsThenResultThenSubtype() {
        func result(subtype: String = "success", errors: [String]? = nil, text: String? = nil, status: Int? = nil) -> ResultMessage {
            ResultMessage(
                subtype: subtype, durationMS: 0, durationAPIMS: 0, isError: true, numberOfTurns: 1,
                sessionID: "s", result: text, errors: errors, apiErrorStatus: status
            )
        }
        #expect(ClaudeAgentError.errorResultText(result(errors: ["a", "b"], text: "t")) == "a; b")
        #expect(ClaudeAgentError.errorResultText(result(errors: [], text: " API Error: overloaded ")) == "API Error: overloaded")
        #expect(ClaudeAgentError.errorResultText(result(subtype: "error_max_turns")) == "error_max_turns")
        #expect(ClaudeAgentError.errorResultText(result(status: 529)) == "API error (HTTP 529)")
        #expect(ClaudeAgentError.errorResultText(result()) == "unknown error")
    }
}

@Suite
struct ResultErrorTests {
    private func collect(env: [String: String]) async -> (messages: [Message], error: Error?) {
        guard let fixture = mockClaudeCLIPath() else {
            Issue.record("mock CLI missing")
            return ([], nil)
        }
        let options = ClaudeAgentOptions(cliPath: fixture, env: env, skipVersionCheck: true)
        var messages: [Message] = []
        do {
            for try await message in ClaudeAgent.query(prompt: "hello", options: options) {
                messages.append(message)
            }
            return (messages, nil)
        } catch {
            return (messages, error)
        }
    }

    @Test
    func errorResultFollowedByNonZeroExitThrowsResultError() async throws {
        let (messages, error) = await collect(env: ["MOCK_ERROR_RESULT": "1", "MOCK_RESULT_AFTER_ASSISTANT": "1"])

        guard case let .result(yielded)? = messages.last else {
            Issue.record("Expected the error result to be yielded before the error, got \(messages)")
            return
        }
        #expect(yielded.isError)
        guard case let .resultError(result, status)? = error as? ClaudeAgentError else {
            Issue.record("Expected resultError, got \(String(describing: error))")
            return
        }
        #expect(result == yielded)
        #expect(result.subtype == "error_max_turns")
        #expect(result.terminalReason == "max_turns")
        #expect(status.isSuccess == false)
        #expect((error as? LocalizedError)?.errorDescription == "Claude Code returned an error result: Reached maximum number of turns (1)")
    }

    @Test
    func laterMessagesTurnExitBackIntoProcessExited() async throws {
        let (_, error) = await collect(env: [
            "MOCK_ERROR_RESULT": "1",
            "MOCK_MESSAGE_AFTER_ERROR_RESULT": "1",
            "MOCK_RESULT_AFTER_ASSISTANT": "1",
        ])

        guard case .processExited? = error as? ClaudeAgentError else {
            Issue.record("Expected processExited, got \(String(describing: error))")
            return
        }
    }
}
