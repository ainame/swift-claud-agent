import Foundation

public enum PermissionMode: String, Sendable, Codable, Equatable {
    case `default`
    case acceptEdits
    case plan
    case bypassPermissions
}

public enum ExtraArgumentValue: Sendable, Equatable {
    case flag
    case value(String)
}

public enum SettingSource: String, Sendable, Codable, Equatable {
    case user
    case project
    case local
}

public enum AgentModel: String, Sendable, Codable, Equatable {
    case sonnet
    case opus
    case haiku
    case inherit
}

public struct AgentDefinition: Sendable, Codable, Equatable {
    public let description: String
    public let prompt: String
    public let tools: [String]?
    public let model: AgentModel?

    public init(description: String, prompt: String, tools: [String]? = nil, model: AgentModel? = nil) {
        self.description = description
        self.prompt = prompt
        self.tools = tools
        self.model = model
    }
}

public enum HookEvent: String, Sendable, Codable, Equatable, CaseIterable {
    case preToolUse = "PreToolUse"
    case postToolUse = "PostToolUse"
    case postToolUseFailure = "PostToolUseFailure"
    case userPromptSubmit = "UserPromptSubmit"
    case stop = "Stop"
    case subagentStop = "SubagentStop"
    case preCompact = "PreCompact"
    case notification = "Notification"
    case subagentStart = "SubagentStart"
    case permissionRequest = "PermissionRequest"
}

public enum PermissionUpdateDestination: String, Sendable, Codable, Equatable {
    case userSettings
    case projectSettings
    case localSettings
    case session
}

public enum PermissionBehavior: String, Sendable, Codable, Equatable {
    case allow
    case deny
    case ask
}

public struct PermissionRuleValue: Sendable, Codable, Equatable {
    public let toolName: String
    public let ruleContent: String?

    public init(toolName: String, ruleContent: String? = nil) {
        self.toolName = toolName
        self.ruleContent = ruleContent
    }
}

public enum PermissionUpdateKind: String, Sendable, Codable, Equatable {
    case addRules
    case replaceRules
    case removeRules
    case setMode
    case addDirectories
    case removeDirectories
}

public struct PermissionUpdate: Sendable, Codable, Equatable {
    public let type: PermissionUpdateKind
    public let rules: [PermissionRuleValue]?
    public let behavior: PermissionBehavior?
    public let mode: PermissionMode?
    public let directories: [String]?
    public let destination: PermissionUpdateDestination?

    public init(
        type: PermissionUpdateKind,
        rules: [PermissionRuleValue]? = nil,
        behavior: PermissionBehavior? = nil,
        mode: PermissionMode? = nil,
        directories: [String]? = nil,
        destination: PermissionUpdateDestination? = nil
    ) {
        self.type = type
        self.rules = rules
        self.behavior = behavior
        self.mode = mode
        self.directories = directories
        self.destination = destination
    }

    public init(jsonValue: JSONValue) throws {
        guard let object = jsonValue.objectValue else {
            throw ClaudeAgentError.invalidMessage("PermissionUpdate must be an object")
        }
        guard let typeString = object["type"]?.stringValue, let type = PermissionUpdateKind(rawValue: typeString) else {
            throw ClaudeAgentError.invalidMessage("PermissionUpdate missing type")
        }
        self.type = type
        self.rules = try object["rules"]?.arrayValue?.map { value in
            guard let rule = value.objectValue, let toolName = rule["toolName"]?.stringValue else {
                throw ClaudeAgentError.invalidMessage("PermissionUpdate rule missing toolName")
            }
            return PermissionRuleValue(toolName: toolName, ruleContent: rule["ruleContent"]?.stringValue)
        }
        self.behavior = object["behavior"]?.stringValue.flatMap(PermissionBehavior.init(rawValue:))
        self.mode = object["mode"]?.stringValue.flatMap(PermissionMode.init(rawValue:))
        self.directories = object["directories"]?.arrayValue?.compactMap(\.stringValue)
        self.destination = object["destination"]?.stringValue.flatMap(PermissionUpdateDestination.init(rawValue:))
    }

    public var jsonValue: JSONValue {
        var result: [String: JSONValue] = [
            "type": .string(type.rawValue),
        ]
        if let rules {
            result["rules"] = .array(rules.map {
                .object([
                    "toolName": .string($0.toolName),
                    "ruleContent": $0.ruleContent.map(JSONValue.string) ?? .null,
                ])
            })
        }
        if let behavior {
            result["behavior"] = .string(behavior.rawValue)
        }
        if let mode {
            result["mode"] = .string(mode.rawValue)
        }
        if let directories {
            result["directories"] = .array(directories.map(JSONValue.string))
        }
        if let destination {
            result["destination"] = .string(destination.rawValue)
        }
        return .object(result)
    }
}

public struct HookContext: Sendable, Equatable {
    public let signal: JSONValue?

    public init(signal: JSONValue? = nil) {
        self.signal = signal
    }
}

public typealias HookInput = [String: JSONValue]

public struct HookOutput: Sendable, Equatable {
    public var isAsync: Bool?
    public var asyncTimeout: Int?
    public var shouldContinue: Bool?
    public var suppressOutput: Bool?
    public var stopReason: String?
    public var decision: String?
    public var systemMessage: String?
    public var reason: String?
    public var hookSpecificOutput: JSONValue?

    public init(
        isAsync: Bool? = nil,
        asyncTimeout: Int? = nil,
        shouldContinue: Bool? = nil,
        suppressOutput: Bool? = nil,
        stopReason: String? = nil,
        decision: String? = nil,
        systemMessage: String? = nil,
        reason: String? = nil,
        hookSpecificOutput: JSONValue? = nil
    ) {
        self.isAsync = isAsync
        self.asyncTimeout = asyncTimeout
        self.shouldContinue = shouldContinue
        self.suppressOutput = suppressOutput
        self.stopReason = stopReason
        self.decision = decision
        self.systemMessage = systemMessage
        self.reason = reason
        self.hookSpecificOutput = hookSpecificOutput
    }

    public var jsonObject: [String: JSONValue] {
        var result: [String: JSONValue] = [:]
        if let isAsync { result["async_"] = .bool(isAsync) }
        if let asyncTimeout { result["asyncTimeout"] = .number(Double(asyncTimeout)) }
        if let shouldContinue { result["continue_"] = .bool(shouldContinue) }
        if let suppressOutput { result["suppressOutput"] = .bool(suppressOutput) }
        if let stopReason { result["stopReason"] = .string(stopReason) }
        if let decision { result["decision"] = .string(decision) }
        if let systemMessage { result["systemMessage"] = .string(systemMessage) }
        if let reason { result["reason"] = .string(reason) }
        if let hookSpecificOutput { result["hookSpecificOutput"] = hookSpecificOutput }
        return result
    }
}

public typealias HookCallback = @Sendable (HookInput, String?, HookContext) async throws -> HookOutput

public struct HookMatcher: Sendable {
    public let matcher: String?
    public let hooks: [HookCallback]
    public let timeout: Double?

    public init(matcher: String? = nil, hooks: [HookCallback] = [], timeout: Double? = nil) {
        self.matcher = matcher
        self.hooks = hooks
        self.timeout = timeout
    }
}

public struct ToolPermissionContext: Sendable, Equatable {
    public let signal: JSONValue?
    public let suggestions: [PermissionUpdate]

    public init(signal: JSONValue? = nil, suggestions: [PermissionUpdate] = []) {
        self.signal = signal
        self.suggestions = suggestions
    }
}

public enum PermissionResult: Sendable, Equatable {
    case allow(updatedInput: [String: JSONValue]? = nil, updatedPermissions: [PermissionUpdate]? = nil)
    case deny(message: String, interrupt: Bool = false)
}

public typealias CanUseToolHandler = @Sendable (String, [String: JSONValue], ToolPermissionContext) async throws -> PermissionResult

public struct SDKMCPToolResponse: Sendable, Equatable {
    public let content: [JSONValue]
    public let isError: Bool

    public init(content: [JSONValue], isError: Bool = false) {
        self.content = content
        self.isError = isError
    }
}

public typealias SDKMCPToolHandler = @Sendable ([String: JSONValue]) async throws -> SDKMCPToolResponse

public struct SDKMCPTool: Sendable {
    public let name: String
    public let description: String
    public let inputSchema: [String: JSONValue]
    public let handler: SDKMCPToolHandler
    public let annotations: [String: JSONValue]?

    public init(
        name: String,
        description: String,
        inputSchema: [String: JSONValue],
        annotations: [String: JSONValue]? = nil,
        handler: @escaping SDKMCPToolHandler
    ) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
        self.annotations = annotations
        self.handler = handler
    }
}

public struct SDKMCPServer: Sendable {
    public let name: String
    public let version: String
    public let tools: [SDKMCPTool]

    public init(name: String, version: String = "1.0.0", tools: [SDKMCPTool] = []) {
        self.name = name
        self.version = version
        self.tools = tools
    }
}

public func createSDKMCPServer(
    name: String,
    version: String = "1.0.0",
    tools: [SDKMCPTool] = []
) -> SDKMCPServer {
    SDKMCPServer(name: name, version: version, tools: tools)
}

public struct MCPToolAnnotations: Sendable, Codable, Equatable {
    public let readOnly: Bool?
    public let destructive: Bool?
    public let openWorld: Bool?
}

public struct MCPToolInfo: Sendable, Codable, Equatable {
    public let name: String
    public let description: String?
    public let annotations: MCPToolAnnotations?
}

public struct MCPServerInfo: Sendable, Codable, Equatable {
    public let name: String
    public let version: String
}

public enum MCPServerConnectionStatus: String, Sendable, Codable, Equatable {
    case connected
    case failed
    case needsAuth = "needs-auth"
    case pending
    case disabled
}

public struct MCPServerStatus: Sendable, Codable, Equatable {
    public let name: String
    public let status: MCPServerConnectionStatus
    public let serverInfo: MCPServerInfo?
    public let error: String?
    public let config: JSONValue?
    public let scope: String?
    public let tools: [MCPToolInfo]?
}

public struct MCPStatusResponse: Sendable, Codable, Equatable {
    public let mcpServers: [MCPServerStatus]
}

public struct ServerInfo: Sendable, Codable, Equatable {
    public let commands: [JSONValue]
    public let outputStyle: String?
}

public enum MCPServerConfiguration: Sendable, Equatable {
    case sdk(name: String, server: SDKMCPServer)
    case stdio(command: String, args: [String] = [], env: [String: String] = [:])
    case sse(url: String, headers: [String: String] = [:])
    case http(url: String, headers: [String: String] = [:])

    var cliRepresentation: [String: Any] {
        switch self {
        case .sdk(let name, _):
            return [
                "type": "sdk",
                "name": name,
            ]
        case .stdio(let command, let args, let env):
            var result: [String: Any] = ["command": command]
            if !args.isEmpty {
                result["args"] = args
            }
            if !env.isEmpty {
                result["env"] = env
            }
            return result
        case .sse(let url, let headers):
            var result: [String: Any] = [
                "type": "sse",
                "url": url,
            ]
            if !headers.isEmpty {
                result["headers"] = headers
            }
            return result
        case .http(let url, let headers):
            var result: [String: Any] = [
                "type": "http",
                "url": url,
            ]
            if !headers.isEmpty {
                result["headers"] = headers
            }
            return result
        }
    }

    var sdkServer: SDKMCPServer? {
        guard case .sdk(_, let server) = self else { return nil }
        return server
    }

    public static func == (lhs: MCPServerConfiguration, rhs: MCPServerConfiguration) -> Bool {
        switch (lhs, rhs) {
        case let (.sdk(leftName, leftServer), .sdk(rightName, rightServer)):
            return leftName == rightName &&
                leftServer.name == rightServer.name &&
                leftServer.version == rightServer.version &&
                leftServer.tools.map(\.name) == rightServer.tools.map(\.name)
        case let (.stdio(leftCommand, leftArgs, leftEnv), .stdio(rightCommand, rightArgs, rightEnv)):
            return leftCommand == rightCommand && leftArgs == rightArgs && leftEnv == rightEnv
        case let (.sse(leftURL, leftHeaders), .sse(rightURL, rightHeaders)):
            return leftURL == rightURL && leftHeaders == rightHeaders
        case let (.http(leftURL, leftHeaders), .http(rightURL, rightHeaders)):
            return leftURL == rightURL && leftHeaders == rightHeaders
        default:
            return false
        }
    }
}

public struct ClaudeAgentOptions: Sendable, Equatable {
    public var cliPath: String?
    public var cwd: String?
    public var systemPrompt: String?
    public var appendSystemPrompt: String?
    public var allowedTools: [String]
    public var disallowedTools: [String]
    public var maxTurns: Int?
    public var maxBudgetUSD: Double?
    public var model: String?
    public var fallbackModel: String?
    public var permissionPromptToolName: String?
    public var permissionMode: PermissionMode?
    public var continueConversation: Bool
    public var resume: String?
    public var settings: String?
    public var addDirectories: [String]
    public var includePartialMessages: Bool
    public var extraArguments: [String: ExtraArgumentValue]
    public var env: [String: String]
    public var skipVersionCheck: Bool
    public var stderrHandler: (@Sendable (String) -> Void)?
    public var canUseTool: CanUseToolHandler?
    public var hooks: [HookEvent: [HookMatcher]]
    public var mcpServers: [String: MCPServerConfiguration]
    public var agents: [String: AgentDefinition]
    public var settingSources: [SettingSource]?

    public init(
        cliPath: String? = nil,
        cwd: String? = nil,
        systemPrompt: String? = nil,
        appendSystemPrompt: String? = nil,
        allowedTools: [String] = [],
        disallowedTools: [String] = [],
        maxTurns: Int? = nil,
        maxBudgetUSD: Double? = nil,
        model: String? = nil,
        fallbackModel: String? = nil,
        permissionPromptToolName: String? = nil,
        permissionMode: PermissionMode? = nil,
        continueConversation: Bool = false,
        resume: String? = nil,
        settings: String? = nil,
        addDirectories: [String] = [],
        includePartialMessages: Bool = false,
        extraArguments: [String: ExtraArgumentValue] = [:],
        env: [String: String] = [:],
        skipVersionCheck: Bool = false,
        stderrHandler: (@Sendable (String) -> Void)? = nil,
        canUseTool: CanUseToolHandler? = nil,
        hooks: [HookEvent: [HookMatcher]] = [:],
        mcpServers: [String: MCPServerConfiguration] = [:],
        agents: [String: AgentDefinition] = [:],
        settingSources: [SettingSource]? = nil
    ) {
        self.cliPath = cliPath
        self.cwd = cwd
        self.systemPrompt = systemPrompt
        self.appendSystemPrompt = appendSystemPrompt
        self.allowedTools = allowedTools
        self.disallowedTools = disallowedTools
        self.maxTurns = maxTurns
        self.maxBudgetUSD = maxBudgetUSD
        self.model = model
        self.fallbackModel = fallbackModel
        self.permissionPromptToolName = permissionPromptToolName
        self.permissionMode = permissionMode
        self.continueConversation = continueConversation
        self.resume = resume
        self.settings = settings
        self.addDirectories = addDirectories
        self.includePartialMessages = includePartialMessages
        self.extraArguments = extraArguments
        self.env = env
        self.skipVersionCheck = skipVersionCheck
        self.stderrHandler = stderrHandler
        self.canUseTool = canUseTool
        self.hooks = hooks
        self.mcpServers = mcpServers
        self.agents = agents
        self.settingSources = settingSources
    }

    public static func == (lhs: ClaudeAgentOptions, rhs: ClaudeAgentOptions) -> Bool {
        lhs.cliPath == rhs.cliPath &&
            lhs.cwd == rhs.cwd &&
            lhs.systemPrompt == rhs.systemPrompt &&
            lhs.appendSystemPrompt == rhs.appendSystemPrompt &&
            lhs.allowedTools == rhs.allowedTools &&
            lhs.disallowedTools == rhs.disallowedTools &&
            lhs.maxTurns == rhs.maxTurns &&
            lhs.maxBudgetUSD == rhs.maxBudgetUSD &&
            lhs.model == rhs.model &&
            lhs.fallbackModel == rhs.fallbackModel &&
            lhs.permissionPromptToolName == rhs.permissionPromptToolName &&
            lhs.permissionMode == rhs.permissionMode &&
            lhs.continueConversation == rhs.continueConversation &&
            lhs.resume == rhs.resume &&
            lhs.settings == rhs.settings &&
            lhs.addDirectories == rhs.addDirectories &&
            lhs.includePartialMessages == rhs.includePartialMessages &&
            lhs.extraArguments == rhs.extraArguments &&
            lhs.env == rhs.env &&
            lhs.skipVersionCheck == rhs.skipVersionCheck &&
            lhs.mcpServers == rhs.mcpServers &&
            lhs.agents == rhs.agents &&
            lhs.settingSources == rhs.settingSources
    }
}

public enum JSONValue: Sendable, Equatable, Codable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()

        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()

        switch self {
        case .string(let value):
            try container.encode(value)
        case .number(let value):
            try container.encode(value)
        case .bool(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .null:
            try container.encodeNil()
        }
    }

    init(any value: Any) throws {
        switch value {
        case let value as String:
            self = .string(value)
        case let value as NSNumber:
            if CFGetTypeID(value) == CFBooleanGetTypeID() {
                self = .bool(value.boolValue)
            } else {
                self = .number(value.doubleValue)
            }
        case let value as [String: Any]:
            self = .object(try value.mapValues(JSONValue.init(any:)))
        case let value as [Any]:
            self = .array(try value.map(JSONValue.init(any:)))
        case _ as NSNull:
            self = .null
        default:
            throw ClaudeAgentError.invalidJSONLine("Unsupported JSON type: \(type(of: value))")
        }
    }

    public var stringValue: String? {
        guard case .string(let value) = self else { return nil }
        return value
    }

    public var boolValue: Bool? {
        guard case .bool(let value) = self else { return nil }
        return value
    }

    public var numberValue: Double? {
        guard case .number(let value) = self else { return nil }
        return value
    }

    public var objectValue: [String: JSONValue]? {
        guard case .object(let value) = self else { return nil }
        return value
    }

    public var arrayValue: [JSONValue]? {
        guard case .array(let value) = self else { return nil }
        return value
    }

    var foundationValue: Any {
        switch self {
        case .string(let value):
            return value
        case .number(let value):
            return value
        case .bool(let value):
            return value
        case .object(let value):
            return value.mapValues(\.foundationValue)
        case .array(let value):
            return value.map(\.foundationValue)
        case .null:
            return NSNull()
        }
    }
}
