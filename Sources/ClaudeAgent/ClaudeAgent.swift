import Foundation

public enum ClaudeAgent {
    public static func query(
        prompt: String,
        options: ClaudeAgentOptions = ClaudeAgentOptions()
    ) -> AsyncThrowingStream<Message, Error> {
        AsyncThrowingStream { continuation in
            let relay = MessageRelay(continuation: continuation)
            let process = ClaudeAgentProcess(options: options, relay: relay)

            Task {
                do {
                    try await process.start()
                    try await process.send(prompt: prompt)
                    try await process.finishInput(waitForFirstResultIfNeeded: true)
                    try await process.waitForExit()
                } catch {
                    await relay.finish(throwing: error)
                }
            }
        }
    }
}

@available(*, deprecated, message: "Use ClaudeAgent.query(prompt:options:) instead.")
public func query(
    prompt: String,
    options: ClaudeAgentOptions = ClaudeAgentOptions()
) -> AsyncThrowingStream<Message, Error> {
    ClaudeAgent.query(prompt: prompt, options: options)
}
