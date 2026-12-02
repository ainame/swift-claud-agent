import Foundation

// Typed views over hook payloads (upstream `*HookInput` / `*HookSpecificOutput`).
// Hook callbacks still receive `HookInput` (raw JSON) and may still return raw
// `hookSpecificOutput` JSON; these types are opt-in helpers. All are value
// types, so they are `Sendable` without any unchecked conformance.

/// Reasoning effort in effect when a hook fires.
public struct HookEffort: Sendable, Equatable {
    /// Effort level for the current turn, for example `low`, `high` or `max`.
    public let level: String
}

/// A background task listed in a Stop / SubagentStop hook input.
public struct BackgroundTaskSummary: Sendable, Equatable {
    public let raw: [String: JSONValue]
    public var id: String? { raw["id"]?.stringValue }
    public var type: String? { raw["type"]?.stringValue }
    public var status: String? { raw["status"]?.stringValue }
    public var description: String? { raw["description"]?.stringValue }
    public var command: String? { raw["command"]?.stringValue }
    public var agentType: String? { raw["agent_type"]?.stringValue }
    public var server: String? { raw["server"]?.stringValue }
    public var tool: String? { raw["tool"]?.stringValue }
    public var name: String? { raw["name"]?.stringValue }
}

/// A scheduled prompt listed in a Stop / SubagentStop hook input.
public struct SessionCronSummary: Sendable, Equatable {
    public let raw: [String: JSONValue]
    public var id: String? { raw["id"]?.stringValue }
    public var schedule: String? { raw["schedule"]?.stringValue }
    public var recurring: Bool? { raw["recurring"]?.boolValue }
    public var prompt: String? { raw["prompt"]?.stringValue }
}

/// Fields shared by every hook input. The CLI does not guarantee them all, so
/// they are optional; ``raw`` keeps the full payload.
public protocol HookInputPayload: Sendable, Equatable {
    var raw: HookInput { get }
    init(raw: HookInput)
}

extension HookInputPayload {
    public var hookEventName: String? { raw["hook_event_name"]?.stringValue }
    public var sessionID: String? { raw["session_id"]?.stringValue }
    public var transcriptPath: String? { raw["transcript_path"]?.stringValue }
    public var cwd: String? { raw["cwd"]?.stringValue }
    public var permissionMode: String? { raw["permission_mode"]?.stringValue }
    /// UUID of the user prompt being processed; absent before the first input.
    public var promptID: String? { raw["prompt_id"]?.stringValue }
    public var effort: HookEffort? { raw["effort"]?.objectValue?["level"]?.stringValue.map(HookEffort.init(level:)) }
    /// Subagent identifier, when the hook fires from a subagent.
    public var agentID: String? { raw["agent_id"]?.stringValue }
    /// Subagent type, when the hook fires from a subagent.
    public var agentType: String? { raw["agent_type"]?.stringValue }
}
public struct PreToolUseHookInput: HookInputPayload {
    public let raw: HookInput
    public init(raw: HookInput) { self.raw = raw }
    public var toolName: String? { raw["tool_name"]?.stringValue }
    public var toolInput: [String: JSONValue]? { raw["tool_input"]?.objectValue }
    public var toolUseID: String? { raw["tool_use_id"]?.stringValue }
}

public struct PostToolUseHookInput: HookInputPayload {
    public let raw: HookInput
    public init(raw: HookInput) { self.raw = raw }
    public var toolName: String? { raw["tool_name"]?.stringValue }
    public var toolInput: [String: JSONValue]? { raw["tool_input"]?.objectValue }
    public var toolResponse: JSONValue? { raw["tool_response"] }
    public var toolUseID: String? { raw["tool_use_id"]?.stringValue }
    public var durationMS: Int? { raw["duration_ms"]?.intValue }
}

public struct PostToolUseFailureHookInput: HookInputPayload {
    public let raw: HookInput
    public init(raw: HookInput) { self.raw = raw }
    public var toolName: String? { raw["tool_name"]?.stringValue }
    public var toolInput: [String: JSONValue]? { raw["tool_input"]?.objectValue }
    public var toolUseID: String? { raw["tool_use_id"]?.stringValue }
    public var error: String? { raw["error"]?.stringValue }
    public var isInterrupt: Bool? { raw["is_interrupt"]?.boolValue }
    public var durationMS: Int? { raw["duration_ms"]?.intValue }
}

public struct UserPromptSubmitHookInput: HookInputPayload {
    public let raw: HookInput
    public init(raw: HookInput) { self.raw = raw }
    public var prompt: String? { raw["prompt"]?.stringValue }
}

public struct StopHookInput: HookInputPayload {
    public let raw: HookInput
    public init(raw: HookInput) { self.raw = raw }
    public var stopHookActive: Bool? { raw["stop_hook_active"]?.boolValue }
    public var lastAssistantMessage: String? { raw["last_assistant_message"]?.stringValue }
    public var backgroundTasks: [BackgroundTaskSummary]? { raw["background_tasks"]?.arrayValue?.compactMap { $0.objectValue.map(BackgroundTaskSummary.init(raw:)) } }
    public var sessionCrons: [SessionCronSummary]? { raw["session_crons"]?.arrayValue?.compactMap { $0.objectValue.map(SessionCronSummary.init(raw:)) } }
}

public struct SubagentStopHookInput: HookInputPayload {
    public let raw: HookInput
    public init(raw: HookInput) { self.raw = raw }
    public var stopHookActive: Bool? { raw["stop_hook_active"]?.boolValue }
    public var agentTranscriptPath: String? { raw["agent_transcript_path"]?.stringValue }
    public var lastAssistantMessage: String? { raw["last_assistant_message"]?.stringValue }
    public var backgroundTasks: [BackgroundTaskSummary]? { raw["background_tasks"]?.arrayValue?.compactMap { $0.objectValue.map(BackgroundTaskSummary.init(raw:)) } }
    public var sessionCrons: [SessionCronSummary]? { raw["session_crons"]?.arrayValue?.compactMap { $0.objectValue.map(SessionCronSummary.init(raw:)) } }
}

public struct PreCompactHookInput: HookInputPayload {
    public let raw: HookInput
    public init(raw: HookInput) { self.raw = raw }
    public var trigger: String? { raw["trigger"]?.stringValue }
    public var customInstructions: String? { raw["custom_instructions"]?.stringValue }
}

public struct NotificationHookInput: HookInputPayload {
    public let raw: HookInput
    public init(raw: HookInput) { self.raw = raw }
    public var message: String? { raw["message"]?.stringValue }
    public var title: String? { raw["title"]?.stringValue }
    public var notificationType: String? { raw["notification_type"]?.stringValue }
}

public struct SubagentStartHookInput: HookInputPayload {
    public let raw: HookInput
    public init(raw: HookInput) { self.raw = raw }
}

public struct PermissionRequestHookInput: HookInputPayload {
    public let raw: HookInput
    public init(raw: HookInput) { self.raw = raw }
    public var toolName: String? { raw["tool_name"]?.stringValue }
    public var toolInput: [String: JSONValue]? { raw["tool_input"]?.objectValue }
    public var permissionSuggestions: [JSONValue]? { raw["permission_suggestions"]?.arrayValue }
}

/// A hook input decoded by `hook_event_name`. Unknown events stay available as ``other(_:)``.
public enum TypedHookInput: Sendable, Equatable {
    case preToolUse(PreToolUseHookInput)
    case postToolUse(PostToolUseHookInput)
    case postToolUseFailure(PostToolUseFailureHookInput)
    case userPromptSubmit(UserPromptSubmitHookInput)
    case stop(StopHookInput)
    case subagentStop(SubagentStopHookInput)
    case preCompact(PreCompactHookInput)
    case notification(NotificationHookInput)
    case subagentStart(SubagentStartHookInput)
    case permissionRequest(PermissionRequestHookInput)
    case other(HookInput)

    public init(_ input: HookInput) {
        switch input["hook_event_name"]?.stringValue {
        case "PreToolUse": self = .preToolUse(PreToolUseHookInput(raw: input))
        case "PostToolUse": self = .postToolUse(PostToolUseHookInput(raw: input))
        case "PostToolUseFailure": self = .postToolUseFailure(PostToolUseFailureHookInput(raw: input))
        case "UserPromptSubmit": self = .userPromptSubmit(UserPromptSubmitHookInput(raw: input))
        case "Stop": self = .stop(StopHookInput(raw: input))
        case "SubagentStop": self = .subagentStop(SubagentStopHookInput(raw: input))
        case "PreCompact": self = .preCompact(PreCompactHookInput(raw: input))
        case "Notification": self = .notification(NotificationHookInput(raw: input))
        case "SubagentStart": self = .subagentStart(SubagentStartHookInput(raw: input))
        case "PermissionRequest": self = .permissionRequest(PermissionRequestHookInput(raw: input))
        default: self = .other(input)
        }
    }
}

/// A permission decision returned from a PreToolUse (or PreModelSwitch) hook.
public enum HookPermissionDecision: String, Sendable, Equatable {
    case allow
    case deny
    case ask
    /// Stop the run and report the call as `ResultMessage.deferredToolUse` (PreToolUse only).
    case `defer`
}

/// An elicitation response chosen by an Elicitation / ElicitationResult hook.
public enum HookElicitationAction: String, Sendable, Equatable {
    case accept
    case decline
    case cancel
}

/// Typed `hookSpecificOutput` for each hook event. Pass it to
/// ``HookOutput/init(hookSpecificOutput:shouldContinue:suppressOutput:stopReason:decision:systemMessage:reason:)``
/// or encode it with ``jsonValue``.
public enum HookSpecificOutput: Sendable, Equatable {
    case preToolUse(permissionDecision: HookPermissionDecision? = nil, permissionDecisionReason: String? = nil, updatedInput: [String: JSONValue]? = nil, additionalContext: String? = nil)
    /// `updatedToolOutput` replaces any tool's output before the model sees it.
    case postToolUse(additionalContext: String? = nil, updatedToolOutput: JSONValue? = nil, updatedMCPToolOutput: JSONValue? = nil)
    case postToolUseFailure(additionalContext: String? = nil)
    case userPromptSubmit(additionalContext: String? = nil, sessionTitle: String? = nil, suppressOriginalPrompt: Bool? = nil)
    case userPromptExpansion(additionalContext: String? = nil, suppressOriginalPrompt: Bool? = nil)
    case sessionStart(additionalContext: String? = nil, initialUserMessage: String? = nil, sessionTitle: String? = nil, watchPaths: [String]? = nil, reloadSkills: Bool? = nil)
    case notification(additionalContext: String? = nil)
    case subagentStart(additionalContext: String? = nil)
    /// `decision` is the permission decision object the CLI expects (for example `{"behavior": "allow"}`).
    case permissionRequest(decision: [String: JSONValue])
    case postToolBatch(additionalContext: String? = nil)
    case stop(additionalContext: String? = nil)
    case subagentStop(additionalContext: String? = nil)
    case permissionDenied(retry: Bool? = nil)
    case preModelSwitch(permissionDecision: HookPermissionDecision? = nil, permissionDecisionReason: String? = nil)
    case postModelSwitch(additionalContext: String? = nil)
    case elicitation(action: HookElicitationAction? = nil, content: [String: JSONValue]? = nil)
    case elicitationResult(action: HookElicitationAction? = nil, content: [String: JSONValue]? = nil)
    case cwdChanged(watchPaths: [String]? = nil)
    case fileChanged(watchPaths: [String]? = nil)
    case worktreeCreate(worktreePath: String)
    case messageDisplay(displayContent: String? = nil)

    /// The wire object, with `hookEventName` set and nil fields omitted.
    public var jsonValue: JSONValue {
        var object: [String: JSONValue] = [:]
        func put(_ key: String, _ value: JSONValue?) {
            if let value { object[key] = value }
        }
        func strings(_ values: [String]?) -> JSONValue? { values.map { .array($0.map(JSONValue.string)) } }
        let event: String
        switch self {
        case let .preToolUse(decision, reason, updatedInput, context):
            event = "PreToolUse"
            put("permissionDecision", decision.map { .string($0.rawValue) })
            put("permissionDecisionReason", reason.map(JSONValue.string))
            put("updatedInput", updatedInput.map(JSONValue.object))
            put("additionalContext", context.map(JSONValue.string))
        case let .postToolUse(context, updatedToolOutput, updatedMCPToolOutput):
            event = "PostToolUse"
            put("additionalContext", context.map(JSONValue.string))
            put("updatedToolOutput", updatedToolOutput)
            put("updatedMCPToolOutput", updatedMCPToolOutput)
        case let .postToolUseFailure(context):
            event = "PostToolUseFailure"
            put("additionalContext", context.map(JSONValue.string))
        case let .userPromptSubmit(context, title, suppress):
            event = "UserPromptSubmit"
            put("additionalContext", context.map(JSONValue.string))
            put("sessionTitle", title.map(JSONValue.string))
            put("suppressOriginalPrompt", suppress.map(JSONValue.bool))
        case let .userPromptExpansion(context, suppress):
            event = "UserPromptExpansion"
            put("additionalContext", context.map(JSONValue.string))
            put("suppressOriginalPrompt", suppress.map(JSONValue.bool))
        case let .sessionStart(context, initialUserMessage, title, watchPaths, reloadSkills):
            event = "SessionStart"
            put("additionalContext", context.map(JSONValue.string))
            put("initialUserMessage", initialUserMessage.map(JSONValue.string))
            put("sessionTitle", title.map(JSONValue.string))
            put("watchPaths", strings(watchPaths))
            put("reloadSkills", reloadSkills.map(JSONValue.bool))
        case let .notification(context):
            event = "Notification"
            put("additionalContext", context.map(JSONValue.string))
        case let .subagentStart(context):
            event = "SubagentStart"
            put("additionalContext", context.map(JSONValue.string))
        case let .permissionRequest(decision):
            event = "PermissionRequest"
            put("decision", .object(decision))
        case let .postToolBatch(context):
            event = "PostToolBatch"
            put("additionalContext", context.map(JSONValue.string))
        case let .stop(context):
            event = "Stop"
            put("additionalContext", context.map(JSONValue.string))
        case let .subagentStop(context):
            event = "SubagentStop"
            put("additionalContext", context.map(JSONValue.string))
        case let .permissionDenied(retry):
            event = "PermissionDenied"
            put("retry", retry.map(JSONValue.bool))
        case let .preModelSwitch(decision, reason):
            event = "PreModelSwitch"
            put("permissionDecision", decision.map { .string($0.rawValue) })
            put("permissionDecisionReason", reason.map(JSONValue.string))
        case let .postModelSwitch(context):
            event = "PostModelSwitch"
            put("additionalContext", context.map(JSONValue.string))
        case let .elicitation(action, content):
            event = "Elicitation"
            put("action", action.map { .string($0.rawValue) })
            put("content", content.map(JSONValue.object))
        case let .elicitationResult(action, content):
            event = "ElicitationResult"
            put("action", action.map { .string($0.rawValue) })
            put("content", content.map(JSONValue.object))
        case let .cwdChanged(watchPaths):
            event = "CwdChanged"
            put("watchPaths", strings(watchPaths))
        case let .fileChanged(watchPaths):
            event = "FileChanged"
            put("watchPaths", strings(watchPaths))
        case let .worktreeCreate(path):
            event = "WorktreeCreate"
            put("worktreePath", .string(path))
        case let .messageDisplay(displayContent):
            event = "MessageDisplay"
            put("displayContent", displayContent.map(JSONValue.string))
        }
        object["hookEventName"] = .string(event)
        return .object(object)
    }
}

extension HookOutput {
    /// A synchronous hook result carrying a typed `hookSpecificOutput`.
    public init(
        hookSpecificOutput specific: HookSpecificOutput,
        shouldContinue: Bool? = nil,
        suppressOutput: Bool? = nil,
        stopReason: String? = nil,
        decision: String? = nil,
        systemMessage: String? = nil,
        reason: String? = nil
    ) {
        self.init(
            shouldContinue: shouldContinue,
            suppressOutput: suppressOutput,
            stopReason: stopReason,
            decision: decision,
            systemMessage: systemMessage,
            reason: reason,
            hookSpecificOutput: specific.jsonValue
        )
    }
}
