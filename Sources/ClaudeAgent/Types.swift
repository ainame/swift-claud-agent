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
        stderrHandler: (@Sendable (String) -> Void)? = nil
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
            lhs.skipVersionCheck == rhs.skipVersionCheck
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

    var stringValue: String? {
        guard case .string(let value) = self else { return nil }
        return value
    }

    var boolValue: Bool? {
        guard case .bool(let value) = self else { return nil }
        return value
    }

    var numberValue: Double? {
        guard case .number(let value) = self else { return nil }
        return value
    }

    var objectValue: [String: JSONValue]? {
        guard case .object(let value) = self else { return nil }
        return value
    }

    var arrayValue: [JSONValue]? {
        guard case .array(let value) = self else { return nil }
        return value
    }
}
