import ClaudeAgent
import Foundation

@main
struct ClaudeAgentDemo {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard !arguments.isEmpty else {
            FileHandle.standardError.write(Data("Usage: swift run --package-path Demo ClaudeAgentDemo <prompt>\n".utf8))
            Foundation.exit(1)
        }

        let prompt = arguments.joined(separator: " ")
        let options = ClaudeAgentOptions()

        do {
            for try await message in ClaudeAgent.query(prompt: prompt, options: options) {
                switch message {
                case .assistant(let assistant):
                    for block in assistant.content {
                        if case .text(let text) = block {
                            print(text.text)
                        }
                    }
                case .result(let result):
                    if result.isError {
                        FileHandle.standardError.write(Data("Task failed for session \(result.sessionID)\n".utf8))
                        Foundation.exit(1)
                    }
                default:
                    continue
                }
            }
        } catch {
            FileHandle.standardError.write(Data("Demo failed: \(error)\n".utf8))
            Foundation.exit(1)
        }
    }
}
