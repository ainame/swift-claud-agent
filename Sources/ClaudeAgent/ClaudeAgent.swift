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
                    try await process.finishInput(waitForRunEnd: true)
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

    /// Renames a session by appending a custom-title entry; the latest title wins.
    /// Throws ``ClaudeAgentError/sessionNotFound(_:)`` when the session is missing.
    public static func renameSession(sessionID: String, title: String, directory: String? = nil) async throws {
        try await renameSessionImpl(sessionID: sessionID, title: title, directory: directory)
    }

    /// Tags a session (Unicode-sanitized), or clears the tag when `tag` is nil.
    public static func tagSession(sessionID: String, tag: String?, directory: String? = nil) async throws {
        try await tagSessionImpl(sessionID: sessionID, tag: tag, directory: directory)
    }

    /// Deletes a session file and its subagent transcripts. This cannot be undone.
    public static func deleteSession(sessionID: String, directory: String? = nil) async throws {
        try await deleteSessionImpl(sessionID: sessionID, directory: directory)
    }

    /// Copies a session into a new session with fresh message UUIDs, optionally
    /// truncated after `upToMessageID`. The fork is titled `title`, or
    /// "<original title> (fork)".
    public static func forkSession(
        sessionID: String,
        directory: String? = nil,
        upToMessageID: String? = nil,
        title: String? = nil
    ) async throws -> ForkSessionResult {
        try await forkSessionImpl(sessionID: sessionID, directory: directory, upToMessageID: upToMessageID, title: title)
    }
}
