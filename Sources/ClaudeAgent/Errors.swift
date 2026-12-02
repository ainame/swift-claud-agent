import Foundation
import Subprocess

public enum ClaudeAgentError: Error, LocalizedError, Sendable {
    case cliNotFound(String)
    case invalidJSONLine(String)
    case invalidMessage(String)
    case unsupportedSystemPromptPreset
    case processExited(TerminationStatus, String?)
    /// The CLI reported an error result (`is_error: true`) and then exited
    /// non-zero. Inspect the result's `subtype`, `errors`, `terminalReason`
    /// and `apiErrorStatus` to decide how to react.
    case resultError(ResultMessage, TerminationStatus)
    case processNotRunning
    /// The CLI connection cannot provide what the options require (for example
    /// a hook set to block on failure that the CLI would not honor).
    case connectionFailed(String)
    /// A session or transcript to change was not found.
    case sessionNotFound(String)
    /// An argument was rejected before anything was changed.
    case invalidArgument(String)

    public var errorDescription: String? {
        switch self {
        case .cliNotFound(let path):
            return "Claude CLI not found at \(path)"
        case .invalidJSONLine(let line):
            return "Failed to decode JSON line: \(line)"
        case .invalidMessage(let reason):
            return "Invalid Claude Agent message: \(reason)"
        case .unsupportedSystemPromptPreset:
            return "Only string-based system prompts are supported in this Swift port"
        case .processExited(let status, let stderr):
            if let stderr, !stderr.isEmpty {
                return "Claude CLI exited with \(status): \(stderr)"
            }
            return "Claude CLI exited with \(status)"
        case .resultError(let result, _):
            return "Claude Code returned an error result: \(Self.errorResultText(result))"
        case .processNotRunning:
            return "Claude CLI process is not running"
        case .connectionFailed(let reason):
            return reason
        case .sessionNotFound(let reason), .invalidArgument(let reason):
            return reason
        }
    }

    /// Picks the most informative text from an error result: `errors`, then
    /// `result`, then a non-success `subtype`, then the HTTP status.
    static func errorResultText(_ result: ResultMessage) -> String {
        if let errors = result.errors?.filter({ !$0.isEmpty }), !errors.isEmpty {
            return errors.joined(separator: "; ")
        }
        if let text = result.result?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return text
        }
        if !result.subtype.isEmpty, result.subtype != "success" {
            return result.subtype
        }
        if let status = result.apiErrorStatus {
            return "API error (HTTP \(status))"
        }
        return "unknown error"
    }
}
