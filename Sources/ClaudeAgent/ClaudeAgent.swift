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

    public static func listSessions(
        directory: String? = nil,
        limit: Int? = nil,
        includeWorktrees: Bool = true
    ) async -> [SDKSessionInfo] {
        await listSessionsImpl(directory: directory, limit: limit, includeWorktrees: includeWorktrees)
    }

    public static func getSessionMessages(
        sessionID: String,
        directory: String? = nil,
        limit: Int? = nil,
        offset: Int = 0
    ) async -> [SessionTranscriptMessage] {
        await getSessionMessagesImpl(sessionID: sessionID, directory: directory, limit: limit, offset: offset)
    }
}
