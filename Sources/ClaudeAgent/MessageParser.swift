import Foundation

enum MessageParser {
    static func parse(line: String) throws -> Message? {
        let data = Data(line.utf8)
        let object = try JSONSerialization.jsonObject(with: data)

        guard let dictionary = object as? [String: Any] else {
            throw ClaudeAgentError.invalidJSONLine(line)
        }

        let json = try dictionary.mapValues(JSONValue.init(any:))
        return try parse(json: json)
    }

    static func parse(json: [String: JSONValue]) throws -> Message? {
        guard let type = json["type"]?.stringValue else {
            throw ClaudeAgentError.invalidMessage("missing type field")
        }

        switch type {
        case "user":
            return .user(try parseUserMessage(json))
        case "assistant":
            return .assistant(try parseAssistantMessage(json))
        case "system":
            return try parseSystemMessage(json)
        case "result":
            return .result(try parseResultMessage(json))
        case "stream_event":
            return .streamEvent(try parseStreamEvent(json))
        case "rate_limit_event":
            return .rateLimit(try parseRateLimitEvent(json))
        case "conversation_reset":
            guard
                let newConversationID = json["new_conversation_id"]?.stringValue,
                let uuid = json["uuid"]?.stringValue,
                let sessionID = json["session_id"]?.stringValue
            else {
                throw ClaudeAgentError.invalidMessage("conversation_reset missing required fields")
            }
            return .conversationReset(
                ConversationResetMessage(newConversationID: newConversationID, uuid: uuid, sessionID: sessionID)
            )
        default:
            // Forward-compatible: newer CLIs may emit message types this SDK does not know.
            return nil
        }
    }

    private static func parseUserMessage(_ json: [String: JSONValue]) throws -> UserMessage {
        guard
            let message = json["message"]?.objectValue,
            let contentValue = message["content"]
        else {
            throw ClaudeAgentError.invalidMessage("user message missing content")
        }

        let content: UserContent
        if let text = contentValue.stringValue {
            content = .text(text)
        } else if let blocks = contentValue.arrayValue {
            content = .blocks(try parseContentBlocks(blocks, allowedTypes: userContentBlockTypes))
        } else {
            throw ClaudeAgentError.invalidMessage("unsupported user content")
        }

        return UserMessage(
            content: content,
            uuid: json["uuid"]?.stringValue,
            parentToolUseID: json["parent_tool_use_id"]?.stringValue,
            toolUseResult: json["tool_use_result"],
            origin: MessageOrigin(json: json["origin"])
        )
    }

    private static func parseAssistantMessage(_ json: [String: JSONValue]) throws -> AssistantMessage {
        guard
            let message = json["message"]?.objectValue,
            let model = message["model"]?.stringValue,
            let blocks = message["content"]?.arrayValue
        else {
            throw ClaudeAgentError.invalidMessage("assistant message missing content")
        }

        return AssistantMessage(
            content: try parseContentBlocks(blocks),
            model: model,
            parentToolUseID: json["parent_tool_use_id"]?.stringValue,
            error: json["error"]?.stringValue.flatMap(AssistantMessageError.init(rawValue:)),
            usage: message["usage"]?.objectValue,
            messageID: message["id"]?.stringValue,
            stopReason: message["stop_reason"]?.stringValue,
            sessionID: json["session_id"]?.stringValue,
            uuid: json["uuid"]?.stringValue,
            userMessageUUID: json["user_message_uuid"]?.stringValue,
            userMessageUUIDs: json["user_message_uuids"]?.stringArrayValue
        )
    }

    private static func parseSystemMessage(_ json: [String: JSONValue]) throws -> Message {
        let system = SystemMessage(
            subtype: json["subtype"]?.stringValue ?? "unknown",
            data: json
        )

        switch system.subtype {
        case "hook_started", "hook_response":
            // Like upstream's `or` chain, empty strings fall through.
            let hookEventName = ["hook_event", "hook_name", "hook_event_name"]
                .lazy
                .compactMap { json[$0]?.stringValue }
                .first { !$0.isEmpty } ?? ""
            return .hookEvent(
                HookEventMessage(
                    subtype: system.subtype,
                    hookEventName: hookEventName,
                    sessionID: json["session_id"]?.stringValue,
                    uuid: json["uuid"]?.stringValue,
                    raw: system
                )
            )
        case "task_updated":
            // Parsed defensively like upstream: a lifecycle patch must never fail to decode.
            let patch = json["patch"]?.objectValue ?? [:]
            return .taskUpdated(
                TaskUpdatedMessage(
                    taskID: json["task_id"]?.stringValue ?? "",
                    patch: patch,
                    status: patch["status"]?.stringValue.map(TaskUpdatedStatus.init(rawValue:)),
                    sessionID: json["session_id"]?.stringValue,
                    uuid: json["uuid"]?.stringValue,
                    raw: system
                )
            )
        case "task_started":
            guard
                let taskID = json["task_id"]?.stringValue,
                let description = json["description"]?.stringValue,
                let uuid = json["uuid"]?.stringValue,
                let sessionID = json["session_id"]?.stringValue
            else {
                throw ClaudeAgentError.invalidMessage("task_started missing required fields")
            }
            return .taskStarted(
                TaskStartedMessage(
                    taskID: taskID,
                    description: description,
                    uuid: uuid,
                    sessionID: sessionID,
                    toolUseID: json["tool_use_id"]?.stringValue,
                    taskType: json["task_type"]?.stringValue,
                    raw: system
                )
            )
        case "task_progress":
            guard
                let taskID = json["task_id"]?.stringValue,
                let description = json["description"]?.stringValue,
                let usage = try parseTaskUsage(json["usage"]),
                let uuid = json["uuid"]?.stringValue,
                let sessionID = json["session_id"]?.stringValue
            else {
                throw ClaudeAgentError.invalidMessage("task_progress missing required fields")
            }
            return .taskProgress(
                TaskProgressMessage(
                    taskID: taskID,
                    description: description,
                    usage: usage,
                    uuid: uuid,
                    sessionID: sessionID,
                    toolUseID: json["tool_use_id"]?.stringValue,
                    lastToolName: json["last_tool_name"]?.stringValue,
                    raw: system
                )
            )
        case "task_notification":
            guard
                let taskID = json["task_id"]?.stringValue,
                let statusString = json["status"]?.stringValue,
                let status = TaskNotificationStatus(rawValue: statusString),
                let outputFile = json["output_file"]?.stringValue,
                let summary = json["summary"]?.stringValue,
                let uuid = json["uuid"]?.stringValue,
                let sessionID = json["session_id"]?.stringValue
            else {
                throw ClaudeAgentError.invalidMessage("task_notification missing required fields")
            }
            return .taskNotification(
                TaskNotificationMessage(
                    taskID: taskID,
                    status: status,
                    outputFile: outputFile,
                    summary: summary,
                    uuid: uuid,
                    sessionID: sessionID,
                    toolUseID: json["tool_use_id"]?.stringValue,
                    usage: try parseTaskUsage(json["usage"]),
                    raw: system
                )
            )
        default:
            return .system(system)
        }
    }

    private static func parseTaskUsage(_ value: JSONValue?) throws -> TaskUsage? {
        guard let object = value?.objectValue else { return nil }
        guard
            let totalTokens = object["total_tokens"]?.numberValue,
            let toolUses = object["tool_uses"]?.numberValue,
            let durationMS = object["duration_ms"]?.numberValue
        else {
            throw ClaudeAgentError.invalidMessage("task usage missing required fields")
        }
        return TaskUsage(
            totalTokens: Int(totalTokens),
            toolUses: Int(toolUses),
            durationMS: Int(durationMS)
        )
    }

    private static func parseResultMessage(_ json: [String: JSONValue]) throws -> ResultMessage {
        guard
            let subtype = json["subtype"]?.stringValue,
            let durationMS = json["duration_ms"]?.numberValue,
            let durationAPIMS = json["duration_api_ms"]?.numberValue,
            let isError = json["is_error"]?.boolValue,
            let turns = json["num_turns"]?.numberValue,
            let sessionID = json["session_id"]?.stringValue
        else {
            throw ClaudeAgentError.invalidMessage("result message missing required fields")
        }

        return ResultMessage(
            subtype: subtype,
            durationMS: Int(durationMS),
            durationAPIMS: Int(durationAPIMS),
            isError: isError,
            numberOfTurns: Int(turns),
            sessionID: sessionID,
            stopReason: json["stop_reason"]?.stringValue,
            totalCostUSD: json["total_cost_usd"]?.numberValue,
            usage: json["usage"]?.objectValue,
            result: json["result"]?.stringValue,
            structuredOutput: json["structured_output"],
            modelUsage: json["modelUsage"]?.objectValue?.compactMapValues { $0.objectValue.map(ModelUsage.init) },
            permissionDenials: json["permission_denials"]?.arrayValue,
            deferredToolUse: try parseDeferredToolUse(json["deferred_tool_use"]),
            errors: normalizedResultErrors(json["errors"]),
            apiErrorStatus: json["api_error_status"]?.intValue,
            uuid: json["uuid"]?.stringValue,
            terminalReason: json["terminal_reason"]?.stringValue,
            origin: MessageOrigin(json: json["origin"]),
            userMessageUUID: json["user_message_uuid"]?.stringValue,
            userMessageUUIDs: json["user_message_uuids"]?.stringArrayValue
        )
    }

    /// Accepts a list of strings or a bare string; drops non-string and blank entries.
    private static func normalizedResultErrors(_ value: JSONValue?) -> [String]? {
        let values: [JSONValue]
        switch value {
        case .string(let text)?:
            values = [.string(text)]
        case .array(let array)?:
            values = array
        default:
            return nil
        }
        return values.compactMap { $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func parseDeferredToolUse(_ value: JSONValue?) throws -> DeferredToolUse? {
        // An absent, null or empty object means no deferred tool use (upstream checks truthiness).
        guard let value, value != .null, value != .object([:]) else { return nil }
        guard
            let object = value.objectValue,
            let id = object["id"]?.stringValue,
            let name = object["name"]?.stringValue,
            let input = object["input"]?.objectValue
        else {
            throw ClaudeAgentError.invalidMessage("deferred_tool_use missing required fields")
        }
        return DeferredToolUse(id: id, name: name, input: input)
    }

    private static func parseRateLimitEvent(_ json: [String: JSONValue]) throws -> RateLimitEvent {
        guard
            let info = json["rate_limit_info"]?.objectValue,
            let status = info["status"]?.stringValue,
            let uuid = json["uuid"]?.stringValue,
            let sessionID = json["session_id"]?.stringValue
        else {
            throw ClaudeAgentError.invalidMessage("rate_limit_event missing required fields")
        }
        return RateLimitEvent(
            rateLimitInfo: RateLimitInfo(
                status: RateLimitStatus(rawValue: status),
                resetsAt: info["resetsAt"]?.intValue,
                rateLimitType: info["rateLimitType"]?.stringValue.map(RateLimitType.init(rawValue:)),
                utilization: info["utilization"]?.numberValue,
                overageStatus: info["overageStatus"]?.stringValue.map(RateLimitStatus.init(rawValue:)),
                overageResetsAt: info["overageResetsAt"]?.intValue,
                overageDisabledReason: info["overageDisabledReason"]?.stringValue,
                raw: info
            ),
            uuid: uuid,
            sessionID: sessionID
        )
    }

    private static func parseStreamEvent(_ json: [String: JSONValue]) throws -> StreamEventMessage {
        guard
            let uuid = json["uuid"]?.stringValue,
            let sessionID = json["session_id"]?.stringValue,
            let event = json["event"]
        else {
            throw ClaudeAgentError.invalidMessage("stream event missing required fields")
        }

        return StreamEventMessage(
            uuid: uuid,
            sessionID: sessionID,
            event: event,
            parentToolUseID: json["parent_tool_use_id"]?.stringValue,
            userMessageUUID: json["user_message_uuid"]?.stringValue,
            userMessageUUIDs: json["user_message_uuids"]?.stringArrayValue
        )
    }

    /// Parses content blocks. Block types this SDK does not model are skipped,
    /// matching the upstream Python parser, so new CLI block types never make
    /// the whole message fail to decode.
    /// Block types the upstream parser reads from user messages; others are skipped.
    private static let userContentBlockTypes: Set<String> = ["text", "tool_use", "tool_result"]

    private static func parseContentBlocks(
        _ blocks: [JSONValue],
        allowedTypes: Set<String>? = nil
    ) throws -> [ContentBlock] {
        try blocks.compactMap { block -> ContentBlock? in
            guard
                let object = block.objectValue,
                let type = object["type"]?.stringValue
            else {
                throw ClaudeAgentError.invalidMessage("content block missing type")
            }
            if let allowedTypes, !allowedTypes.contains(type) {
                return nil
            }

            switch type {
            case "text":
                guard let text = object["text"]?.stringValue else {
                    throw ClaudeAgentError.invalidMessage("text block missing text")
                }
                return .text(TextBlock(text: text))
            case "thinking":
                guard
                    let thinking = object["thinking"]?.stringValue,
                    let signature = object["signature"]?.stringValue
                else {
                    throw ClaudeAgentError.invalidMessage("thinking block missing fields")
                }
                return .thinking(ThinkingBlock(thinking: thinking, signature: signature))
            case "tool_use":
                guard
                    let id = object["id"]?.stringValue,
                    let name = object["name"]?.stringValue,
                    let input = object["input"]?.objectValue
                else {
                    throw ClaudeAgentError.invalidMessage("tool_use block missing fields")
                }
                return .toolUse(ToolUseBlock(id: id, name: name, input: input))
            case "tool_result":
                guard let toolUseID = object["tool_use_id"]?.stringValue else {
                    throw ClaudeAgentError.invalidMessage("tool_result block missing tool_use_id")
                }
                return .toolResult(
                    ToolResultBlock(
                        toolUseID: toolUseID,
                        content: object["content"],
                        isError: object["is_error"]?.boolValue
                    )
                )
            case "server_tool_use":
                guard
                    let id = object["id"]?.stringValue,
                    let name = object["name"]?.stringValue,
                    let input = object["input"]?.objectValue
                else {
                    throw ClaudeAgentError.invalidMessage("server_tool_use block missing fields")
                }
                return .serverToolUse(
                    ServerToolUseBlock(id: id, name: ServerToolName(rawValue: name), input: input)
                )
            case "advisor_tool_result":
                guard
                    let toolUseID = object["tool_use_id"]?.stringValue,
                    let content = object["content"]?.objectValue
                else {
                    throw ClaudeAgentError.invalidMessage("advisor_tool_result block missing fields")
                }
                return .serverToolResult(ServerToolResultBlock(toolUseID: toolUseID, content: content))
            default:
                return nil
            }
        }
    }
}
