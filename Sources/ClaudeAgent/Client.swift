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

    public func query(prompt: String, sessionID: String = "default") async throws {
        try await process.send(prompt: prompt, sessionID: sessionID)
    }

    public func finishInput() async throws {
        try await process.finishInput()
    }

    public func interrupt() async throws {
        try await process.interrupt()
    }

    public func disconnect() async throws {
        try await process.finishInput()
        try await process.waitForExit()
    }
}
