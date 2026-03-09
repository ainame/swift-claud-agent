import Foundation
import Subprocess
#if canImport(System)
import System
#else
import SystemPackage
#endif

actor MessageRelay {
    private var continuation: AsyncThrowingStream<Message, Error>.Continuation?
    private var finished = false

    init(continuation: AsyncThrowingStream<Message, Error>.Continuation) {
        self.continuation = continuation
    }

    func yield(_ message: Message) {
        guard !finished else { return }
        continuation?.yield(message)
    }

    func finish(throwing error: Error? = nil) {
        guard !finished else { return }
        finished = true
        if let error {
            continuation?.finish(throwing: error)
        } else {
            continuation?.finish()
        }
        continuation = nil
    }
}

actor InputRelay {
    enum Command: Sendable {
        case write(String)
        case finish
    }

    private var continuation: AsyncStream<Command>.Continuation?
    let stream: AsyncStream<Command>

    init() {
        var captured: AsyncStream<Command>.Continuation?
        self.stream = AsyncStream { continuation in
            captured = continuation
        }
        self.continuation = captured
    }

    func write(_ line: String) {
        continuation?.yield(.write(line))
    }

    func finish() {
        continuation?.yield(.finish)
        continuation?.finish()
        continuation = nil
    }
}

actor StderrBuffer {
    private var fragments: [String] = []
    private let handler: (@Sendable (String) -> Void)?

    init(handler: (@Sendable (String) -> Void)?) {
        self.handler = handler
    }

    func append(_ line: String) {
        fragments.append(line)
        handler?(line)
    }

    func combined() -> String? {
        let value = fragments.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

actor ExecutionHandle {
    private var execution: Execution?

    func set(_ execution: Execution) {
        self.execution = execution
    }

    func interrupt() throws {
        guard let execution else {
            throw ClaudeAgentError.processNotRunning
        }
        #if os(Windows)
        throw ClaudeAgentError.processNotRunning
        #else
        try execution.send(signal: .interrupt, toProcessGroup: true)
        #endif
    }
}

actor ClaudeAgentProcess {
    private static let minimumCLIVersion = "2.0.0"

    private let options: ClaudeAgentOptions
    private let relay: MessageRelay
    private let input = InputRelay()
    private let stderr: StderrBuffer
    private let execution = ExecutionHandle()
    private var task: Task<Void, Error>?

    init(options: ClaudeAgentOptions, relay: MessageRelay) {
        self.options = options
        self.relay = relay
        self.stderr = StderrBuffer(handler: options.stderrHandler)
    }

    func start() async throws {
        guard task == nil else { return }

        if !options.skipVersionCheck {
            try await validateVersionIfNeeded()
        }

        let arguments = try buildArguments()
        let executable = try resolveExecutable()
        let environment = buildEnvironment()
        let workingDirectory = options.cwd.map { FilePath($0) }
        let relay = self.relay
        let inputStream = self.input.stream
        let stderrBuffer = self.stderr
        let executionHandle = self.execution

        task = Task {
            let result = try await Subprocess.run(
                executable,
                arguments: Arguments(arguments),
                environment: environment,
                workingDirectory: workingDirectory
            ) { execution, standardInput, standardOutput, standardError in
                await executionHandle.set(execution)

                try await withThrowingTaskGroup(of: Void.self) { group in
                    group.addTask {
                        for await command in inputStream {
                            switch command {
                            case .write(let line):
                                _ = try await standardInput.write(Array(line.utf8))
                            case .finish:
                                try await standardInput.finish()
                                return
                            }
                        }
                        try await standardInput.finish()
                    }

                    group.addTask {
                        for try await line in standardOutput.lines() {
                            if let message = try MessageParser.parse(line: line) {
                                await relay.yield(message)
                            }
                        }
                    }

                    group.addTask {
                        for try await line in standardError.lines() {
                            await stderrBuffer.append(line)
                        }
                    }

                    try await group.waitForAll()
                }
            }

            if result.terminationStatus.isSuccess {
                await relay.finish()
            } else {
                await relay.finish(
                    throwing: ClaudeAgentError.processExited(
                        result.terminationStatus,
                        await stderrBuffer.combined()
                    )
                )
            }
        }
    }

    func send(prompt: String, sessionID: String = "") async throws {
        let payload: [String: Any?] = [
            "type": "user",
            "session_id": sessionID,
            "message": [
                "role": "user",
                "content": prompt,
            ],
            "parent_tool_use_id": nil,
        ]
        let line = try encodeJSONObject(payload)
        await input.write(line + "\n")
    }

    func finishInput() async throws {
        await input.finish()
    }

    func interrupt() async throws {
        try await execution.interrupt()
    }

    func waitForExit() async throws {
        guard let task else {
            throw ClaudeAgentError.processNotRunning
        }
        try await task.value
    }

    private func resolveExecutable() throws -> Executable {
        if let cliPath = options.cliPath {
            guard FileManager.default.isExecutableFile(atPath: cliPath) else {
                throw ClaudeAgentError.cliNotFound(cliPath)
            }
            return .path(FilePath(cliPath))
        }
        return .name("claude")
    }

    private func buildArguments() throws -> [String] {
        var arguments = ["--output-format", "stream-json", "--verbose", "--input-format", "stream-json"]

        if let systemPrompt = options.systemPrompt {
            arguments.append(contentsOf: ["--system-prompt", systemPrompt])
        } else {
            arguments.append(contentsOf: ["--system-prompt", ""])
        }

        if let appendSystemPrompt = options.appendSystemPrompt {
            arguments.append(contentsOf: ["--append-system-prompt", appendSystemPrompt])
        }
        if !options.allowedTools.isEmpty {
            arguments.append(contentsOf: ["--allowedTools", options.allowedTools.joined(separator: ",")])
        }
        if !options.disallowedTools.isEmpty {
            arguments.append(contentsOf: ["--disallowedTools", options.disallowedTools.joined(separator: ",")])
        }
        if let maxTurns = options.maxTurns {
            arguments.append(contentsOf: ["--max-turns", String(maxTurns)])
        }
        if let maxBudgetUSD = options.maxBudgetUSD {
            arguments.append(contentsOf: ["--max-budget-usd", String(maxBudgetUSD)])
        }
        if let model = options.model {
            arguments.append(contentsOf: ["--model", model])
        }
        if let fallbackModel = options.fallbackModel {
            arguments.append(contentsOf: ["--fallback-model", fallbackModel])
        }
        if let permissionPromptToolName = options.permissionPromptToolName {
            arguments.append(contentsOf: ["--permission-prompt-tool", permissionPromptToolName])
        }
        if let permissionMode = options.permissionMode {
            arguments.append(contentsOf: ["--permission-mode", permissionMode.rawValue])
        }
        if options.continueConversation {
            arguments.append("--continue")
        }
        if let resume = options.resume {
            arguments.append(contentsOf: ["--resume", resume])
        }
        if let settings = options.settings {
            arguments.append(contentsOf: ["--settings", settings])
        }
        for directory in options.addDirectories {
            arguments.append(contentsOf: ["--add-dir", directory])
        }
        if options.includePartialMessages {
            arguments.append("--include-partial-messages")
        }

        for key in options.extraArguments.keys.sorted() {
            guard let value = options.extraArguments[key] else { continue }
            switch value {
            case .flag:
                arguments.append("--\(key)")
            case .value(let string):
                arguments.append(contentsOf: ["--\(key)", string])
            }
        }

        return arguments
    }

    private func buildEnvironment() -> Environment {
        var environment: Environment = .inherit
        var updates: [Environment.Key: String?] = [
            "CLAUDE_CODE_ENTRYPOINT": "sdk-swift",
        ]
        for (key, value) in options.env {
            updates[Environment.Key(rawValue: key)!] = value
        }
        environment = environment.updating(updates)
        return environment
    }

    private func validateVersionIfNeeded() async throws {
        let executable = try resolveExecutable()
        let result = try await Subprocess.run(
            executable,
            arguments: ["--version"],
            environment: buildEnvironment(),
            output: .string(limit: 4096)
        )
        guard result.terminationStatus.isSuccess else {
            throw ClaudeAgentError.processExited(result.terminationStatus, nil)
        }

        let versionOutput = (result.standardOutput ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let version = parseVersion(from: versionOutput) else {
            return
        }
        guard compareVersions(version, Self.minimumCLIVersion) != .orderedAscending else {
            throw ClaudeAgentError.invalidMessage(
                "Claude CLI \(version) is older than required \(Self.minimumCLIVersion)"
            )
        }
    }

    private func parseVersion(from output: String) -> String? {
        let components = output.split(separator: " ")
        return components.first.map(String.init)
    }

    private func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let right = rhs.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(left.count, right.count)

        for index in 0..<count {
            let leftValue = index < left.count ? left[index] : 0
            let rightValue = index < right.count ? right[index] : 0
            if leftValue < rightValue {
                return .orderedAscending
            }
            if leftValue > rightValue {
                return .orderedDescending
            }
        }

        return .orderedSame
    }

    private func encodeJSONObject(_ object: [String: Any?]) throws -> String {
        let sanitized = object.compactMapValues { $0 }
        let data = try JSONSerialization.data(withJSONObject: sanitized)
        guard let string = String(data: data, encoding: .utf8) else {
            throw ClaudeAgentError.invalidMessage("failed to encode input JSON")
        }
        return string
    }
}
