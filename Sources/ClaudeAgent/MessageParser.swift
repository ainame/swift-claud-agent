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
        default:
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
            toolUseResult: json["tool_use_result"]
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
            error: json["error"]?.stringValue.flatMap(AssistantMessageError.init(rawValue:))
        )
    }

    private static func parseSystemMessage(_ json: [String: JSONValue]) throws -> Message {
        let system = SystemMessage(
            subtype: json["subtype"]?.stringValue ?? "unknown",
            data: json
        )

        switch system.subtype {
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
            structuredOutput: json["structured_output"]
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
            parentToolUseID: json["parent_tool_use_id"]?.stringValue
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
