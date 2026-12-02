import Foundation

/// A behavioral contract a ``SessionStore`` adapter broke.
public struct SessionStoreConformanceFailure: Error, CustomStringConvertible, Sendable {
    public let contract: String
    public var description: String { "SessionStore conformance failed: \(contract)" }
}

/// Checks a ``SessionStore`` adapter against the 14 behavioral contracts the
/// upstream SDK ships (`run_session_store_conformance`). Call it from your
/// adapter's tests:
///
/// ```swift
/// @Test func conformance() async throws {
///     try await SessionStoreConformance.run { MyStore(client: .test) }
/// }
/// ```
public enum SessionStoreConformance {
    public enum OptionalMethod: Sendable, Hashable {
        case listSessions
        case listSessionSummaries
        case delete
        case listSubkeys
    }

    /// Runs every contract, each against a fresh store from `makeStore`.
    /// Contracts for `listSessions`, `listSessionSummaries` and `listSubkeys`
    /// are skipped when the store returns nil (unsupported) or when listed in
    /// `skipOptional`. Delete support cannot be detected, so pass `.delete` in
    /// `skipOptional` for stores that cannot delete.
    public static func run(
        skipOptional: Set<OptionalMethod> = [],
        makeStore: @Sendable () async throws -> any SessionStore
    ) async throws {
        func check(_ condition: Bool, _ contract: String) throws {
            if !condition { throw SessionStoreConformanceFailure(contract: contract) }
        }
        func entry(_ fields: [String: JSONValue]) -> SessionStoreEntry {
            var result = fields
            result["type"] = result["type"] ?? .string("user")
            return result
        }
        let key = SessionKey(projectKey: "proj", sessionID: "sess")
        let mainSubkeys = SessionListSubkeysKey(projectKey: "proj", sessionID: "sess")

        let probe = try await makeStore()
        // Skipped methods are never called, even to probe for support.
        let probeSessions = skipOptional.contains(.listSessions) ? nil : try await probe.listSessions(projectKey: "probe")
        let probeSummaries = skipOptional.contains(.listSessionSummaries) ? nil : try await probe.listSessionSummaries(projectKey: "probe")
        let probeSubkeys = skipOptional.contains(.listSubkeys) ? nil : try await probe.listSubkeys(SessionListSubkeysKey(projectKey: "probe", sessionID: "probe"))
        let hasListSessions = !skipOptional.contains(.listSessions) && probeSessions != nil
        let hasListSummaries = !skipOptional.contains(.listSessionSummaries) && probeSummaries != nil
        let hasDelete = !skipOptional.contains(.delete)
        let hasListSubkeys = !skipOptional.contains(.listSubkeys) && probeSubkeys != nil

        // 1. append then load returns the same entries in order.
        var store = try await makeStore()
        try await store.append([entry(["uuid": .string("b"), "n": .number(1)]), entry(["uuid": .string("a"), "n": .number(2)])], for: key)
        try check(try await store.load(key) == [entry(["uuid": .string("b"), "n": .number(1)]), entry(["uuid": .string("a"), "n": .number(2)])], "append then load preserves entries and order")

        // 2. unknown keys load as nil.
        store = try await makeStore()
        try check(try await store.load(SessionKey(projectKey: "proj", sessionID: "nope")) == nil, "load of an unknown session returns nil")
        try await store.append([entry(["uuid": .string("x"), "n": .number(1)])], for: key)
        try check(try await store.load(SessionKey(projectKey: "proj", sessionID: "sess", subpath: "nope")) == nil, "load of an unknown subpath returns nil")

        // 3. multiple appends concatenate in call order.
        store = try await makeStore()
        try await store.append([entry(["uuid": .string("z"), "n": .number(1)])], for: key)
        try await store.append([entry(["uuid": .string("a"), "n": .number(2)]), entry(["uuid": .string("m"), "n": .number(3)])], for: key)
        try await store.append([entry(["uuid": .string("b"), "n": .number(4)])], for: key)
        try check(
            try await store.load(key) == [entry(["uuid": .string("z"), "n": .number(1)]), entry(["uuid": .string("a"), "n": .number(2)]), entry(["uuid": .string("m"), "n": .number(3)]), entry(["uuid": .string("b"), "n": .number(4)])],
            "appends concatenate in call order"
        )

        // 4. an empty append changes nothing.
        store = try await makeStore()
        try await store.append([entry(["uuid": .string("a"), "n": .number(1)])], for: key)
        try await store.append([], for: key)
        try check(try await store.load(key) == [entry(["uuid": .string("a"), "n": .number(1)])], "empty append is a no-op")

        // 5. subpaths are stored separately from the main transcript.
        store = try await makeStore()
        let sub1 = SessionKey(projectKey: "proj", sessionID: "sess", subpath: "subagents/agent-1")
        let sub2 = SessionKey(projectKey: "proj", sessionID: "sess", subpath: "subagents/agent-2")
        try await store.append([entry(["uuid": .string("m"), "n": .number(1)])], for: key)
        try await store.append([entry(["uuid": .string("s"), "n": .number(1)])], for: sub1)
        try check(try await store.load(key) == [entry(["uuid": .string("m"), "n": .number(1)])], "main transcript excludes subpath entries")
        try check(try await store.load(sub1) == [entry(["uuid": .string("s"), "n": .number(1)])], "subpath entries load separately")

        // 6. project keys isolate sessions with the same ID.
        store = try await makeStore()
        try await store.append([entry(["from": .string("A")])], for: SessionKey(projectKey: "A", sessionID: "s1"))
        try await store.append([entry(["from": .string("B")])], for: SessionKey(projectKey: "B", sessionID: "s1"))
        try check(try await store.load(SessionKey(projectKey: "A", sessionID: "s1")) == [entry(["from": .string("A")])], "project keys isolate sessions (A)")
        try check(try await store.load(SessionKey(projectKey: "B", sessionID: "s1")) == [entry(["from": .string("B")])], "project keys isolate sessions (B)")
        if hasListSessions {
            try check(try await store.listSessions(projectKey: "A")?.count == 1, "listSessions is scoped to its project (A)")
            try check(try await store.listSessions(projectKey: "B")?.count == 1, "listSessions is scoped to its project (B)")
        }

        if hasListSessions {
            // 7. listSessions returns main sessions with epoch-millisecond mtimes.
            store = try await makeStore()
            for (project, session) in [("proj", "a"), ("proj", "b"), ("other", "c")] {
                try await store.append([entry(["n": .number(1)])], for: SessionKey(projectKey: project, sessionID: session))
            }
            let sessions = try await store.listSessions(projectKey: "proj") ?? []
            try check(sessions.map(\.sessionID).sorted() == ["a", "b"], "listSessions returns the project's sessions")
            try check(sessions.allSatisfy { $0.mtime > 1_000_000_000_000 }, "listSessions mtimes are epoch milliseconds")
            try check(try await store.listSessions(projectKey: "never-appended-project") == [], "listSessions of an empty project is empty")

            // 8. listSessions excludes subagent transcripts.
            store = try await makeStore()
            try await store.append([entry(["n": .number(1)])], for: SessionKey(projectKey: "proj", sessionID: "main"))
            try await store.append([entry(["n": .number(1)])], for: SessionKey(projectKey: "proj", sessionID: "main", subpath: "subagents/agent-1"))
            try check(try await store.listSessions(projectKey: "proj")?.map(\.sessionID) == ["main"], "listSessions excludes subpaths")
        }

        if hasListSummaries {
            // 9. summaries are folded per main session, scoped and stable.
            store = try await makeStore()
            let summaryKey = SessionKey(projectKey: "proj", sessionID: "summ-sess")
            try await store.append([
                entry(["timestamp": .string("2024-01-01T00:00:00.000Z"), "customTitle": .string("first")]),
                entry(["timestamp": .string("2024-01-01T00:00:01.000Z")]),
            ], for: summaryKey)
            try await store.append([entry(["timestamp": .string("2024-01-01T00:00:02.000Z"), "customTitle": .string("second")])], for: summaryKey)
            try await store.append([entry(["timestamp": .string("2024-01-01T00:00:00.000Z")])], for: SessionKey(projectKey: "other", sessionID: "elsewhere"))
            let summaries = try await store.listSessionSummaries(projectKey: "proj") ?? []
            try check(summaries.map(\.sessionID) == ["summ-sess"], "listSessionSummaries is scoped to its project")
            let summary = summaries[0]
            try check(summary.mtime > 1_000_000_000_000, "summary mtimes are epoch milliseconds")
            if hasListSessions, let listed = try await store.listSessions(projectKey: "proj")?.first(where: { $0.sessionID == "summ-sess" }) {
                try check(summary.mtime >= listed.mtime, "summary mtime is not older than the listing mtime")
            }
            let refolded = ClaudeAgent.foldSessionSummary(summary, key: summaryKey, entries: [entry(["timestamp": .string("2024-01-01T00:00:03.000Z")])])
            try check(refolded.sessionID == "summ-sess" && refolded.mtime == summary.mtime, "stored summaries can be folded again")
            try await store.append([entry(["timestamp": .string("2024-01-01T00:00:09.000Z"), "customTitle": .string("subagent")])], for: SessionKey(projectKey: "proj", sessionID: "summ-sess", subpath: "subagents/agent-1"))
            let afterSub = try await store.listSessionSummaries(projectKey: "proj")?.first { $0.sessionID == "summ-sess" }
            try check(afterSub?.data == summary.data, "subagent appends do not change the main summary")
            try check(try await store.listSessionSummaries(projectKey: "never-appended-project") == [], "summaries of an empty project are empty")
            if hasDelete {
                try await store.delete(summaryKey)
                try check(try await store.listSessionSummaries(projectKey: "proj") == [], "delete removes the summary")
            }
        }

        if hasDelete {
            // 10. deleting a main session removes it (and unknown keys are fine).
            store = try await makeStore()
            try await store.delete(SessionKey(projectKey: "proj", sessionID: "never-written"))
            try await store.append([entry(["n": .number(1)])], for: key)
            try await store.delete(key)
            try check(try await store.load(key) == nil, "delete removes the session")

            // 11. deleting a main session cascades to its subpaths only.
            store = try await makeStore()
            let other = SessionKey(projectKey: "proj", sessionID: "sess2")
            let otherProject = SessionKey(projectKey: "other-proj", sessionID: "sess")
            for target in [key, sub1, sub2, other, otherProject] {
                try await store.append([entry(["n": .number(1)])], for: target)
            }
            try await store.delete(key)
            let sub1AfterDelete = try await store.load(sub1)
            let sub2AfterDelete = try await store.load(sub2)
            try check(sub1AfterDelete == nil && sub2AfterDelete == nil, "main delete cascades to subpaths")
            try check(try await store.load(other)?.count == 1, "delete keeps other sessions")
            try check(try await store.load(otherProject)?.count == 1, "delete keeps other projects")
            if hasListSubkeys {
                try check(try await store.listSubkeys(mainSubkeys) == [], "no subkeys remain after a main delete")
            }
            if hasListSessions {
                try check(!(try await store.listSessions(projectKey: "proj") ?? []).contains { $0.sessionID == "sess" }, "deleted sessions are not listed")
            }

            // 12. deleting a subpath removes only that subpath.
            store = try await makeStore()
            for target in [key, sub1, sub2] {
                try await store.append([entry(["n": .number(1)])], for: target)
            }
            try await store.delete(sub1)
            try check(try await store.load(sub1) == nil, "subpath delete removes that subpath")
            let siblingCount = try await store.load(sub2)?.count
            let mainCount = try await store.load(key)?.count
            try check(siblingCount == 1 && mainCount == 1, "subpath delete keeps siblings and main")
            if hasListSubkeys {
                try check(try await store.listSubkeys(mainSubkeys) == ["subagents/agent-2"], "subkeys reflect a subpath delete")
            }
        }

        if hasListSubkeys {
            // 13. listSubkeys returns only this session's subpaths.
            store = try await makeStore()
            try await store.append([entry(["n": .number(1)])], for: key)
            try await store.append([entry(["n": .number(1)])], for: sub1)
            try await store.append([entry(["n": .number(1)])], for: sub2)
            try await store.append([entry(["n": .number(1)])], for: SessionKey(projectKey: "proj", sessionID: "other-sess", subpath: "subagents/agent-x"))
            try check((try await store.listSubkeys(mainSubkeys) ?? []).sorted() == ["subagents/agent-1", "subagents/agent-2"], "listSubkeys is scoped to its session")

            // 14. sessions without subpaths list no subkeys.
            store = try await makeStore()
            try await store.append([entry(["n": .number(1)])], for: key)
            try check(try await store.listSubkeys(mainSubkeys) == [], "a session without subpaths has no subkeys")
            try check(try await store.listSubkeys(SessionListSubkeysKey(projectKey: "proj", sessionID: "never-appended")) == [], "an unknown session has no subkeys")
        }
    }
}
