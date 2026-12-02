import Foundation

public struct TextBlock: Sendable, Equatable {
    public let text: String

    public init(text: String) {
        self.text = text
    }
}

public struct ThinkingBlock: Sendable, Equatable {
    public let thinking: String
    public let signature: String

    public init(thinking: String, signature: String) {
        self.thinking = thinking
        self.signature = signature
    }
}

public struct ToolUseBlock: Sendable, Equatable {
    public let id: String
    public let name: String
    public let input: [String: JSONValue]

    public init(id: String, name: String, input: [String: JSONValue]) {
        self.id = id
        self.name = name
        self.input = input
    }
}

public struct ToolResultBlock: Sendable, Equatable {
    public let toolUseID: String
    public let content: JSONValue?
    public let isError: Bool?

    public init(toolUseID: String, content: JSONValue? = nil, isError: Bool? = nil) {
        self.toolUseID = toolUseID
        self.content = content
        self.isError = isError
    }
}

/// Name of a tool the API runs server-side on the model's behalf.
///
/// The set of server tools grows over time, so unknown names are kept as-is.
public struct ServerToolName: OpenStringValue {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let advisor: ServerToolName = "advisor"
    public static let webSearch: ServerToolName = "web_search"
    public static let webFetch: ServerToolName = "web_fetch"
    public static let codeExecution: ServerToolName = "code_execution"
    public static let bashCodeExecution: ServerToolName = "bash_code_execution"
    public static let textEditorCodeExecution: ServerToolName = "text_editor_code_execution"
    public static let toolSearchToolRegex: ServerToolName = "tool_search_tool_regex"
    public static let toolSearchToolBM25: ServerToolName = "tool_search_tool_bm25"
}

/// A server-side tool call (for example `advisor` or `web_search`).
///
/// The API executes these tools itself, so callers never return a result for them.
public struct ServerToolUseBlock: Sendable, Equatable {
    public let id: String
    public let name: ServerToolName
    public let input: [String: JSONValue]

    public init(id: String, name: ServerToolName, input: [String: JSONValue]) {
        self.id = id
        self.name = name
        self.input = input
    }
}

/// The result of a server-side tool call.
///
/// `content` is the tool-specific payload as sent by the API; inspect
/// `content["type"]` to tell result shapes apart.
public struct ServerToolResultBlock: Sendable, Equatable {
    public let toolUseID: String
    public let content: [String: JSONValue]

    public init(toolUseID: String, content: [String: JSONValue]) {
        self.toolUseID = toolUseID
        self.content = content
    }
}

public enum ContentBlock: Sendable, Equatable {
    case text(TextBlock)
    case thinking(ThinkingBlock)
    case toolUse(ToolUseBlock)
    case toolResult(ToolResultBlock)
    case serverToolUse(ServerToolUseBlock)
    case serverToolResult(ServerToolResultBlock)
}

public enum AssistantMessageError: String, Sendable, Equatable {
    case authenticationFailed = "authentication_failed"
    case billingError = "billing_error"
    case rateLimit = "rate_limit"
    case invalidRequest = "invalid_request"
    case serverError = "server_error"
    case unknown
}

/// Provenance of a user-role message, or of the message that started a turn
/// when attached to a ``ResultMessage``. `nil` means the CLI did not attribute
/// the message. All fields the CLI sends are kept in ``raw``.
public struct MessageOrigin: Sendable, Equatable {
    public let kind: MessageOriginKind
    public let raw: [String: JSONValue]

    public init(kind: MessageOriginKind, raw: [String: JSONValue] = [:]) {
        self.kind = kind
        var raw = raw
        raw["kind"] = .string(kind.rawValue)
        self.raw = raw
    }

    /// Parses an origin object; anything without a string `kind` is treated as absent.
    init?(json: JSONValue?) {
        guard let object = json?.objectValue, let kind = object["kind"]?.stringValue else {
            return nil
        }
        self.kind = MessageOriginKind(rawValue: kind)
        self.raw = object
    }

    public var server: String? { raw["server"]?.stringValue }
    public var from: String? { raw["from"]?.stringValue }
    public var name: String? { raw["name"]?.stringValue }
    public var fromSession: String? { raw["fromSession"]?.stringValue }
    public var senderTaskID: String? { raw["senderTaskId"]?.stringValue }
    public var body: String? { raw["body"]?.stringValue }
    public var verifiedPeerPID: Int? { raw["verifiedPeerPid"]?.intValue }
    public var subkind: TaskNotificationOriginSubkind? {
        raw["subkind"]?.stringValue.map(TaskNotificationOriginSubkind.init(rawValue:))
    }
}

public struct UserMessage: Sendable, Equatable {
    public let content: UserContent
    public let uuid: String?
    public let parentToolUseID: String?
    public let toolUseResult: JSONValue?
    public let origin: MessageOrigin?

    public init(
        content: UserContent,
        uuid: String? = nil,
        parentToolUseID: String? = nil,
        toolUseResult: JSONValue? = nil,
        origin: MessageOrigin? = nil
    ) {
        self.content = content
        self.uuid = uuid
        self.parentToolUseID = parentToolUseID
        self.toolUseResult = toolUseResult
        self.origin = origin
    }
}

public enum UserContent: Sendable, Equatable {
    case text(String)
    case blocks([ContentBlock])
}

public struct AssistantMessage: Sendable, Equatable {
    public let content: [ContentBlock]
    public let model: String
    public let parentToolUseID: String?
    public let error: AssistantMessageError?
    /// Per-turn API usage, as sent by the CLI.
    public let usage: [String: JSONValue]?
    public let messageID: String?
    public let stopReason: String?
    public let sessionID: String?
    public let uuid: String?
    /// Matches ``ResultMessage/userMessageUUID``; set on the first top-level
    /// assistant message after that value is set or changes.
    public let userMessageUUID: String?
    public let userMessageUUIDs: [String]?

    public init(
        content: [ContentBlock],
        model: String,
        parentToolUseID: String? = nil,
        error: AssistantMessageError? = nil,
        usage: [String: JSONValue]? = nil,
        messageID: String? = nil,
        stopReason: String? = nil,
        sessionID: String? = nil,
        uuid: String? = nil,
        userMessageUUID: String? = nil,
        userMessageUUIDs: [String]? = nil
    ) {
        self.content = content
        self.model = model
        self.parentToolUseID = parentToolUseID
        self.error = error
        self.usage = usage
        self.messageID = messageID
        self.stopReason = stopReason
        self.sessionID = sessionID
        self.uuid = uuid
        self.userMessageUUID = userMessageUUID
        self.userMessageUUIDs = userMessageUUIDs
    }
}

public struct TaskUsage: Sendable, Equatable, Codable {
    public let totalTokens: Int
    public let toolUses: Int
    public let durationMS: Int

    public init(totalTokens: Int, toolUses: Int, durationMS: Int) {
        self.totalTokens = totalTokens
        self.toolUses = toolUses
        self.durationMS = durationMS
    }

    enum CodingKeys: String, CodingKey {
        case totalTokens = "total_tokens"
        case toolUses = "tool_uses"
        case durationMS = "duration_ms"
    }
}

public struct SystemMessage: Sendable, Equatable {
    public let subtype: String
    public let data: [String: JSONValue]

    public init(subtype: String, data: [String: JSONValue]) {
        self.subtype = subtype
        self.data = data
    }

    /// Typed view of ``data`` when ``subtype`` is `init`; `nil` otherwise.
    public var initData: SystemInitData? {
        subtype == "init" ? SystemInitData(data) : nil
    }
}

/// Session metadata from a `system`/`init` message. The CLI does not
/// guarantee every field, so all are optional; ``raw`` keeps the full payload.
public struct SystemInitData: Sendable, Equatable {
    public struct MCPServer: Sendable, Equatable {
        public let name: String
        public let status: String
        /// Where the definition came from: `sdk`, `plugin`, or a config scope.
        public let source: String?
    }

    public struct Plugin: Sendable, Equatable {
        public let name: String
        public let path: String
        public let version: String?
    }

    public struct PluginError: Sendable, Equatable {
        /// `name@marketplace`, or a positional tag such as `inline[0]`.
        public let plugin: String
        /// Failure category from an open set.
        public let type: String
        public let message: String
        public let path: String?
    }

    public let raw: [String: JSONValue]

    public init(_ raw: [String: JSONValue]) {
        self.raw = raw
    }

    public var uuid: String? { raw["uuid"]?.stringValue }
    public var sessionID: String? { raw["session_id"]?.stringValue }
    public var agents: [String]? { raw["agents"]?.stringArrayValue }
    public var apiKeySource: String? { raw["apiKeySource"]?.stringValue }
    public var betas: [String]? { raw["betas"]?.stringArrayValue }
    public var claudeCodeVersion: String? { raw["claude_code_version"]?.stringValue }
    public var cwd: String? { raw["cwd"]?.stringValue }
    public var tools: [String]? { raw["tools"]?.stringArrayValue }
    public var model: String? { raw["model"]?.stringValue }
    public var permissionMode: String? { raw["permissionMode"]?.stringValue }
    public var slashCommands: [String]? { raw["slash_commands"]?.stringArrayValue }
    public var terminalSlashCommands: [String]? { raw["terminal_slash_commands"]?.stringArrayValue }
    public var outputStyle: String? { raw["output_style"]?.stringValue }
    public var skills: [String]? { raw["skills"]?.stringArrayValue }
    /// Protocol capabilities for feature detection; an open set.
    public var capabilities: [String]? { raw["capabilities"]?.stringArrayValue }
    public var fastModeState: FastModeState? {
        raw["fast_mode_state"]?.stringValue.map(FastModeState.init(rawValue:))
    }
    public var fastModeDisabledReason: FastModeDisabledReason? {
        raw["fast_mode_disabled_reason"]?.stringValue.map(FastModeDisabledReason.init(rawValue:))
    }

    public var mcpServers: [MCPServer]? {
        raw["mcp_servers"]?.arrayValue?.compactMap { value in
            guard let object = value.objectValue,
                  let name = object["name"]?.stringValue,
                  let status = object["status"]?.stringValue
            else { return nil }
            return MCPServer(name: name, status: status, source: object["source"]?.stringValue)
        }
    }

    public var plugins: [Plugin]? {
        raw["plugins"]?.arrayValue?.compactMap { value in
            guard let object = value.objectValue,
                  let name = object["name"]?.stringValue,
                  let path = object["path"]?.stringValue
            else { return nil }
            return Plugin(name: name, path: path, version: object["version"]?.stringValue)
        }
    }

    /// Plugin load failures. An absent key does not by itself mean a clean load.
    public var pluginErrors: [PluginError]? {
        raw["plugin_errors"]?.arrayValue?.compactMap { value in
            guard let object = value.objectValue,
                  let plugin = object["plugin"]?.stringValue,
                  let type = object["type"]?.stringValue,
                  let message = object["message"]?.stringValue
            else { return nil }
            return PluginError(plugin: plugin, type: type, message: message, path: object["path"]?.stringValue)
        }
    }
}

public struct TaskStartedMessage: Sendable, Equatable {
    public let taskID: String
    public let description: String
    public let uuid: String
    public let sessionID: String
    public let toolUseID: String?
    public let taskType: String?
    public let raw: SystemMessage
}

public struct TaskProgressMessage: Sendable, Equatable {
    public let taskID: String
    public let description: String
    public let usage: TaskUsage
    public let uuid: String
    public let sessionID: String
    public let toolUseID: String?
    public let lastToolName: String?
    public let raw: SystemMessage
}

public enum TaskNotificationStatus: String, Sendable, Equatable, Codable {
    case completed
    case failed
    case stopped
}

public struct TaskNotificationMessage: Sendable, Equatable {
    public let taskID: String
    public let status: TaskNotificationStatus
    public let outputFile: String
    public let summary: String
    public let uuid: String
    public let sessionID: String
    public let toolUseID: String?
    public let usage: TaskUsage?
    public let raw: SystemMessage
}

/// Per-model usage from a result's `modelUsage` field. Keys follow the CLI's
/// camelCase wire format; ``raw`` keeps fields not modeled here.
public struct ModelUsage: Sendable, Equatable {
    public let raw: [String: JSONValue]

    public init(_ raw: [String: JSONValue]) {
        self.raw = raw
    }

    public var inputTokens: Int? { raw["inputTokens"]?.intValue }
    public var outputTokens: Int? { raw["outputTokens"]?.intValue }
    public var cacheReadInputTokens: Int? { raw["cacheReadInputTokens"]?.intValue }
    public var cacheCreationInputTokens: Int? { raw["cacheCreationInputTokens"]?.intValue }
    public var webSearchRequests: Int? { raw["webSearchRequests"]?.intValue }
    public var costUSD: Double? { raw["costUSD"]?.numberValue }
    public var contextWindow: Int? { raw["contextWindow"]?.intValue }
    public var maxOutputTokens: Int? { raw["maxOutputTokens"]?.intValue }
    public var canonicalModel: String? { raw["canonicalModel"]?.stringValue }
    public var provider: String? { raw["provider"]?.stringValue }
}

/// A tool call deferred by a PreToolUse hook returning `permissionDecision: "defer"`.
public struct DeferredToolUse: Sendable, Equatable {
    public let id: String
    public let name: String
    public let input: [String: JSONValue]

    public init(id: String, name: String, input: [String: JSONValue]) {
        self.id = id
        self.name = name
        self.input = input
    }
}

public struct ResultMessage: Sendable, Equatable {
    public let subtype: String
    public let durationMS: Int
    public let durationAPIMS: Int
    public let isError: Bool
    public let numberOfTurns: Int
    public let sessionID: String
    public let stopReason: String?
    public let totalCostUSD: Double?
    public let usage: [String: JSONValue]?
    public let result: String?
    public let structuredOutput: JSONValue?
    public let modelUsage: [String: ModelUsage]?
    public let permissionDenials: [JSONValue]?
    public let deferredToolUse: DeferredToolUse?
    public let errors: [String]?
    public let apiErrorStatus: Int?
    public let uuid: String?
    /// Why the run ended (for example `max_turns`, `api_error`, `aborted_tools`).
    public let terminalReason: String?
    /// What started the turn. A prompt sent during an injected turn can be
    /// answered inside it, so match ``userMessageUUIDs`` to find your result.
    public let origin: MessageOrigin?
    public let userMessageUUID: String?
    public let userMessageUUIDs: [String]?

    public init(
        subtype: String,
        durationMS: Int,
        durationAPIMS: Int,
        isError: Bool,
        numberOfTurns: Int,
        sessionID: String,
        stopReason: String? = nil,
        totalCostUSD: Double? = nil,
        usage: [String: JSONValue]? = nil,
        result: String? = nil,
        structuredOutput: JSONValue? = nil,
        modelUsage: [String: ModelUsage]? = nil,
        permissionDenials: [JSONValue]? = nil,
        deferredToolUse: DeferredToolUse? = nil,
        errors: [String]? = nil,
        apiErrorStatus: Int? = nil,
        uuid: String? = nil,
        terminalReason: String? = nil,
        origin: MessageOrigin? = nil,
        userMessageUUID: String? = nil,
        userMessageUUIDs: [String]? = nil
    ) {
        self.modelUsage = modelUsage
        self.permissionDenials = permissionDenials
        self.deferredToolUse = deferredToolUse
        self.errors = errors
        self.apiErrorStatus = apiErrorStatus
        self.uuid = uuid
        self.terminalReason = terminalReason
        self.origin = origin
        self.userMessageUUID = userMessageUUID
        self.userMessageUUIDs = userMessageUUIDs
        self.subtype = subtype
        self.durationMS = durationMS
        self.durationAPIMS = durationAPIMS
        self.isError = isError
        self.numberOfTurns = numberOfTurns
        self.sessionID = sessionID
        self.stopReason = stopReason
        self.totalCostUSD = totalCostUSD
        self.usage = usage
        self.result = result
        self.structuredOutput = structuredOutput
    }
}

public struct StreamEventMessage: Sendable, Equatable {
    public let uuid: String
    public let sessionID: String
    public let event: JSONValue
    public let parentToolUseID: String?
    public let userMessageUUID: String?
    public let userMessageUUIDs: [String]?

    public init(
        uuid: String,
        sessionID: String,
        event: JSONValue,
        parentToolUseID: String? = nil,
        userMessageUUID: String? = nil,
        userMessageUUIDs: [String]? = nil
    ) {
        self.uuid = uuid
        self.sessionID = sessionID
        self.event = event
        self.parentToolUseID = parentToolUseID
        self.userMessageUUID = userMessageUUID
        self.userMessageUUIDs = userMessageUUIDs
    }
}

/// A task lifecycle patch (`system`/`task_updated`). A background task's
/// terminal state can arrive only here, without a task notification, so clear
/// active task tracking when ``status`` is terminal.
public struct TaskUpdatedMessage: Sendable, Equatable {
    public let taskID: String
    /// The changed fields, for example `status` and `end_time`.
    public let patch: [String: JSONValue]
    public let status: TaskUpdatedStatus?
    public let sessionID: String?
    public let uuid: String?
    public let raw: SystemMessage
}

/// A hook lifecycle event (`hook_started` / `hook_response`), emitted when
/// `includeHookEvents` is enabled.
public struct HookEventMessage: Sendable, Equatable {
    /// `hook_started` or `hook_response`.
    public let subtype: String
    /// Hook event name, for example `PreToolUse`.
    public let hookEventName: String
    public let sessionID: String?
    public let uuid: String?
    public let raw: SystemMessage
}

/// Rate limit state reported when it changes.
public struct RateLimitInfo: Sendable, Equatable {
    public let status: RateLimitStatus
    /// Unix timestamp when the window resets.
    public let resetsAt: Int?
    public let rateLimitType: RateLimitType?
    /// Fraction of the limit consumed (0.0 - 1.0).
    public let utilization: Double?
    public let overageStatus: RateLimitStatus?
    public let overageResetsAt: Int?
    public let overageDisabledReason: String?
    /// Full payload, including fields not modeled above.
    public let raw: [String: JSONValue]
}

/// Emitted when the rate limit status transitions, for example from
/// `allowed` to `allowed_warning`.
public struct RateLimitEvent: Sendable, Equatable {
    public let rateLimitInfo: RateLimitInfo
    public let uuid: String
    public let sessionID: String
}

/// The conversation was reset mid-session (for example after `/clear`).
/// Running totals on later results restart from zero; messages after the reset
/// carry a new session ID.
public struct ConversationResetMessage: Sendable, Equatable {
    /// Identifier for the fresh conversation; not the next session ID.
    public let newConversationID: String
    public let uuid: String
    /// The outgoing session's ID.
    public let sessionID: String
}

public enum Message: Sendable, Equatable {
    case user(UserMessage)
    case assistant(AssistantMessage)
    case system(SystemMessage)
    case taskStarted(TaskStartedMessage)
    case taskProgress(TaskProgressMessage)
    case taskNotification(TaskNotificationMessage)
    case taskUpdated(TaskUpdatedMessage)
    case hookEvent(HookEventMessage)
    case result(ResultMessage)
    case streamEvent(StreamEventMessage)
    case rateLimit(RateLimitEvent)
    case conversationReset(ConversationResetMessage)
    case mirrorError(MirrorErrorMessage)
}

/// A ``SessionStore/append(_:for:)`` batch was dropped after its retries (or a
/// timed-out attempt). Non-fatal: the local transcript is intact, but the
/// store may be missing entries; ``ClaudeAgent/importSessionToStore(sessionID:store:directory:includeSubagents:batchSize:)``
/// can backfill it.
public struct MirrorErrorMessage: Sendable, Equatable {
    public let key: SessionKey?
    public let error: String
    public let uuid: String
    public let sessionID: String

    public init(key: SessionKey?, error: String, uuid: String = UUID().uuidString.lowercased()) {
        self.key = key
        self.error = error
        self.uuid = uuid
        self.sessionID = key?.sessionID ?? ""
    }
}

public struct SDKSessionInfo: Sendable, Equatable {
    public let sessionID: String
    public let summary: String
    public let lastModified: Int
    public let fileSize: Int
    public let customTitle: String?
    public let firstPrompt: String?
    public let gitBranch: String?
    public let cwd: String?
    /// User-set session tag.
    public let tag: String?
    /// Creation time in milliseconds since epoch, from the first entry's timestamp.
    public let createdAt: Int?

    public init(
        sessionID: String,
        summary: String,
        lastModified: Int,
        fileSize: Int,
        customTitle: String? = nil,
        firstPrompt: String? = nil,
        gitBranch: String? = nil,
        cwd: String? = nil,
        tag: String? = nil,
        createdAt: Int? = nil
    ) {
        self.tag = tag
        self.createdAt = createdAt
        self.sessionID = sessionID
        self.summary = summary
        self.lastModified = lastModified
        self.fileSize = fileSize
        self.customTitle = customTitle
        self.firstPrompt = firstPrompt
        self.gitBranch = gitBranch
        self.cwd = cwd
    }
}

public enum SessionTranscriptMessageType: String, Sendable, Equatable {
    case user
    case assistant
}

public struct SessionTranscriptMessage: Sendable, Equatable {
    public let type: SessionTranscriptMessageType
    public let uuid: String
    public let sessionID: String
    public let message: JSONValue
    /// For subagent messages: the parent session's Agent `tool_use` ID that
    /// spawned the subagent. Always `nil` for top-level session messages.
    public let parentToolUseID: String?
    /// For subagent messages: the agent ID of the subagent that spawned this
    /// one, or `nil` when the main session spawned it.
    public let parentAgentID: String?

    public init(
        type: SessionTranscriptMessageType,
        uuid: String,
        sessionID: String,
        message: JSONValue,
        parentToolUseID: String? = nil,
        parentAgentID: String? = nil
    ) {
        self.type = type
        self.uuid = uuid
        self.sessionID = sessionID
        self.message = message
        self.parentToolUseID = parentToolUseID
        self.parentAgentID = parentAgentID
    }
}

/// One category in a ``ContextUsageResponse``.
public struct ContextUsageCategory: Sendable, Equatable {
    public let name: String
    public let tokens: Int
    public let color: String
    public let isDeferred: Bool?

    public init(name: String, tokens: Int, color: String, isDeferred: Bool? = nil) {
        self.name = name
        self.tokens = tokens
        self.color = color
        self.isDeferred = isDeferred
    }
}

/// Context window usage by category, as shown by the CLI's `/context`
/// command. Detailed breakdowns (memory files, MCP tools, agents, grid rows,
/// system prompt sections) stay available in ``raw``.
public struct ContextUsageResponse: Sendable, Equatable {
    public let raw: [String: JSONValue]

    public init(_ raw: [String: JSONValue]) {
        self.raw = raw
    }

    public var categories: [ContextUsageCategory] {
        (raw["categories"]?.arrayValue ?? []).compactMap { value in
            guard let object = value.objectValue,
                  let name = object["name"]?.stringValue,
                  let tokens = object["tokens"]?.intValue
            else { return nil }
            return ContextUsageCategory(
                name: name,
                tokens: tokens,
                color: object["color"]?.stringValue ?? "",
                isDeferred: object["isDeferred"]?.boolValue
            )
        }
    }

    public var totalTokens: Int? { raw["totalTokens"]?.intValue }
    /// Effective context limit.
    public var maxTokens: Int? { raw["maxTokens"]?.intValue }
    public var rawMaxTokens: Int? { raw["rawMaxTokens"]?.intValue }
    /// Percent of the context used (0-100).
    public var percentage: Double? { raw["percentage"]?.numberValue }
    public var model: String? { raw["model"]?.stringValue }
    public var isAutoCompactEnabled: Bool? { raw["isAutoCompactEnabled"]?.boolValue }
    public var autoCompactThreshold: Int? { raw["autoCompactThreshold"]?.intValue }
    public var memoryFiles: [JSONValue]? { raw["memoryFiles"]?.arrayValue }
    public var mcpTools: [JSONValue]? { raw["mcpTools"]?.arrayValue }
    public var agents: [JSONValue]? { raw["agents"]?.arrayValue }
}
