import Foundation
import Subprocess
#if canImport(System)
import System
#else
import SystemPackage
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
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

actor ClaudeAgentProcess {
    private static let minimumCLIVersion = "2.0.0"
    /// Task types that keep the run open until they reach a terminal status.
    static let deferringTaskTypes: Set<String> = ["local_agent", "local_workflow"]
    /// Default for `CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS` (10 minutes).
    static let defaultRunEndCeilingMS = 600_000
    private static let maxRunEndCeilingMS = Int(Int32.max)

    /// Mutable only so a store-backed resume can point the CLI at its materialized config dir.
    private var options: ClaudeAgentOptions
    private var mirrorBatcher: TranscriptMirrorBatcher?
    private let relay: MessageRelay
    private let input = InputRelay()
    private let stderr: StderrBuffer

    private var task: Task<Void, Error>?
    /// Set while `start()` is suspended before `task` exists, so a concurrent
    /// call (actor reentrancy) cannot launch a second CLI.
    private var isStarting = false
    private var requestCounter = 0
    private var hookCallbacks: [String: HookCallback] = [:]
    private var pendingControlResponses: [String: CheckedContinuation<[String: JSONValue], Error>] = [:]
    // Run tracking: a result ends one turn, not necessarily the run. Stdin
    // stays open while hooks, `canUseTool` or SDK MCP servers may still need
    // control responses (background agents, follow-up turns they wake).
    private var runEnded = false
    private var runFinal = false
    private var runEndWaiters: [CheckedContinuation<Void, Never>] = []
    private var resultReceived = false
    private var turnInProgress = false
    private var sessionState: String?
    private var inflightTasks: Set<String> = []
    private var runEndCeilingTask: Task<Void, Never>?
    private var runEndCeilingGeneration = 0
    private var inflightControlRequests: [String: Task<Void, Never>] = [:]
    private var initializationResult: ServerInfo?
    /// The latest result when it reported `is_error`; cleared once the
    /// conversation moves on. Used to turn the CLI's deliberate non-zero exit
    /// after an error result into ``ClaudeAgentError/resultError(_:_:)``.
    private var lastErrorResult: ResultMessage?

    init(options: ClaudeAgentOptions, relay: MessageRelay) {
        self.options = options
        self.relay = relay
        self.stderr = StderrBuffer(handler: options.stderrHandler ?? options.stderr)
    }

    func start() async throws {
        guard task == nil, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }

        if !options.skipVersionCheck {
            try await validateVersionIfNeeded()
        }
        if options.canUseTool != nil, options.permissionPromptToolName != nil {
            throw ClaudeAgentError.invalidMessage("canUseTool and permissionPromptToolName cannot be used together")
        }

        try validateSessionStoreOptions(options)
        // Load a store-backed resume into a temporary config dir before spawning.
        let materialized = try await materializeResumeSession(options)
        // Until the subprocess task owns the temp dir, remove it on any early failure.
        var materializedHandedOff = false
        defer {
            if !materializedHandedOff { materialized?.cleanup() }
        }
        if let materialized {
            options.env["CLAUDE_CONFIG_DIR"] = materialized.configDirectory.path
            options.resume = materialized.resumeSessionID
            options.continueConversation = false
        }
        if let store = options.sessionStore {
            let projectsDirectory = materialized?.projectsDirectory.path ?? Self.projectsDirectoryPath(env: options.env)
            mirrorBatcher = TranscriptMirrorBatcher(
                store: store,
                projectsDirectory: projectsDirectory,
                flushMode: options.sessionStoreFlush,
                onError: { [weak self] key, error in
                    await self?.reportMirrorError(key: key, error: error)
                }
            )
        }
        let mirrorBatcher = self.mirrorBatcher

        let arguments = try buildArguments()
        let executable = try resolveExecutable()
        let environment = buildEnvironment()
        let workingDirectory = options.cwd.map { FilePath($0) }
        let platformOptions = try buildPlatformOptions()
        let inputStream = self.input.stream
        let stderrBuffer = self.stderr
        // Split on LF only: JSON strings may legally contain raw U+2028/U+2029,
        // which the default line-break separator would split on.
        let lineSeparator = SubprocessOutputSequence.StringSequence<UTF8>.Separator.unicodeScalarSequence(["\n"])
        let stdoutBuffering: SubprocessOutputSequence.StringSequence<UTF8>.BufferingPolicy = options.maxBufferSize.map { .maxLineLength($0) } ?? .unbounded

        materializedHandedOff = true
        task = Task {
            defer { materialized?.cleanup() }
            let result: ExecutionResult<Void, SequenceOutput, SequenceOutput>
            do {
                result = try await Subprocess.run(
                    executable,
                    arguments: Arguments(arguments),
                    environment: environment,
                    workingDirectory: workingDirectory,
                    platformOptions: platformOptions,
                    input: .inputWriter,
                    output: .sequence,
                    error: .sequence
                ) { execution in
                    let standardInput = execution.standardInputWriter
                    let standardOutput = execution.standardOutput
                    let standardError = execution.standardError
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
                            for try await line in standardOutput.strings(separatedBy: lineSeparator, bufferingPolicy: stdoutBuffering) {
                                try await self.handleOutputLine(line)
                            }
                            // stdout closed: the CLI is exiting, so stop waiting for
                            // input that can no longer be delivered.
                            await self.input.finish()
                        }

                        group.addTask {
                            for try await line in standardError.strings(separatedBy: lineSeparator, bufferingPolicy: .unbounded) {
                                await stderrBuffer.append(line)
                            }
                        }

                        try await group.waitForAll()
                    }
                }
            } catch {
                // Entries mirrored before a failure are still delivered.
                await mirrorBatcher?.flush()
                throw error
            }

            // Deliver any mirrored entries still buffered before the stream ends.
            await mirrorBatcher?.flush()
            if result.terminationStatus.isSuccess {
                self.failPendingRequestsIfNeeded(nil)
                await self.relay.finish()
            } else {
                let error: ClaudeAgentError
                if let errorResult = self.lastErrorResult {
                    // stderr is not carried over: the result already holds the real cause.
                    error = .resultError(errorResult, result.terminationStatus)
                } else {
                    error = .processExited(result.terminationStatus, await stderrBuffer.combined())
                }
                self.failPendingRequestsIfNeeded(error)
                await self.relay.finish(throwing: error)
            }
        }

        try await initialize()
    }

    func send(prompt: String, sessionID: String = "") async throws {
        // Each prompt owes a run of its own, result included.
        reopenRun()
        resultReceived = false
        clearRunEndCeiling()
        var payload: [String: Any?] = [
            "type": "user",
            "session_id": sessionID,
            "message": [
                "role": "user",
                "content": prompt,
            ],
            "parent_tool_use_id": nil,
        ]
        if options.verbatimPrompts {
            payload["client_composed"] = true
        }
        try await writeJSONObject(payload)
    }

    /// Closes stdin. With `waitForRunEnd`, first waits until the run is over
    /// when the CLI may still send control requests: the CLI reports `idle`
    /// after a result, or (for CLIs without session state) a result arrives
    /// with no tracked background task in flight, or the process exits.
    func finishInput(waitForRunEnd: Bool = false) async throws {
        if waitForRunEnd, requiresBidirectionalInputHold {
            await waitForRunEndSignal()
        }
        runFinal = true
        clearRunEndCeiling()
        await input.finish()
    }

    func waitForExit() async throws {
        guard let task else {
            throw ClaudeAgentError.processNotRunning
        }
        try await task.value
    }

    func interrupt() async throws {
        _ = try await sendControlRequest(["subtype": "interrupt"])
    }

    func setPermissionMode(_ mode: PermissionMode) async throws {
        _ = try await sendControlRequest(["subtype": "set_permission_mode", "mode": mode.rawValue])
    }

    func setModel(_ model: String?) async throws {
        _ = try await sendControlRequest(["subtype": "set_model", "model": model as Any])
    }

    func rewindFiles(userMessageID: String) async throws {
        _ = try await sendControlRequest(["subtype": "rewind_files", "user_message_id": userMessageID])
    }

    func reconnectMCPServer(_ serverName: String) async throws {
        _ = try await sendControlRequest(["subtype": "mcp_reconnect", "serverName": serverName])
    }

    func toggleMCPServer(_ serverName: String, enabled: Bool) async throws {
        _ = try await sendControlRequest(["subtype": "mcp_toggle", "serverName": serverName, "enabled": enabled])
    }

    func stopTask(_ taskID: String) async throws {
        _ = try await sendControlRequest(["subtype": "stop_task", "task_id": taskID])
    }

    func getMCPStatus() async throws -> MCPStatusResponse {
        let response = try await sendControlRequest(["subtype": "mcp_status"])
        return try decodeMCPStatusResponse(response)
    }

    func getContextUsage() async throws -> ContextUsageResponse {
        ContextUsageResponse(try await sendControlRequest(["subtype": "get_context_usage"]))
    }

    func getServerInfo() -> ServerInfo? {
        initializationResult
    }

    private var requiresBidirectionalInputHold: Bool {
        options.canUseTool != nil || !options.hooks.isEmpty || !sdkServers.isEmpty
    }

    private var sdkServers: [String: SDKMCPServer] {
        options.mcpServers.compactMapValues(\.sdkServer)
    }

    private func initialize() async throws {
        hookCallbacks.removeAll()

        var hooksConfig: [String: Any] = [:]
        var blocksOnFailure = false
        if !options.hooks.isEmpty {
            for event in HookEvent.allCases {
                guard let matchers = options.hooks[event], !matchers.isEmpty else { continue }
                var encodedMatchers: [[String: Any]] = []
                for matcher in matchers {
                    var callbackIDs: [String] = []
                    for callback in matcher.hooks {
                        let callbackID = "hook_\(hookCallbacks.count)"
                        hookCallbacks[callbackID] = callback
                        callbackIDs.append(callbackID)
                    }
                    var entry: [String: Any] = [
                        "hookCallbackIds": callbackIDs,
                    ]
                    if let matcher = matcher.matcher {
                        entry["matcher"] = matcher
                    }
                    if let timeout = matcher.timeout {
                        entry["timeout"] = timeout
                    }
                    if let onFailure = matcher.onFailure {
                        entry["onFailure"] = onFailure.rawValue
                        blocksOnFailure = blocksOnFailure || onFailure != .continue
                    }
                    encodedMatchers.append(entry)
                }
                hooksConfig[event.rawValue] = encodedMatchers
            }
        }

        var request: [String: Any?] = [
            "subtype": "initialize",
            "hooks": hooksConfig.isEmpty ? nil : hooksConfig,
        ]
        if !options.agents.isEmpty {
            request["agents"] = try encodeAgents()
        }
        switch options.systemPrompt {
        case .preset(let preset)?:
            if let exclude = preset.excludeDynamicSections {
                request["excludeDynamicSections"] = exclude
            }
            if let snapshot = preset.snapshot {
                request["systemPromptSnapshot"] = snapshot
            }
        case .custom(_, let snapshot?)?:
            request["systemPromptSnapshot"] = snapshot
        default:
            break
        }
        // `.all` and unset are the same on the wire (no filter).
        if case .list(let names)? = options.skills {
            request["skills"] = names
        }
        if options.forwardSubagentText {
            request["forwardSubagentText"] = true
        }
        let response = try await sendControlRequest(request)
        // A hook set to fail closed must not silently fail open: a CLI that does
        // not honor onFailure drops it, and an already-running session ignores
        // the hooks entirely.
        if blocksOnFailure {
            if response["hook_on_failure_supported"]?.boolValue != true {
                throw ClaudeAgentError.connectionFailed(
                    "The process answering initialize does not honor onFailure on hook matchers, so a hook that fails would not block. Update Claude Code, or remove onFailure: .block from your hooks."
                )
            }
            if response["hooks_applied"]?.boolValue == false {
                throw ClaudeAgentError.connectionFailed(
                    "This session was already running and did not register your hooks, so a hook set to onFailure: .block would never run. Start a new session, or remove onFailure: .block from your hooks."
                )
            }
        }
        initializationResult = ServerInfo(
            commands: response["commands"]?.arrayValue ?? [],
            outputStyle: response["output_style"]?.stringValue
        )
    }

    private func handleOutputLine(_ rawLine: String) async throws {
        // Some CLI builds print non-JSON diagnostics (e.g. `[SandboxDebug]`)
        // to stdout; skip them. A line that looks like JSON but fails to parse
        // is still an error.
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasPrefix("{") else { return }
        let json = try parseJSONObject(line)
        guard let type = json["type"]?.stringValue else {
            throw ClaudeAgentError.invalidMessage("missing type field")
        }

        switch type {
        case "control_response":
            try handleControlResponse(json)
            return
        case "control_request":
            spawnControlRequestHandler(json)
            return
        case "transcript_mirror":
            // SessionStore write path: hand frames to the batcher; never yielded.
            if let filePath = json["filePath"]?.stringValue, let entries = json["entries"]?.arrayValue {
                await mirrorBatcher?.enqueue(filePath: filePath, entries: entries.compactMap(\.objectValue))
            }
            return
        case "control_cancel_request":
            // The CLI abandoned this request: cancel the handler and send no response.
            if let requestID = json["request_id"]?.stringValue,
               let handler = inflightControlRequests.removeValue(forKey: requestID) {
                handler.cancel()
            }
            return
        default:
            break
        }

        let subtype = json["subtype"]?.stringValue
        if type == "system" {
            let hadTasksInFlight = !inflightTasks.isEmpty
            trackTaskLifecycle(json)
            if hadTasksInFlight, inflightTasks.isEmpty {
                rearmRunEndCeilingBetweenTurns()
            }
            if subtype == "session_state_changed" {
                onSessionState(json["state"]?.stringValue)
                // Frames sent only because the SDK asked for session state.
                if json["sdk_host_only"]?.boolValue == true {
                    return
                }
            }
        }

        if type == "result" {
            resultReceived = true
            turnInProgress = false
            if sessionState == nil || sessionState == "idle" || !requiresBidirectionalInputHold {
                maybeEndRun()
            } else if sessionState != "requires_action" {
                armRunEndCeiling()
            }
        } else if !(type == "system" && subtype == "session_state_changed") {
            // Any other conversation message means a later crash is not the
            // expected exit after an error result.
            lastErrorResult = nil
            if (type == "assistant" || type == "stream_event"), json["parent_tool_use_id"]?.stringValue == nil {
                turnInProgress = true
                reopenRun()
                clearRunEndCeiling()
            }
        }

        if let message = try MessageParser.parse(line: line) {
            if case let .result(result) = message {
                lastErrorResult = result.isError ? result : nil
                // Consumers that see a result can rely on the store being current for that turn.
                await mirrorBatcher?.flush()
            }
            await relay.yield(message)
        }
    }

    private func reportMirrorError(key: SessionKey?, error: String) async {
        await relay.yield(.mirrorError(MirrorErrorMessage(key: key, error: error)))
    }

    /// `<config dir>/projects` as the CLI will see it (options env first).
    static func projectsDirectoryPath(env: [String: String]) -> String {
        let configDirectory = env["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 }
            ?? ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude").path
        return URL(fileURLWithPath: configDirectory).appendingPathComponent("projects").path
    }

    private func spawnControlRequestHandler(_ json: [String: JSONValue]) {
        let requestID = json["request_id"]?.stringValue
        let handler = Task {
            try? await self.handleIncomingControlRequest(json)
            if let requestID {
                self.controlRequestFinished(requestID)
            }
        }
        if let requestID {
            inflightControlRequests[requestID] = handler
        }
    }

    private func controlRequestFinished(_ requestID: String) {
        inflightControlRequests.removeValue(forKey: requestID)
    }

    // MARK: Run tracking

    private func trackTaskLifecycle(_ json: [String: JSONValue]) {
        guard let taskID = json["task_id"]?.stringValue, !taskID.isEmpty else { return }
        switch json["subtype"]?.stringValue {
        case "task_started":
            if let taskType = json["task_type"]?.stringValue, Self.deferringTaskTypes.contains(taskType) {
                inflightTasks.insert(taskID)
            }
        case "task_notification":
            inflightTasks.remove(taskID)
        case "task_updated":
            if let status = json["patch"]?.objectValue?["status"]?.stringValue, terminalTaskStatuses.contains(status) {
                inflightTasks.remove(taskID)
            }
        default:
            break
        }
    }

    private func onSessionState(_ state: String?) {
        sessionState = state
        if state == "idle" {
            if resultReceived {
                maybeEndRun()
            }
            return
        }
        // Work taken up after the run ended (a finished background task woke
        // the CLI) reopens the run until the next `idle`.
        reopenRun()
        if state == "requires_action" {
            clearRunEndCeiling()
        } else {
            rearmRunEndCeilingBetweenTurns()
        }
    }

    private func maybeEndRun() {
        // Tracked background tasks may still need hook or SDK MCP responses.
        guard inflightTasks.isEmpty else { return }
        endRun()
    }

    private func endRun() {
        clearRunEndCeiling()
        runEnded = true
        let waiters = runEndWaiters
        runEndWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    private func reopenRun() {
        if runEnded, !runFinal {
            runEnded = false
        }
    }

    private func waitForRunEndSignal() async {
        if runEnded {
            return
        }
        await withCheckedContinuation { continuation in
            runEndWaiters.append(continuation)
        }
    }

    /// Bounds the wait between turns while the CLI still reports work, like
    /// the CLI's own `CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS`.
    private func armRunEndCeiling() {
        clearRunEndCeiling()
        let ceilingMS = runEndCeilingMS()
        guard ceilingMS > 0, !runEnded, !runFinal, !turnInProgress, requiresBidirectionalInputHold else {
            return
        }
        let generation = runEndCeilingGeneration
        runEndCeilingTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(min(ceilingMS, Self.maxRunEndCeilingMS)) * 1_000_000)
            guard !Task.isCancelled else { return }
            self.runEndCeilingFired(generation: generation)
        }
    }

    private func runEndCeilingFired(generation: Int) {
        guard generation == runEndCeilingGeneration else { return }
        runEndCeilingTask = nil
        // A tracked background agent is never cut off; the ceiling restarts once it settles.
        guard inflightTasks.isEmpty else { return }
        endRun()
    }

    private func rearmRunEndCeilingBetweenTurns() {
        if resultReceived, let state = sessionState, state != "idle", state != "requires_action" {
            armRunEndCeiling()
        }
    }

    private func clearRunEndCeiling() {
        runEndCeilingGeneration += 1
        runEndCeilingTask?.cancel()
        runEndCeilingTask = nil
    }

    /// `CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS` as the CLI will see it; `0` means no limit.
    private func runEndCeilingMS() -> Int {
        let raw = options.env["CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS"]
            ?? ProcessInfo.processInfo.environment["CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS"]
        guard let raw else { return Self.defaultRunEndCeilingMS }
        guard let value = Int(raw), value >= 0 else { return Self.defaultRunEndCeilingMS }
        return value
    }

    private func handleControlResponse(_ json: [String: JSONValue]) throws {
        guard
            let response = json["response"]?.objectValue,
            let requestID = response["request_id"]?.stringValue
        else {
            throw ClaudeAgentError.invalidMessage("control response missing request_id")
        }

        let continuation = pendingControlResponses.removeValue(forKey: requestID)
        guard let continuation else { return }

        if response["subtype"]?.stringValue == "error" {
            continuation.resume(throwing: ClaudeAgentError.invalidMessage(response["error"]?.stringValue ?? "Unknown control error"))
            return
        }

        continuation.resume(returning: response["response"]?.objectValue ?? [:])
    }

    private func handleIncomingControlRequest(_ json: [String: JSONValue]) async throws {
        guard
            let requestID = json["request_id"]?.stringValue,
            let request = json["request"]?.objectValue,
            let subtype = request["subtype"]?.stringValue
        else {
            throw ClaudeAgentError.invalidMessage("control request missing fields")
        }

        do {
            let responseData: [String: Any]
            switch subtype {
            case "can_use_tool":
                responseData = try await handleCanUseToolRequest(request)
            case "hook_callback":
                responseData = try await handleHookCallbackRequest(request)
            case "mcp_message":
                responseData = try await handleMCPControlRequest(request)
            default:
                throw ClaudeAgentError.invalidMessage("Unsupported control request subtype: \(subtype)")
            }

            try await writeJSONObject([
                "type": "control_response",
                "response": [
                    "subtype": "success",
                    "request_id": requestID,
                    "response": responseData,
                ],
            ])
        } catch {
            try await writeJSONObject([
                "type": "control_response",
                "response": [
                    "subtype": "error",
                    "request_id": requestID,
                    "error": String(describing: error.localizedDescription),
                ],
            ])
        }
    }

    private func handleCanUseToolRequest(_ request: [String: JSONValue]) async throws -> [String: Any] {
        guard let callback = options.canUseTool else {
            throw ClaudeAgentError.invalidMessage("canUseTool callback is not configured")
        }
        guard
            let toolName = request["tool_name"]?.stringValue,
            let input = request["input"]?.objectValue
        else {
            throw ClaudeAgentError.invalidMessage("can_use_tool request missing fields")
        }

        let suggestions = try request["permission_suggestions"]?.arrayValue?.map(PermissionUpdate.init(jsonValue:)) ?? []
        let context = ToolPermissionContext(
            signal: nil,
            suggestions: suggestions,
            toolUseID: request["tool_use_id"]?.stringValue,
            agentID: request["agent_id"]?.stringValue,
            blockedPath: request["blocked_path"]?.stringValue,
            decisionReason: request["decision_reason"]?.stringValue,
            title: request["title"]?.stringValue,
            displayName: request["display_name"]?.stringValue,
            description: request["description"]?.stringValue
        )
        let result = try await callback(toolName, input, context)
        switch result {
        case .allow(let updatedInput, let updatedPermissions):
            var response: [String: Any] = [
                "behavior": "allow",
                "updatedInput": (updatedInput ?? input).mapValues(\.foundationValue),
            ]
            if let updatedPermissions {
                response["updatedPermissions"] = updatedPermissions.map { $0.jsonValue.foundationValue }
            }
            return response
        case .deny(let message, let interrupt):
            var response: [String: Any] = [
                "behavior": "deny",
                "message": message,
            ]
            if interrupt {
                response["interrupt"] = true
            }
            return response
        }
    }

    private func handleHookCallbackRequest(_ request: [String: JSONValue]) async throws -> [String: Any] {
        guard let callbackID = request["callback_id"]?.stringValue else {
            throw ClaudeAgentError.invalidMessage("hook_callback missing callback_id")
        }
        guard let callback = hookCallbacks[callbackID] else {
            throw ClaudeAgentError.invalidMessage("No hook callback for id \(callbackID)")
        }
        let input = request["input"]?.objectValue ?? [:]
        let toolUseID = request["tool_use_id"]?.stringValue
        let output = try await callback(input, toolUseID, HookContext())

        var converted: [String: Any] = [:]
        for (key, value) in output.jsonObject {
            switch key {
            case "async_":
                converted["async"] = value.foundationValue
            case "continue_":
                converted["continue"] = value.foundationValue
            default:
                converted[key] = value.foundationValue
            }
        }
        return converted
    }

    private func handleMCPControlRequest(_ request: [String: JSONValue]) async throws -> [String: Any] {
        guard
            let serverName = request["server_name"]?.stringValue,
            let message = request["message"]?.objectValue
        else {
            throw ClaudeAgentError.invalidMessage("mcp_message missing fields")
        }

        let response = try await handleSDKMCPRequest(serverName: serverName, message: message)
        return ["mcp_response": response]
    }

    static func toolErrorResult(_ message: String) -> [String: Any] {
        ["content": [["type": "text", "text": message]], "isError": true]
    }

    /// Maps tool result content to what the CLI renders: text and image pass
    /// through, resource links and text resources become text, and binary
    /// resources or unknown blocks are dropped.
    static func convertToolContent(_ items: [JSONValue]) -> [Any] {
        items.compactMap { item -> Any? in
            guard let object = item.objectValue else { return nil }
            switch object["type"]?.stringValue {
            case "text":
                guard let text = object["text"]?.stringValue else { return nil }
                return ["type": "text", "text": text]
            case "image":
                guard let data = object["data"]?.stringValue, let mimeType = object["mimeType"]?.stringValue else { return nil }
                return ["type": "image", "data": data, "mimeType": mimeType]
            case "resource_link":
                let parts = ["name", "uri", "description"].compactMap { object[$0]?.stringValue }.filter { !$0.isEmpty }
                return ["type": "text", "text": parts.isEmpty ? "Resource link" : parts.joined(separator: "\n")]
            case "resource":
                guard let text = object["resource"]?.objectValue?["text"]?.stringValue else { return nil }
                return ["type": "text", "text": text]
            default:
                return nil
            }
        }
    }

    private func handleSDKMCPRequest(serverName: String, message: [String: JSONValue]) async throws -> [String: Any] {
        guard let server = sdkServers[serverName] else {
            return [
                "jsonrpc": "2.0",
                "id": message["id"]?.foundationValue ?? NSNull(),
                "error": [
                    "code": -32601,
                    "message": "Server '\(serverName)' not found",
                ],
            ]
        }

        let method = message["method"]?.stringValue ?? ""
        let id = message["id"]?.foundationValue ?? NSNull()
        let params = message["params"]?.objectValue ?? [:]

        switch method {
        case "initialize":
            return [
                "jsonrpc": "2.0",
                "id": id,
                "result": [
                    "protocolVersion": "2024-11-05",
                    "capabilities": ["tools": [:]],
                    "serverInfo": [
                        "name": server.name,
                        "version": server.version,
                    ],
                ],
            ]
        case "tools/list":
            let tools = server.tools.map { tool -> [String: Any] in
                var result: [String: Any] = [
                    "name": tool.name,
                    "description": tool.description,
                    "inputSchema": tool.inputSchema.mapValues(\.foundationValue),
                ]
                if let annotations = tool.annotations {
                    let data = try? JSONEncoder().encode(annotations)
                    if let data,
                       let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        result["annotations"] = object
                    }
                    // MCP clients drop annotation fields they do not know, so
                    // client-specific hints travel in `_meta`.
                    if let maxResultSizeChars = annotations.maxResultSizeChars {
                        result["_meta"] = ["anthropic/maxResultSizeChars": maxResultSizeChars]
                    }
                }
                return result
            }
            return [
                "jsonrpc": "2.0",
                "id": id,
                "result": ["tools": tools],
            ]
        case "tools/call":
            // Unknown tools and handler failures come back as `isError` results
            // the model can read, never as protocol errors (like upstream).
            let name = params["name"]?.stringValue ?? ""
            let result: [String: Any]
            if let tool = server.tools.first(where: { $0.name == name }) {
                do {
                    let toolResult = try await tool.handler(params["arguments"]?.objectValue ?? [:])
                    result = [
                        "content": Self.convertToolContent(toolResult.content),
                        "isError": toolResult.isError,
                    ]
                } catch {
                    result = Self.toolErrorResult(error.localizedDescription)
                }
            } else {
                result = Self.toolErrorResult("Tool '\(name)' not found")
            }
            return [
                "jsonrpc": "2.0",
                "id": id,
                "result": result,
            ]
        case "notifications/initialized":
            return ["jsonrpc": "2.0", "result": [:]]
        default:
            return [
                "jsonrpc": "2.0",
                "id": id,
                "error": [
                    "code": -32601,
                    "message": "Method '\(method)' not found",
                ],
            ]
        }
    }

    private func sendControlRequest(_ request: [String: Any?]) async throws -> [String: JSONValue] {
        let requestID = nextRequestID()
        let response = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[String: JSONValue], Error>) in
            pendingControlResponses[requestID] = continuation
            Task {
                do {
                    try await writeJSONObject([
                        "type": "control_request",
                        "request_id": requestID,
                        "request": request,
                    ])
                } catch {
                    let continuation = self.pendingControlResponses.removeValue(forKey: requestID)
                    continuation?.resume(throwing: error)
                }
            }
        }
        return response
    }

    private func nextRequestID() -> String {
        requestCounter += 1
        let suffix = UUID().uuidString.prefix(8)
        return "req_\(requestCounter)_\(suffix)"
    }

    private func failPendingRequestsIfNeeded(_ error: Error?) {
        let pending = pendingControlResponses
        pendingControlResponses.removeAll()
        for (_, continuation) in pending {
            continuation.resume(throwing: error ?? ClaudeAgentError.processNotRunning)
        }
        // The process is gone: the run is over for good.
        runFinal = true
        endRun()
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

        switch options.systemPrompt {
        case nil:
            arguments.append(contentsOf: ["--system-prompt", ""])
        case .text(let text)?:
            arguments.append(contentsOf: ["--system-prompt", text])
        case .custom(let prompt, _)?:
            arguments.append(contentsOf: ["--system-prompt", prompt])
        case .file(let path)?:
            arguments.append(contentsOf: ["--system-prompt-file", path])
        case .preset(let preset)?:
            if let append = preset.append {
                arguments.append(contentsOf: ["--append-system-prompt", append])
            }
        }
        if let tools = options.tools {
            switch tools {
            case .list(let toolNames):
                arguments.append(contentsOf: ["--tools", toolNames.joined(separator: ",")])
            case .preset:
                arguments.append(contentsOf: ["--tools", "default"])
            }
        }

        let (allowedTools, settingSources) = try Self.applySkillsDefaults(options)
        if !allowedTools.isEmpty {
            arguments.append(contentsOf: ["--allowedTools", allowedTools.joined(separator: ",")])
        }
        if let maxTurns = options.maxTurns {
            arguments.append(contentsOf: ["--max-turns", String(maxTurns)])
        }
        if let maxBudgetUSD = options.maxBudgetUSD {
            arguments.append(contentsOf: ["--max-budget-usd", String(maxBudgetUSD)])
        }
        if !options.disallowedTools.isEmpty {
            arguments.append(contentsOf: ["--disallowedTools", options.disallowedTools.joined(separator: ",")])
        }
        if let taskBudget = options.taskBudget {
            arguments.append(contentsOf: ["--task-budget", String(taskBudget.total)])
        }
        if let model = options.model {
            arguments.append(contentsOf: ["--model", model])
        }
        if let fallbackModel = options.fallbackModel {
            arguments.append(contentsOf: ["--fallback-model", fallbackModel])
        }
        if !options.betas.isEmpty {
            arguments.append(contentsOf: ["--betas", options.betas.map(\.rawValue).joined(separator: ",")])
        }

        let permissionPromptToolName = options.canUseTool != nil ? "stdio" : options.permissionPromptToolName
        if let permissionPromptToolName {
            arguments.append(contentsOf: ["--permission-prompt-tool", permissionPromptToolName])
        }
        if let permissionMode = options.permissionMode {
            arguments.append(contentsOf: ["--permission-mode", permissionMode.rawValue])
        }
        if options.continueConversation {
            arguments.append("--continue")
        }
        // Equals form: a dash-leading value can never be parsed as a separate flag.
        if let resume = options.resume, !resume.isEmpty {
            arguments.append("--resume=\(resume)")
        }
        if let sessionID = options.sessionID, !sessionID.isEmpty {
            arguments.append("--session-id=\(sessionID)")
        }
        if let settingsValue = try buildSettingsValue() {
            arguments.append(contentsOf: ["--settings", settingsValue])
        }
        for directory in options.addDirectories {
            arguments.append(contentsOf: ["--add-dir", directory])
        }
        if !options.mcpServers.isEmpty {
            let encodedServers = options.mcpServers.mapValues(\.cliRepresentation)
            let data = try JSONSerialization.data(withJSONObject: ["mcpServers": encodedServers])
            let config = String(decoding: data, as: UTF8.self)
            arguments.append(contentsOf: ["--mcp-config", config])
        }
        if options.includePartialMessages {
            arguments.append("--include-partial-messages")
        }
        if options.includeHookEvents {
            arguments.append("--include-hook-events")
        }
        if options.strictMCPConfig {
            arguments.append("--strict-mcp-config")
        }
        if options.sessionStore != nil {
            arguments.append("--session-mirror")
        }
        if options.forkSession {
            arguments.append("--fork-session")
        }
        if let resumeSessionAt = options.resumeSessionAt, !resumeSessionAt.isEmpty {
            arguments.append("--resume-session-at=\(resumeSessionAt)")
        }
        // Forwarded even when empty so the CLI rejects a malformed guard
        // instead of the SDK silently disarming it.
        if let resumeDropsTurn = options.resumeDropsTurn {
            arguments.append("--resume-drops-turn=\(resumeDropsTurn)")
        }
        if let settingSources {
            arguments.append("--setting-sources=\(settingSources.map(\.rawValue).joined(separator: ","))")
        }
        for plugin in options.plugins {
            arguments.append(contentsOf: ["--plugin-dir", plugin.path])
        }

        for key in options.extraArguments.keys.sorted() {
            guard let value = options.extraArguments[key] else { continue }
            switch value {
            case .flag:
                arguments.append("--\(key)")
            case .value(let string) where string.hasPrefix("-"):
                // Equals form so a dash-leading value stays bound to its flag.
                arguments.append("--\(key)=\(string)")
            case .value(let string):
                arguments.append(contentsOf: ["--\(key)", string])
            }
        }

        // `thinking` takes precedence over the deprecated `maxThinkingTokens`.
        if let thinking = options.thinking {
            arguments.append(contentsOf: thinking.cliArguments)
        } else if let maxThinkingTokens = options.maxThinkingTokens {
            arguments.append(contentsOf: ["--max-thinking-tokens", String(maxThinkingTokens)])
        }
        if let effort = options.effort {
            arguments.append(contentsOf: ["--effort", effort.rawValue])
        }
        if let outputFormat = options.outputFormat {
            switch outputFormat {
            case .jsonSchema(let schema):
                let data = try JSONSerialization.data(withJSONObject: schema.mapValues(\.foundationValue))
                arguments.append(contentsOf: ["--json-schema", String(decoding: data, as: UTF8.self)])
            }
        }

        return arguments
    }

    /// Effective `allowedTools` and `settingSources` after applying
    /// ``ClaudeAgentOptions/skills``, mirroring upstream `_apply_skills_defaults`.
    static func applySkillsDefaults(_ options: ClaudeAgentOptions) throws -> ([String], [SettingSource]?) {
        var allowedTools = options.allowedTools
        var settingSources = options.settingSources
        guard let skills = options.skills else {
            return (allowedTools, settingSources)
        }
        switch skills {
        case .all:
            if !allowedTools.contains("Skill") {
                allowedTools.append("Skill")
            }
        case .list(let names):
            for name in names {
                try validateSkillName(name)
                let rule = "Skill(\(name))"
                if !allowedTools.contains(rule) {
                    allowedTools.append(rule)
                }
            }
        }
        if settingSources == nil {
            settingSources = [.user, .project]
        }
        return (allowedTools, settingSources)
    }

    /// Rejects skill names that cannot be carried safely in a `Skill(name)`
    /// rule or could never match a discovered skill.
    static func validateSkillName(_ name: String) throws {
        func invalid(_ reason: String) -> ClaudeAgentError {
            .invalidMessage("Invalid skill name \"\(name)\": \(reason)")
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            throw ClaudeAgentError.invalidMessage("Skill names must be non-empty strings")
        }
        if trimmed != name {
            throw invalid("leading or trailing whitespace can never match")
        }
        let forbidden = name.unicodeScalars.contains { scalar in
            "(),".unicodeScalars.contains(scalar)
                || scalar.value <= 0x1F
                || (0x7F...0x9F).contains(scalar.value)
                || scalar.value == 0xFEFF
        }
        if forbidden {
            throw invalid("parentheses, commas, control characters, and byte-order marks are not allowed")
        }
        if name == "*" {
            throw invalid("use .all to enable every skill")
        }
        if name.hasSuffix(":*") || name.hasSuffix(" *") {
            throw invalid("wildcard-suffix names are not allowed")
        }
        if name.hasPrefix("/") {
            throw invalid("skill names may not start with '/'")
        }
        if name.contains("\\\\") {
            throw invalid("consecutive backslashes are not allowed")
        }
        if name.hasSuffix("\\") {
            throw invalid("names may not end with an unpaired backslash")
        }
    }

    private func buildEnvironment() -> Environment {
        var environment: Environment = .inherit
        var updates: [Environment.Key: String?] = [
            "CLAUDE_CODE_ENTRYPOINT": "sdk-swift",
        ]
        if options.enableFileCheckpointing {
            updates["CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING"] = "true"
        }
        if let cwd = options.cwd {
            updates["PWD"] = cwd
        }
        // Keep SDK-spawned CLIs from thinking they run inside a Claude Code parent.
        updates["CLAUDECODE"] = nil as String?
        for (key, value) in options.env {
            updates[Environment.Key(rawValue: key)!] = value
        }
        // A derived label from an outer SDK session names that session's app.
        updates["CLAUDE_AGENT_SDK_DERIVED_CLIENT_APP"] = nil as String?
        if let clientApp = options.clientApp {
            updates["CLAUDE_AGENT_SDK_CLIENT_APP"] = clientApp
        }
        // Ask the CLI for session_state_changed frames to tell when the run is
        // over, unless the caller set the variable (in any case) themselves.
        let inherited = ProcessInfo.processInfo.environment.keys
        if !(options.env.keys.contains { $0.uppercased() == "CLAUDE_CODE_SDK_READS_SESSION_STATE" }
            || inherited.contains { $0.uppercased() == "CLAUDE_CODE_SDK_READS_SESSION_STATE" }) {
            updates["CLAUDE_CODE_SDK_READS_SESSION_STATE"] = "1"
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

        let versionOutput = result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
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

    private func writeJSONObject(_ object: [String: Any?]) async throws {
        let line = try encodeJSONObject(object)
        await input.write(line + "\n")
    }

    private func parseJSONObject(_ line: String) throws -> [String: JSONValue] {
        let data = Data(line.utf8)
        let object = try JSONSerialization.jsonObject(with: data)
        guard let dictionary = object as? [String: Any] else {
            throw ClaudeAgentError.invalidJSONLine(line)
        }
        return try dictionary.mapValues(JSONValue.init(any:))
    }

    private func encodeJSONObject(_ object: [String: Any?]) throws -> String {
        let sanitized = object.compactMapValues { $0 }
        let data = try JSONSerialization.data(withJSONObject: sanitized)
        guard let string = String(data: data, encoding: .utf8) else {
            throw ClaudeAgentError.invalidMessage("failed to encode input JSON")
        }
        return string
    }

    private func decodeMCPStatusResponse(_ value: [String: JSONValue]) throws -> MCPStatusResponse {
        let data = try JSONSerialization.data(withJSONObject: value.mapValues(\.foundationValue))
        return try JSONDecoder().decode(MCPStatusResponse.self, from: data)
    }

    private func buildSettingsValue() throws -> String? {
        let hasSettings = options.settings != nil
        let hasSandbox = options.sandbox != nil
        if !hasSettings && !hasSandbox {
            return nil
        }
        if hasSettings && !hasSandbox {
            return options.settings
        }

        var object: [String: Any] = [:]
        if let settings = options.settings {
            if settings.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") {
                if let data = settings.data(using: .utf8),
                   let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    object = parsed
                }
            } else if FileManager.default.fileExists(atPath: settings),
                      let data = FileManager.default.contents(atPath: settings),
                      let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                object = parsed
            } else {
                return settings
            }
        }
        if let sandbox = options.sandbox {
            object["sandbox"] = sandbox.jsonObject
        }
        let data = try JSONSerialization.data(withJSONObject: object)
        return String(decoding: data, as: UTF8.self)
    }

    private func encodeAgents() throws -> [String: Any] {
        let data = try JSONEncoder().encode(options.agents)
        let object = try JSONSerialization.jsonObject(with: data)
        guard let dictionary = object as? [String: Any] else {
            throw ClaudeAgentError.invalidMessage("Failed to encode agents")
        }
        return dictionary
    }

    private func buildPlatformOptions() throws -> PlatformOptions {
        var platformOptions = PlatformOptions()
        guard let user = options.user, !user.isEmpty else {
            return platformOptions
        }

        #if canImport(Darwin) || canImport(Glibc)
        if let numericUserID = UInt32(user) {
            platformOptions.userID = uid_t(numericUserID)
            return platformOptions
        }

        let resolvedUserID = try resolveUserID(username: user)
        platformOptions.userID = resolvedUserID
        return platformOptions
        #else
        return platformOptions
        #endif
    }

    #if canImport(Darwin) || canImport(Glibc)
    private func resolveUserID(username: String) throws -> uid_t {
        guard let cString = username.cString(using: .utf8) else {
            throw ClaudeAgentError.invalidMessage("Invalid username")
        }
        guard let pwd = cString.withUnsafeBufferPointer({ buffer in
            getpwnam(buffer.baseAddress)
        }) else {
            throw ClaudeAgentError.invalidMessage("Unknown user: \(username)")
        }
        return pwd.pointee.pw_uid
    }
    #endif
}
