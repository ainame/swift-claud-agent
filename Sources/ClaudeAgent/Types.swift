import Foundation

public enum PermissionMode: String, Sendable, Codable, Equatable {
    case `default`
    case acceptEdits
    case plan
    case bypassPermissions
    case dontAsk
    case auto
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

public enum SdkBeta: String, Sendable, Codable, Equatable {
    case context1M20250807 = "context-1m-2025-08-07"
}

/// A subagent model: an alias (`sonnet`, `opus`, `haiku`, `inherit`) or a full model ID.
public struct AgentModel: OpenStringValue, Codable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public init(from decoder: any Decoder) throws {
        self.rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static let sonnet: AgentModel = "sonnet"
    public static let opus: AgentModel = "opus"
    public static let haiku: AgentModel = "haiku"
    public static let inherit: AgentModel = "inherit"
}

/// Where a subagent keeps its memory.
public enum AgentMemory: String, Sendable, Codable, Equatable {
    case user
    case project
    case local
}

/// An MCP server available to a subagent: a configured server's name, or an
/// inline `{name: config}` object.
public enum AgentMCPServer: Sendable, Codable, Equatable {
    case name(String)
    case inline([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let name = try? container.decode(String.self) {
            self = .name(name)
        } else {
            self = .inline(try container.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .name(let name): try container.encode(name)
        case .inline(let config): try container.encode(config)
        }
    }
}

/// A subagent's effort: a named level or a numeric value.
public enum AgentEffort: Sendable, Codable, Equatable {
    case level(EffortLevel)
    case value(Int)

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Int.self) {
            self = .value(value)
        } else {
            self = .level(try container.decode(EffortLevel.self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .level(let level): try container.encode(level)
        case .value(let value): try container.encode(value)
        }
    }
}

public struct AgentDefinition: Sendable, Codable, Equatable {
    public let description: String
    public let prompt: String
    /// Allowed tools. Passing `"Skill"` here is deprecated upstream; use `skills`.
    public let tools: [String]?
    public let disallowedTools: [String]?
    public let model: AgentModel?
    public let skills: [String]?
    public let memory: AgentMemory?
    public let mcpServers: [AgentMCPServer]?
    public let initialPrompt: String?
    public let maxTurns: Int?
    public let background: Bool?
    public let effort: AgentEffort?
    public let permissionMode: PermissionMode?

    public init(
        description: String,
        prompt: String,
        tools: [String]? = nil,
        model: AgentModel? = nil,
        disallowedTools: [String]? = nil,
        skills: [String]? = nil,
        memory: AgentMemory? = nil,
        mcpServers: [AgentMCPServer]? = nil,
        initialPrompt: String? = nil,
        maxTurns: Int? = nil,
        background: Bool? = nil,
        effort: AgentEffort? = nil,
        permissionMode: PermissionMode? = nil
    ) {
        self.description = description
        self.prompt = prompt
        self.tools = tools
        self.model = model
        self.disallowedTools = disallowedTools
        self.skills = skills
        self.memory = memory
        self.mcpServers = mcpServers
        self.initialPrompt = initialPrompt
        self.maxTurns = maxTurns
        self.background = background
        self.effort = effort
        self.permissionMode = permissionMode
    }
}

public struct SystemPromptPreset: Sendable, Codable, Equatable {
    public let type: String
    public let preset: String
    public let append: String?
    /// Strip per-user dynamic sections (working directory, memory, git status)
    /// so the prompt stays cacheable across users. Older CLIs ignore it.
    public let excludeDynamicSections: Bool?
    /// Whether the session keeps the system prompt recorded on its first
    /// request. `nil` leaves the CLI default. Requires Claude Code 2.1.257+.
    public let snapshot: Bool?

    public init(append: String? = nil, excludeDynamicSections: Bool? = nil, snapshot: Bool? = nil) {
        self.type = "preset"
        self.preset = "claude_code"
        self.append = append
        self.excludeDynamicSections = excludeDynamicSections
        self.snapshot = snapshot
    }
}

public enum SystemPromptConfiguration: Sendable, Equatable {
    case text(String)
    case preset(SystemPromptPreset)
    /// A custom prompt that can also set `snapshot` (see ``SystemPromptPreset/snapshot``).
    case custom(prompt: String, snapshot: Bool? = nil)
    /// Read the system prompt from a file (`--system-prompt-file`).
    case file(path: String)
}

/// Which skills to enable for the main session. Setting this adds the matching
/// `Skill` rules to `allowedTools` and, when `settingSources` is unset,
/// defaults it to `[.user, .project]` so installed skills are discovered.
public enum SkillsConfiguration: Sendable, Equatable {
    /// Enable every discovered skill.
    case all
    /// Enable only these skills (exact names, or `plugin:skill`). An empty
    /// list suppresses every skill.
    case list([String])
}

/// API-side task budget in tokens; the model is told its remaining budget.
public struct TaskBudget: Sendable, Equatable {
    public let total: Int

    public init(total: Int) {
        self.total = total
    }
}

public struct ToolsPreset: Sendable, Codable, Equatable {
    public let type: String
    public let preset: String

    public init() {
        self.type = "preset"
        self.preset = "claude_code"
    }
}

public enum ToolsConfiguration: Sendable, Equatable {
    case list([String])
    case preset(ToolsPreset)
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
        var result: [String: JSONValue] = ["type": .string(type.rawValue)]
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

/// What happens when a hook callback fails (throws or returns an invalid result).
public enum HookOnFailure: String, Sendable, Equatable {
    /// Carry on as if the hook had not run (the CLI default).
    case `continue`
    /// Block the action. Requires a CLI that supports it; `connect` throws otherwise.
    case block
}

public struct HookMatcher: Sendable {
    public let matcher: String?
    public let hooks: [HookCallback]
    public let timeout: Double?
    public let onFailure: HookOnFailure?

    public init(matcher: String? = nil, hooks: [HookCallback] = [], timeout: Double? = nil, onFailure: HookOnFailure? = nil) {
        self.matcher = matcher
        self.hooks = hooks
        self.timeout = timeout
        self.onFailure = onFailure
    }
}

public struct ToolPermissionContext: Sendable, Equatable {
    public let signal: JSONValue?
    public let suggestions: [PermissionUpdate]
    /// Identifies this tool call; parallel calls in one message differ.
    public let toolUseID: String?
    /// The subagent's ID when the request comes from a subagent.
    public let agentID: String?
    /// The file path that triggered the request, if any.
    public let blockedPath: String?
    /// Why the request was triggered (for example a PreToolUse hook's reason).
    public let decisionReason: String?
    /// Full prompt sentence, for example "Claude wants to read foo.txt".
    public let title: String?
    /// Short noun phrase for the action, for example "Read file".
    public let displayName: String?
    /// Human-readable subtitle for a permission UI.
    public let description: String?

    public init(
        signal: JSONValue? = nil,
        suggestions: [PermissionUpdate] = [],
        toolUseID: String? = nil,
        agentID: String? = nil,
        blockedPath: String? = nil,
        decisionReason: String? = nil,
        title: String? = nil,
        displayName: String? = nil,
        description: String? = nil
    ) {
        self.signal = signal
        self.suggestions = suggestions
        self.toolUseID = toolUseID
        self.agentID = agentID
        self.blockedPath = blockedPath
        self.decisionReason = decisionReason
        self.title = title
        self.displayName = displayName
        self.description = description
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
    public let annotations: SDKMCPToolAnnotations?

    public init(
        name: String,
        description: String,
        inputSchema: [String: JSONValue],
        annotations: SDKMCPToolAnnotations? = nil,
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

public struct SDKMCPToolAnnotations: Sendable, Codable, Equatable {
    public let title: String?
    public let readOnlyHint: Bool?
    public let destructiveHint: Bool?
    public let idempotentHint: Bool?
    public let openWorldHint: Bool?
    /// Size up to which Claude Code keeps a result inline instead of saving it
    /// and showing a preview. Sent in the tool's `_meta`, not as an MCP hint.
    public let maxResultSizeChars: Int?

    public init(
        title: String? = nil,
        readOnlyHint: Bool? = nil,
        destructiveHint: Bool? = nil,
        idempotentHint: Bool? = nil,
        openWorldHint: Bool? = nil,
        maxResultSizeChars: Int? = nil
    ) {
        self.title = title
        self.readOnlyHint = readOnlyHint
        self.destructiveHint = destructiveHint
        self.idempotentHint = idempotentHint
        self.openWorldHint = openWorldHint
        self.maxResultSizeChars = maxResultSizeChars
    }
}

public struct MCPToolAnnotations: Sendable, Codable, Equatable {
    public let readOnly: Bool?
    public let destructive: Bool?
    public let openWorld: Bool?

    public init(readOnly: Bool? = nil, destructive: Bool? = nil, openWorld: Bool? = nil) {
        self.readOnly = readOnly
        self.destructive = destructive
        self.openWorld = openWorld
    }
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
    public let config: MCPServerStatusConfiguration?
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

public enum SandboxNetworkConfig: Sendable, Codable, Equatable {
    /// - Parameters:
    ///   - allowedDomains: Domains sandboxed processes may reach.
    ///   - deniedDomains: Domains always blocked, even if allowed above.
    ///   - allowManagedDomainsOnly: In managed settings, honor only managed `allowedDomains`.
    ///   - allowMachLookup: macOS XPC/Mach service names to allow (trailing `*` allowed).
    case values(
        allowUnixSockets: [String]? = nil,
        allowAllUnixSockets: Bool? = nil,
        allowLocalBinding: Bool? = nil,
        httpProxyPort: Int? = nil,
        socksProxyPort: Int? = nil,
        allowedDomains: [String]? = nil,
        deniedDomains: [String]? = nil,
        allowManagedDomainsOnly: Bool? = nil,
        allowMachLookup: [String]? = nil
    )

    public var jsonObject: [String: Any] {
        switch self {
        case .values(
            let allowUnixSockets, let allowAllUnixSockets, let allowLocalBinding, let httpProxyPort, let socksProxyPort,
            let allowedDomains, let deniedDomains, let allowManagedDomainsOnly, let allowMachLookup
        ):
            var result: [String: Any] = [:]
            if let allowedDomains { result["allowedDomains"] = allowedDomains }
            if let deniedDomains { result["deniedDomains"] = deniedDomains }
            if let allowManagedDomainsOnly { result["allowManagedDomainsOnly"] = allowManagedDomainsOnly }
            if let allowUnixSockets { result["allowUnixSockets"] = allowUnixSockets }
            if let allowAllUnixSockets { result["allowAllUnixSockets"] = allowAllUnixSockets }
            if let allowLocalBinding { result["allowLocalBinding"] = allowLocalBinding }
            if let allowMachLookup { result["allowMachLookup"] = allowMachLookup }
            if let httpProxyPort { result["httpProxyPort"] = httpProxyPort }
            if let socksProxyPort { result["socksProxyPort"] = socksProxyPort }
            return result
        }
    }
}

/// Sandbox violations to leave unreported: a command pattern (`"*"` for every
/// command) mapped to substrings of the violation text.
public typealias SandboxIgnoreViolations = [String: [String]]

public struct SandboxSettings: Sendable, Codable, Equatable {
    public let enabled: Bool?
    public let autoAllowBashIfSandboxed: Bool?
    public let excludedCommands: [String]?
    public let allowUnsandboxedCommands: Bool?
    public let network: SandboxNetworkConfig?
    public let ignoreViolations: SandboxIgnoreViolations?
    public let enableWeakerNestedSandbox: Bool?

    public init(
        enabled: Bool? = nil,
        autoAllowBashIfSandboxed: Bool? = nil,
        excludedCommands: [String]? = nil,
        allowUnsandboxedCommands: Bool? = nil,
        network: SandboxNetworkConfig? = nil,
        ignoreViolations: SandboxIgnoreViolations? = nil,
        enableWeakerNestedSandbox: Bool? = nil
    ) {
        self.enabled = enabled
        self.autoAllowBashIfSandboxed = autoAllowBashIfSandboxed
        self.excludedCommands = excludedCommands
        self.allowUnsandboxedCommands = allowUnsandboxedCommands
        self.network = network
        self.ignoreViolations = ignoreViolations
        self.enableWeakerNestedSandbox = enableWeakerNestedSandbox
    }

    var jsonObject: [String: Any] {
        var result: [String: Any] = [:]
        if let enabled { result["enabled"] = enabled }
        if let autoAllowBashIfSandboxed { result["autoAllowBashIfSandboxed"] = autoAllowBashIfSandboxed }
        if let excludedCommands { result["excludedCommands"] = excludedCommands }
        if let allowUnsandboxedCommands { result["allowUnsandboxedCommands"] = allowUnsandboxedCommands }
        if let network { result["network"] = network.jsonObject }
        if let ignoreViolations { result["ignoreViolations"] = ignoreViolations }
        if let enableWeakerNestedSandbox { result["enableWeakerNestedSandbox"] = enableWeakerNestedSandbox }
        return result
    }
}

public struct SdkPluginConfig: Sendable, Codable, Equatable {
    public let type: String
    public let path: String

    public init(path: String) {
        self.type = "local"
        self.path = path
    }
}

/// How thinking blocks are shown (`--thinking-display`).
public enum ThinkingDisplay: String, Sendable, Equatable {
    case summarized
    case omitted
}

/// Extended thinking configuration. Use `.adaptive`, `.adaptive(display:)`,
/// `.enabled(budgetTokens:display:)` or `.disabled`.
public struct ThinkingConfig: Sendable, Equatable {
    public enum Mode: Sendable, Equatable {
        case adaptive
        case enabled(budgetTokens: Int)
        case disabled
    }

    public let mode: Mode
    /// Ignored for `.disabled`.
    public let display: ThinkingDisplay?

    public init(mode: Mode, display: ThinkingDisplay? = nil) {
        self.mode = mode
        self.display = display
    }

    public static let adaptive = ThinkingConfig(mode: .adaptive)
    public static let disabled = ThinkingConfig(mode: .disabled)

    public static func adaptive(display: ThinkingDisplay?) -> ThinkingConfig {
        ThinkingConfig(mode: .adaptive, display: display)
    }

    public static func enabled(budgetTokens: Int, display: ThinkingDisplay? = nil) -> ThinkingConfig {
        ThinkingConfig(mode: .enabled(budgetTokens: budgetTokens), display: display)
    }

    /// CLI arguments for this configuration, matching the upstream mapping.
    var cliArguments: [String] {
        var arguments: [String]
        switch mode {
        case .adaptive:
            arguments = ["--thinking", "adaptive"]
        case .enabled(let budgetTokens):
            arguments = ["--max-thinking-tokens", String(budgetTokens)]
        case .disabled:
            return ["--thinking", "disabled"]
        }
        if let display {
            arguments.append(contentsOf: ["--thinking-display", display.rawValue])
        }
        return arguments
    }
}

public enum EffortLevel: String, Sendable, Codable, Equatable {
    case low
    case medium
    case high
    case xhigh
    case max
}

public enum OutputFormat: Sendable, Equatable {
    case jsonSchema([String: JSONValue])
}

public enum MCPServerStatusConfiguration: Sendable, Equatable, Codable {
    case stdio(command: String, args: [String], env: [String: String])
    case sse(url: String, headers: [String: String])
    case http(url: String, headers: [String: String])
    case sdk(name: String)
    case claudeAIProxy(url: String, id: String)

    private enum CodingKeys: String, CodingKey {
        case type
        case command
        case args
        case env
        case url
        case headers
        case name
        case id
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "stdio":
            self = .stdio(
                command: try container.decode(String.self, forKey: .command),
                args: try container.decodeIfPresent([String].self, forKey: .args) ?? [],
                env: try container.decodeIfPresent([String: String].self, forKey: .env) ?? [:]
            )
        case "sse":
            self = .sse(
                url: try container.decode(String.self, forKey: .url),
                headers: try container.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
            )
        case "http":
            self = .http(
                url: try container.decode(String.self, forKey: .url),
                headers: try container.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
            )
        case "sdk":
            self = .sdk(name: try container.decode(String.self, forKey: .name))
        case "claudeai-proxy":
            self = .claudeAIProxy(
                url: try container.decode(String.self, forKey: .url),
                id: try container.decode(String.self, forKey: .id)
            )
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unsupported MCP server status config type: \(type)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .stdio(let command, let args, let env):
            try container.encode("stdio", forKey: .type)
            try container.encode(command, forKey: .command)
            if !args.isEmpty {
                try container.encode(args, forKey: .args)
            }
            if !env.isEmpty {
                try container.encode(env, forKey: .env)
            }
        case .sse(let url, let headers):
            try container.encode("sse", forKey: .type)
            try container.encode(url, forKey: .url)
            if !headers.isEmpty {
                try container.encode(headers, forKey: .headers)
            }
        case .http(let url, let headers):
            try container.encode("http", forKey: .type)
            try container.encode(url, forKey: .url)
            if !headers.isEmpty {
                try container.encode(headers, forKey: .headers)
            }
        case .sdk(let name):
            try container.encode("sdk", forKey: .type)
            try container.encode(name, forKey: .name)
        case .claudeAIProxy(let url, let id):
            try container.encode("claudeai-proxy", forKey: .type)
            try container.encode(url, forKey: .url)
            try container.encode(id, forKey: .id)
        }
    }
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
            if !args.isEmpty { result["args"] = args }
            if !env.isEmpty { result["env"] = env }
            return result
        case .sse(let url, let headers):
            var result: [String: Any] = ["type": "sse", "url": url]
            if !headers.isEmpty { result["headers"] = headers }
            return result
        case .http(let url, let headers):
            var result: [String: Any] = ["type": "http", "url": url]
            if !headers.isEmpty { result["headers"] = headers }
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
    public var tools: ToolsConfiguration?
    public var cliPath: String?
    public var cwd: String?
    public var systemPrompt: SystemPromptConfiguration?
    public var allowedTools: [String]
    public var disallowedTools: [String]
    public var maxTurns: Int?
    public var maxBudgetUSD: Double?
    public var model: String?
    public var fallbackModel: String?
    public var betas: [SdkBeta]
    public var permissionPromptToolName: String?
    public var permissionMode: PermissionMode?
    public var continueConversation: Bool
    public var resume: String?
    public var settings: String?
    public var addDirectories: [String]
    public var env: [String: String]
    public var extraArguments: [String: ExtraArgumentValue]
    public var maxBufferSize: Int?
    public var stderrHandler: (@Sendable (String) -> Void)?
    public var stderr: (@Sendable (String) -> Void)?
    public var canUseTool: CanUseToolHandler?
    public var hooks: [HookEvent: [HookMatcher]]
    public var includePartialMessages: Bool
    public var forkSession: Bool
    public var agents: [String: AgentDefinition]
    public var settingSources: [SettingSource]?
    public var sandbox: SandboxSettings?
    public var plugins: [SdkPluginConfig]
    public var thinking: ThinkingConfig?
    public var maxThinkingTokens: Int?
    public var effort: EffortLevel?
    public var outputFormat: OutputFormat?
    public var mcpServers: [String: MCPServerConfiguration]
    public var user: String?
    public var enableFileCheckpointing: Bool
    public var skipVersionCheck: Bool
    /// Use only ``mcpServers``, ignoring every other MCP configuration (`--strict-mcp-config`).
    public var strictMCPConfig: Bool
    /// Use this session ID (a UUID) instead of a generated one. Not combinable
    /// with `continueConversation` or `resume` unless `forkSession` is set.
    public var sessionID: String?
    /// Emit hook lifecycle events as ``Message/hookEvent(_:)``.
    public var includeHookEvents: Bool
    /// Forward subagent text and thinking blocks, not only tool blocks.
    public var forwardSubagentText: Bool
    /// Mark every outgoing user message `client_composed` so the CLI delivers
    /// it as written (no `@path` expansion, no slash commands). Requires
    /// Claude Code 2.1.248+.
    public var verbatimPrompts: Bool
    /// When resuming, load the conversation only up to this message UUID.
    public var resumeSessionAt: String?
    /// With `resumeSessionAt`: the user prompt UUID whose turn the truncation
    /// discards; the CLI refuses the resume if anything else would be lost.
    public var resumeDropsTurn: String?
    public var skills: SkillsConfiguration?
    public var taskBudget: TaskBudget?
    /// App identifier sent on API requests (`CLAUDE_AGENT_SDK_CLIENT_APP`).
    /// An empty string sends none.
    public var clientApp: String?
    /// Mirror transcripts to this store (`--session-mirror`), and load
    /// `resume` / `continueConversation` sessions from it.
    public var sessionStore: (any SessionStore)?
    public var sessionStoreFlush: SessionStoreFlushMode
    /// Timeout for each store call while preparing a store-backed resume, in
    /// milliseconds; `0` disables it.
    public var loadTimeoutMS: Int

    public init(
        tools: ToolsConfiguration? = nil,
        cliPath: String? = nil,
        cwd: String? = nil,
        systemPrompt: SystemPromptConfiguration? = nil,
        allowedTools: [String] = [],
        disallowedTools: [String] = [],
        maxTurns: Int? = nil,
        maxBudgetUSD: Double? = nil,
        model: String? = nil,
        fallbackModel: String? = nil,
        betas: [SdkBeta] = [],
        permissionPromptToolName: String? = nil,
        permissionMode: PermissionMode? = nil,
        continueConversation: Bool = false,
        resume: String? = nil,
        settings: String? = nil,
        addDirectories: [String] = [],
        env: [String: String] = [:],
        extraArguments: [String: ExtraArgumentValue] = [:],
        maxBufferSize: Int? = nil,
        stderrHandler: (@Sendable (String) -> Void)? = nil,
        stderr: (@Sendable (String) -> Void)? = nil,
        canUseTool: CanUseToolHandler? = nil,
        hooks: [HookEvent: [HookMatcher]] = [:],
        includePartialMessages: Bool = false,
        forkSession: Bool = false,
        agents: [String: AgentDefinition] = [:],
        settingSources: [SettingSource]? = nil,
        sandbox: SandboxSettings? = nil,
        plugins: [SdkPluginConfig] = [],
        thinking: ThinkingConfig? = nil,
        maxThinkingTokens: Int? = nil,
        effort: EffortLevel? = nil,
        outputFormat: OutputFormat? = nil,
        mcpServers: [String: MCPServerConfiguration] = [:],
        user: String? = nil,
        enableFileCheckpointing: Bool = false,
        skipVersionCheck: Bool = false,
        strictMCPConfig: Bool = false,
        sessionID: String? = nil,
        includeHookEvents: Bool = false,
        forwardSubagentText: Bool = false,
        verbatimPrompts: Bool = false,
        resumeSessionAt: String? = nil,
        resumeDropsTurn: String? = nil,
        skills: SkillsConfiguration? = nil,
        taskBudget: TaskBudget? = nil,
        clientApp: String? = nil,
        sessionStore: (any SessionStore)? = nil,
        sessionStoreFlush: SessionStoreFlushMode = .batched,
        loadTimeoutMS: Int = 60_000
    ) {
        self.sessionStore = sessionStore
        self.sessionStoreFlush = sessionStoreFlush
        self.loadTimeoutMS = loadTimeoutMS
        self.strictMCPConfig = strictMCPConfig
        self.sessionID = sessionID
        self.includeHookEvents = includeHookEvents
        self.forwardSubagentText = forwardSubagentText
        self.verbatimPrompts = verbatimPrompts
        self.resumeSessionAt = resumeSessionAt
        self.resumeDropsTurn = resumeDropsTurn
        self.skills = skills
        self.taskBudget = taskBudget
        self.clientApp = clientApp
        self.tools = tools
        self.cliPath = cliPath
        self.cwd = cwd
        self.systemPrompt = systemPrompt
        self.allowedTools = allowedTools
        self.disallowedTools = disallowedTools
        self.maxTurns = maxTurns
        self.maxBudgetUSD = maxBudgetUSD
        self.model = model
        self.fallbackModel = fallbackModel
        self.betas = betas
        self.permissionPromptToolName = permissionPromptToolName
        self.permissionMode = permissionMode
        self.continueConversation = continueConversation
        self.resume = resume
        self.settings = settings
        self.addDirectories = addDirectories
        self.env = env
        self.extraArguments = extraArguments
        self.maxBufferSize = maxBufferSize
        self.stderrHandler = stderrHandler
        self.stderr = stderr
        self.canUseTool = canUseTool
        self.hooks = hooks
        self.includePartialMessages = includePartialMessages
        self.forkSession = forkSession
        self.agents = agents
        self.settingSources = settingSources
        self.sandbox = sandbox
        self.plugins = plugins
        self.thinking = thinking
        self.maxThinkingTokens = maxThinkingTokens
        self.effort = effort
        self.outputFormat = outputFormat
        self.mcpServers = mcpServers
        self.user = user
        self.enableFileCheckpointing = enableFileCheckpointing
        self.skipVersionCheck = skipVersionCheck
    }

    public static func == (lhs: ClaudeAgentOptions, rhs: ClaudeAgentOptions) -> Bool {
        lhs.tools == rhs.tools &&
            lhs.cliPath == rhs.cliPath &&
            lhs.cwd == rhs.cwd &&
            lhs.systemPrompt == rhs.systemPrompt &&
            lhs.allowedTools == rhs.allowedTools &&
            lhs.disallowedTools == rhs.disallowedTools &&
            lhs.maxTurns == rhs.maxTurns &&
            lhs.maxBudgetUSD == rhs.maxBudgetUSD &&
            lhs.model == rhs.model &&
            lhs.fallbackModel == rhs.fallbackModel &&
            lhs.betas == rhs.betas &&
            lhs.permissionPromptToolName == rhs.permissionPromptToolName &&
            lhs.permissionMode == rhs.permissionMode &&
            lhs.continueConversation == rhs.continueConversation &&
            lhs.resume == rhs.resume &&
            lhs.settings == rhs.settings &&
            lhs.addDirectories == rhs.addDirectories &&
            lhs.env == rhs.env &&
            lhs.extraArguments == rhs.extraArguments &&
            lhs.maxBufferSize == rhs.maxBufferSize &&
            lhs.includePartialMessages == rhs.includePartialMessages &&
            lhs.forkSession == rhs.forkSession &&
            lhs.agents == rhs.agents &&
            lhs.settingSources == rhs.settingSources &&
            lhs.sandbox == rhs.sandbox &&
            lhs.plugins == rhs.plugins &&
            lhs.thinking == rhs.thinking &&
            lhs.maxThinkingTokens == rhs.maxThinkingTokens &&
            lhs.effort == rhs.effort &&
            lhs.outputFormat == rhs.outputFormat &&
            lhs.mcpServers == rhs.mcpServers &&
            lhs.user == rhs.user &&
            lhs.enableFileCheckpointing == rhs.enableFileCheckpointing &&
            lhs.skipVersionCheck == rhs.skipVersionCheck &&
            lhs.strictMCPConfig == rhs.strictMCPConfig &&
            lhs.sessionID == rhs.sessionID &&
            lhs.includeHookEvents == rhs.includeHookEvents &&
            lhs.forwardSubagentText == rhs.forwardSubagentText &&
            lhs.verbatimPrompts == rhs.verbatimPrompts &&
            lhs.resumeSessionAt == rhs.resumeSessionAt &&
            lhs.resumeDropsTurn == rhs.resumeDropsTurn &&
            lhs.skills == rhs.skills &&
            lhs.taskBudget == rhs.taskBudget &&
            lhs.clientApp == rhs.clientApp &&
            // Stores are compared by presence only, like handler closures.
            (lhs.sessionStore == nil) == (rhs.sessionStore == nil) &&
            lhs.sessionStoreFlush == rhs.sessionStoreFlush &&
            lhs.loadTimeoutMS == rhs.loadTimeoutMS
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
            if Self.isBoolean(value) {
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

    /// JSONSerialization hands back booleans as NSNumber. Darwin tags them
    /// as CFBoolean; swift-corelibs-foundation (Linux) has no CF type IDs, so
    /// fall back to the `c` (char) encoding it uses for Bool-backed numbers.
    private static func isBoolean(_ number: NSNumber) -> Bool {
        #if canImport(Darwin)
        return CFGetTypeID(number) == CFBooleanGetTypeID()
        #else
        return String(cString: number.objCType) == "c"
        #endif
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

    /// The number as an `Int` when it is integral; `nil` otherwise.
    public var intValue: Int? {
        guard case .number(let value) = self, value.rounded() == value, abs(value) < 9.0e15 else { return nil }
        return Int(value)
    }

    /// The array's elements when every element is a string.
    public var stringArrayValue: [String]? {
        guard case .array(let values) = self else { return nil }
        let strings = values.compactMap(\.stringValue)
        return strings.count == values.count ? strings : nil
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
