import Foundation
import Subprocess

public enum ClaudeAgentError: Error, LocalizedError, Sendable {
    case cliNotFound(String)
    case invalidJSONLine(String)
    case invalidMessage(String)
    case unsupportedSystemPromptPreset
    case processExited(TerminationStatus, String?)
    case processNotRunning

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
        case .processNotRunning:
            return "Claude CLI process is not running"
        }
    }
}
