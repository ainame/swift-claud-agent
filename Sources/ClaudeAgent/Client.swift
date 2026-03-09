import Foundation

public actor ClaudeAgentClient {
    private let relay: MessageRelay
    private let process: ClaudeAgentProcess
    private let stream: AsyncThrowingStream<Message, Error>

    public init(options: ClaudeAgentOptions = ClaudeAgentOptions()) {
        var capturedContinuation: AsyncThrowingStream<Message, Error>.Continuation?
        self.stream = AsyncThrowingStream { continuation in
            capturedContinuation = continuation
        }

        let relay = MessageRelay(continuation: capturedContinuation!)
        self.relay = relay
        self.process = ClaudeAgentProcess(options: options, relay: relay)
    }

    public func connect() async throws {
        try await process.start()
    }

    public func receiveMessages() -> AsyncThrowingStream<Message, Error> {
        stream
    }

    public func receiveResponse() -> AsyncThrowingStream<Message, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    for try await message in stream {
                        continuation.yield(message)
                        if case .result = message {
                            continuation.finish()
                            return
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    public func query(prompt: String, sessionID: String = "default") async throws {
        try await process.send(prompt: prompt, sessionID: sessionID)
    }

    public func finishInput() async throws {
        try await process.finishInput()
    }

    public func interrupt() async throws {
        try await process.interrupt()
    }

    public func setPermissionMode(_ mode: PermissionMode) async throws {
        try await process.setPermissionMode(mode)
    }

    public func setModel(_ model: String?) async throws {
        try await process.setModel(model)
    }

    public func rewindFiles(userMessageID: String) async throws {
        try await process.rewindFiles(userMessageID: userMessageID)
    }

    public func reconnectMCPServer(_ serverName: String) async throws {
        try await process.reconnectMCPServer(serverName)
    }

    public func toggleMCPServer(_ serverName: String, enabled: Bool) async throws {
        try await process.toggleMCPServer(serverName, enabled: enabled)
    }

    public func stopTask(_ taskID: String) async throws {
        try await process.stopTask(taskID)
    }

    public func getMCPStatus() async throws -> MCPStatusResponse {
        try await process.getMCPStatus()
    }

    public func getServerInfo() async -> ServerInfo? {
        await process.getServerInfo()
    }

    public func disconnect() async throws {
        try await process.finishInput()
        try await process.waitForExit()
    }

    @available(*, deprecated, message: "Use ClaudeAgent.listSessions(directory:limit:includeWorktrees:) instead.")
    public static func listSessions(
        directory: String? = nil,
        limit: Int? = nil,
        includeWorktrees: Bool = true
    ) -> [SDKSessionInfo] {
        ClaudeAgent.listSessions(directory: directory, limit: limit, includeWorktrees: includeWorktrees)
    }

    @available(*, deprecated, message: "Use ClaudeAgent.getSessionMessages(sessionID:directory:limit:offset:) instead.")
    public static func getSessionMessages(
        sessionID: String,
        directory: String? = nil,
        limit: Int? = nil,
        offset: Int = 0
    ) -> [SessionTranscriptMessage] {
        ClaudeAgent.getSessionMessages(sessionID: sessionID, directory: directory, limit: limit, offset: offset)
    }
}
