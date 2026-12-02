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

    /// Lists sessions sorted by last modification, newest first. Use `limit`
    /// and `offset` to paginate.
    public static func listSessions(
        directory: String? = nil,
        limit: Int? = nil,
        offset: Int = 0,
        includeWorktrees: Bool = true
    ) async -> [SDKSessionInfo] {
        await listSessionsImpl(directory: directory, limit: limit, offset: offset, includeWorktrees: includeWorktrees)
    }

    /// Metadata for one session, or `nil` when it is missing, a sidechain, or
    /// has no summary. Without `directory`, every project is searched.
    public static func getSessionInfo(
        sessionID: String,
        directory: String? = nil
    ) async -> SDKSessionInfo? {
        await getSessionInfoImpl(sessionID: sessionID, directory: directory)
    }

    /// IDs of the subagents recorded for a session; empty when none are found.
    public static func listSubagents(
        sessionID: String,
        directory: String? = nil
    ) async -> [String] {
        await listSubagentsImpl(sessionID: sessionID, directory: directory)
    }

    /// A subagent's user and assistant messages in chronological order;
    /// empty when the session or subagent is not found.
    public static func getSubagentMessages(
        sessionID: String,
        agentID: String,
        directory: String? = nil,
        limit: Int? = nil,
        offset: Int = 0
    ) async -> [SessionTranscriptMessage] {
        await getSubagentMessagesImpl(
            sessionID: sessionID,
            agentID: agentID,
            directory: directory,
            limit: limit,
            offset: offset
        )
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
