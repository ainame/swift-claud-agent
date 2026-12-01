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
public struct ServerToolName: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.rawValue = value
    }

    public var description: String { rawValue }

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

public struct UserMessage: Sendable, Equatable {
    public let content: UserContent
    public let uuid: String?
    public let parentToolUseID: String?
    public let toolUseResult: JSONValue?

    public init(
        content: UserContent,
        uuid: String? = nil,
        parentToolUseID: String? = nil,
        toolUseResult: JSONValue? = nil
    ) {
        self.content = content
        self.uuid = uuid
        self.parentToolUseID = parentToolUseID
        self.toolUseResult = toolUseResult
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

    public init(
        content: [ContentBlock],
        model: String,
        parentToolUseID: String? = nil,
        error: AssistantMessageError? = nil
    ) {
        self.content = content
        self.model = model
        self.parentToolUseID = parentToolUseID
        self.error = error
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
        structuredOutput: JSONValue? = nil
    ) {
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

    public init(uuid: String, sessionID: String, event: JSONValue, parentToolUseID: String? = nil) {
        self.uuid = uuid
        self.sessionID = sessionID
        self.event = event
        self.parentToolUseID = parentToolUseID
    }
}

public enum Message: Sendable, Equatable {
    case user(UserMessage)
    case assistant(AssistantMessage)
    case system(SystemMessage)
    case taskStarted(TaskStartedMessage)
    case taskProgress(TaskProgressMessage)
    case taskNotification(TaskNotificationMessage)
    case result(ResultMessage)
    case streamEvent(StreamEventMessage)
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

    public init(
        sessionID: String,
        summary: String,
        lastModified: Int,
        fileSize: Int,
        customTitle: String? = nil,
        firstPrompt: String? = nil,
        gitBranch: String? = nil,
        cwd: String? = nil
    ) {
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
    public let parentToolUseID: String?

    public init(
        type: SessionTranscriptMessageType,
        uuid: String,
        sessionID: String,
        message: JSONValue,
        parentToolUseID: String? = nil
    ) {
        self.type = type
        self.uuid = uuid
        self.sessionID = sessionID
        self.message = message
        self.parentToolUseID = parentToolUseID
    }
}
