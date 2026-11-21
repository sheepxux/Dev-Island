import Foundation
import XCTest
@testable import IslandCore

/// The session log reader keeps the step the running turn is on, and only
/// while that turn runs: a step never outlives its turn, never comes from
/// another turn, and never exists while the switch is off.
final class CodexSessionToolActivityParserTests: XCTestCase {
    private let baseDate = Date(timeIntervalSince1970: 1_788_696_000)

    private func line(_ type: String, at offset: TimeInterval, _ payload: [String: Any]) -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return try! JSONSerialization.data(withJSONObject: [
            "type": type, "timestamp": formatter.string(from: baseDate.addingTimeInterval(offset)), "payload": payload,
        ])
    }

    private var metadata: Data {
        line("session_meta", at: 0, ["id": "session-1", "cwd": "/Users/someone/Example", "source": "cli"])
    }

    private func event(_ type: String, turn: String = "turn-1", at offset: TimeInterval, _ extra: [String: Any] = [:]) -> Data {
        var payload = extra
        payload["type"] = type
        payload["turn_id"] = turn
        return line("event_msg", at: offset, payload)
    }

    private func shell(_ command: String, call: String, turn: String = "turn-1", at offset: TimeInterval) -> Data {
        let arguments = String(decoding: try! JSONSerialization.data(withJSONObject: ["cmd": command]), as: UTF8.self)
        return line("response_item", at: offset, ["type": "function_call", "name": "exec_command",
            "call_id": call, "arguments": arguments,
            "internal_chat_message_metadata_passthrough": ["turn_id": turn]])
    }

    private func output(call: String, _ text: String = "Wall time: 1.0 seconds\nok", at offset: TimeInterval) -> Data {
        line("response_item", at: offset, ["type": "function_call_output", "call_id": call, "output": text])
    }

    private func read(_ name: String, turn: String = "turn-1", at offset: TimeInterval) -> Data {
        event("item_completed", turn: turn, at: offset, ["item": ["type": "CommandExecution", "status": "completed",
            "command": ["/bin/zsh", "-lc", "cat \(name)"], "aggregated_output": "CONTENTS",
            "parsed_cmd": [["type": "read", "cmd": "cat", "name": name, "path": name]]]])
    }

    func testAShellCallIsTheStepFromItsCallUntilTheNextStep() throws {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata)
        parser.consume(line: event("task_started", at: 1))
        XCTAssertNil(parser.observation?.task.currentActivity)

        parser.consume(line: shell("printf beta > beta.txt", call: "call-1", at: 2))
        var step = try XCTUnwrap(parser.observation?.task.currentActivity)
        XCTAssertEqual(step.tool, "Bash")
        XCTAssertEqual(step.subject, "printf beta > beta.txt")
        XCTAssertEqual(step.stage, .started)
        XCTAssertEqual(parser.observation?.task.updatedAt, baseDate.addingTimeInterval(2), "a step is activity")

        parser.consume(line: output(call: "call-1", "Wall time: 143.2 seconds\naborted by user", at: 3))
        step = try XCTUnwrap(parser.observation?.task.currentActivity)
        XCTAssertEqual(step.stage, .finished)
        XCTAssertEqual(step.detail, "interrupted")

        parser.consume(line: read("Package.swift", at: 4))
        step = try XCTUnwrap(parser.observation?.task.currentActivity)
        XCTAssertEqual(step.tool, "Read")
        XCTAssertEqual(step.subject, "Package.swift")
        XCTAssertEqual(parser.observation?.task.status, .running)
    }

    func testAStepEndsWithItsTurn() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata)
        parser.consume(line: event("task_started", at: 1))
        parser.consume(line: shell("swift build", call: "call-1", at: 2))
        XCTAssertNotNil(parser.observation?.task.currentActivity)
        parser.consume(line: event("task_complete", at: 3))
        XCTAssertEqual(parser.observation?.task.status, .completed)
        XCTAssertNil(parser.observation?.task.currentActivity, "a finished turn shows no step")

        parser.consume(line: event("task_started", turn: "turn-2", at: 4))
        XCTAssertEqual(parser.observation?.task.status, .running)
        XCTAssertNil(parser.observation?.task.currentActivity, "the previous turn's step does not come back")
        parser.consume(line: output(call: "call-1", at: 5))
        XCTAssertNil(parser.observation?.task.currentActivity, "a late result of an old call is not a step")
    }

    func testARefusedCallStopsBeingTheStep() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata)
        parser.consume(line: event("task_started", at: 1))
        parser.consume(line: shell("rm -rf build", call: "call-1", at: 2))
        XCTAssertEqual(parser.observation?.task.currentActivity?.subject, "rm -rf build")
        parser.consume(line: output(call: "call-1",
            #"exec_command failed for `/bin/zsh -lc "rm -rf build"`: CreateProcess { message: "Rejected(\"Denied in Dev Island.\")" }"#,
            at: 3))
        XCTAssertNil(parser.observation?.task.currentActivity, "the refused call never ran")
        XCTAssertEqual(parser.observation?.task.status, .running, "the turn goes on")

        parser.consume(line: read("a.swift", at: 4))
        XCTAssertNotNil(parser.observation?.task.currentActivity)
        parser.consume(line: event("item_completed", at: 5, ["item": ["type": "CommandExecution",
            "status": "declined", "command": ["rm", "-rf", "x"], "parsed_cmd": [["type": "unknown", "cmd": "rm"]]]]))
        XCTAssertNil(parser.observation?.task.currentActivity, "a declined desktop step never ran either")
    }

    func testANewTurnWithoutAnEndRecordDropsTheOldStep() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata)
        parser.consume(line: event("task_started", at: 1))
        parser.consume(line: shell("swift build", call: "call-1", at: 2))
        XCTAssertNotNil(parser.observation?.task.currentActivity)
        parser.consume(line: event("task_started", turn: "turn-2", at: 3))
        XCTAssertEqual(parser.observation?.task.status, .running)
        XCTAssertNil(parser.observation?.task.currentActivity, "a killed turn's step does not carry over")
        parser.consume(line: output(call: "call-1", at: 4))
        XCTAssertNil(parser.observation?.task.currentActivity, "nor does its late result")
    }

    func testAnInterruptedOrFailedTurnDropsItsStep() {
        for terminal in ["turn_aborted", "task_failed"] {
            var parser = CodexSessionLogParser()
            parser.consume(line: metadata)
            parser.consume(line: event("task_started", at: 1))
            parser.consume(line: read("a.swift", at: 2))
            XCTAssertNotNil(parser.observation?.task.currentActivity, terminal)
            parser.consume(line: event(terminal, at: 3))
            XCTAssertNil(parser.observation?.task.currentActivity, terminal)
        }
    }

    func testAnotherTurnsCallIsNotThisTurnsStep() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata)
        parser.consume(line: event("task_started", turn: "turn-2", at: 1))
        parser.consume(line: shell("rm -rf build", call: "call-old", turn: "turn-1", at: 2))
        XCTAssertNil(parser.observation?.task.currentActivity)
        parser.consume(line: read("old.swift", turn: "turn-1", at: 3))
        XCTAssertNil(parser.observation?.task.currentActivity)
    }

    func testNoStepBeforeATurnRuns() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata)
        parser.consume(line: shell("ls", call: "call-1", at: 1))
        XCTAssertNil(parser.observation, "a call alone does not make a session run")
    }

    func testSwitchedOffTheReaderKeepsNoStep() {
        var off = CodexSessionLogParser(toolActivityEnabled: false)
        off.consume(line: metadata)
        off.consume(line: event("task_started", at: 1))
        off.consume(line: shell("swift build", call: "call-1", at: 2))
        off.consume(line: read("a.swift", at: 3))
        XCTAssertEqual(off.observation?.task.status, .running)
        XCTAssertNil(off.observation?.task.currentActivity)

        var on = CodexSessionLogParser()
        on.consume(line: metadata)
        on.consume(line: event("task_started", at: 1))
        on.consume(line: shell("swift build", call: "call-1", at: 2))
        XCTAssertNotNil(on.observation?.task.currentActivity)
        on.applyToolActivity(enabled: false)
        XCTAssertNil(on.observation?.task.currentActivity, "switching off drops the shown step at once")
        on.consume(line: read("a.swift", at: 3))
        XCTAssertNil(on.observation?.task.currentActivity)
        on.applyToolActivity(enabled: true)
        XCTAssertNil(on.observation?.task.currentActivity, "back on, only the next step shows")
        on.consume(line: read("b.swift", at: 4))
        XCTAssertEqual(on.observation?.task.currentActivity?.subject, "b.swift")
    }

    func testASecretInTheCommandIsMaskedInTheObservation() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata)
        parser.consume(line: event("task_started", at: 1))
        parser.consume(line: shell("curl -H 'Authorization: Bearer abc.def' https://example.com", call: "c", at: 2))
        XCTAssertEqual(parser.observation?.task.currentActivity?.subject,
                       "curl -H 'Authorization: Bearer •••' https://example.com")
    }

    func testAStepIsNeverEncodedForHistory() throws {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata)
        parser.consume(line: event("task_started", at: 1))
        parser.consume(line: shell("swift build --product SecretProduct", call: "c", at: 2))
        let task = try XCTUnwrap(parser.observation?.task)
        XCTAssertNotNil(task.currentActivity)
        let encoded = String(decoding: try JSONEncoder().encode(task), as: UTF8.self)
        XCTAssertFalse(encoded.contains("SecretProduct"))
    }
}

/// The switch, end to end through the real monitor and the store.
@MainActor
final class CodexToolActivityStoreTests: XCTestCase {
    private var recentBase: Date {
        Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down) - 90)
    }

    private func shellCall(_ fixture: CodexChecklistConfigurationFile, at offset: TimeInterval) throws -> Data {
        let arguments = String(decoding: try JSONSerialization.data(withJSONObject: ["cmd": "swift test --filter Card"]),
                               as: UTF8.self)
        return try fixture.record("response_item", at: offset, ["type": "function_call", "name": "exec_command",
            "call_id": "call-1", "turn_id": "turn-1", "arguments": arguments])
    }

    func testTheStepReachesTheRowAndSwitchingOffDropsItAtOnce() async throws {
        let fixture = try CodexChecklistConfigurationFile(base: recentBase)
        defer { fixture.remove() }
        try fixture.appendStart()
        try fixture.append(shellCall(fixture, at: 2))
        let store = TaskStore.codexSessionMonitorFixture()
        let monitor = CodexSessionLogMonitor(root: fixture.root)
        _ = await store.pollCodexSessionMonitorForTesting(monitor, now: fixture.date(3),
            isInitialSnapshot: true, restoringBefore: fixture.date(0))
        let step = try XCTUnwrap(store.tasks.first?.currentActivity)
        XCTAssertEqual(step.tool, "Bash")
        XCTAssertEqual(step.subject, "swift test --filter Card")
        XCTAssertTrue(store.codexToolActivityEnabled)

        store.setCodexToolActivityEnabled(false)
        XCTAssertFalse(store.codexToolActivityEnabled)
        XCTAssertNil(store.tasks.first?.currentActivity, "off drops the shown step without waiting for the reader")
        XCTAssertEqual(store.tasks.first?.status, .running, "the session itself stays")

        try fixture.append(fixture.record("event_msg", at: 4, ["type": "item_completed", "turn_id": "turn-1",
            "item": ["type": "CommandExecution", "status": "completed", "command": ["ls"],
                     "parsed_cmd": [["type": "unknown", "cmd": "ls"]]]]))
        _ = await store.pollCodexSessionMonitorForTesting(monitor, now: fixture.date(5), restoringBefore: fixture.date(0))
        XCTAssertNil(store.tasks.first?.currentActivity, "and the reader keeps no new step while off")

        store.setCodexToolActivityEnabled(true)
        try fixture.append(fixture.record("event_msg", at: 6, ["type": "item_completed", "turn_id": "turn-1",
            "item": ["type": "CommandExecution", "status": "completed", "command": ["pwd"],
                     "parsed_cmd": [["type": "unknown", "cmd": "pwd"]]]]))
        _ = await store.pollCodexSessionMonitorForTesting(monitor, now: fixture.date(7), restoringBefore: fixture.date(0))
        XCTAssertEqual(store.tasks.first?.currentActivity?.subject, "pwd", "back on, the next step shows")
        _ = await store.shutdown()
    }

    /// Codex names its calls only in its session log. When the island
    /// answers the request that call waits on, an allowed call goes on
    /// showing (it runs next) and a refused one does not.
    func testAnAllowedCallKeepsShowingAndARefusedOneDoesNot() async throws {
        for allow in [true, false] {
            let fixture = try CodexChecklistConfigurationFile(base: recentBase)
            defer { fixture.remove() }
            try fixture.appendStart()
            try fixture.append(shellCall(fixture, at: 2))
            let store = TaskStore.codexSessionMonitorFixture(localHooksEnabled: true)
            let monitor = CodexSessionLogMonitor(root: fixture.root)
            _ = await store.pollCodexSessionMonitorForTesting(monitor, now: fixture.date(3),
                isInitialSnapshot: true, restoringBefore: fixture.date(0))
            XCTAssertEqual(store.tasks.first?.currentActivity?.stage, .started)
            // As in production: the PermissionRequest Hook's own Waiting
            // event lands first. It is newer than the log and names no call,
            // so the row the decision restores starts without a step.
            await store.ingestLocalAgentEvent(source: "codex", event: .init(sessionId: "configuration-session",
                action: .waiting(phase: "Approval", message: nil)))
            XCTAssertEqual(store.tasks.first?.status, .waiting)
            XCTAssertNil(store.tasks.first?.currentActivity, "the Hook's waiting row names no call")
            let request = AgentActionRequest(source: "codex", sessionId: "configuration-session",
                                             kind: .permission, title: "Approve Bash", message: "swift test")
            let pending = Task { await store.awaitActionResponse(for: request) }
            for _ in 0..<200 where !store.pendingActionRequests.contains(where: { $0.id == request.id }) {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            XCTAssertTrue(store.respond(to: request.id, decision: allow ? .allow : .deny))
            _ = await pending.value
            let row = try XCTUnwrap(store.tasks.first { $0.id == "configuration-session" })
            XCTAssertEqual(row.status, .running)
            if allow {
                XCTAssertEqual(row.currentActivity?.subject, "swift test --filter Card", "the allowed call runs now")
                store.setCodexToolActivityEnabled(false)
                XCTAssertNil(store.tasks.first { $0.id == "configuration-session" }?.currentActivity,
                             "switching off reaches a step a decision restored too")
            } else {
                XCTAssertNil(row.currentActivity, "the refused call is not in flight")
            }
            _ = await store.shutdown()
        }
    }

    /// The copy an allowed decision leaves on the row lives only as long as
    /// the log still shows that very call in flight.
    func testAnAllowedCallsCopyNeverOutlivesTheLogItCameFrom() async throws {
        for ending in ["finished", "monitoring off"] {
            let fixture = try CodexChecklistConfigurationFile(base: recentBase)
            defer { fixture.remove() }
            try fixture.appendStart()
            try fixture.append(shellCall(fixture, at: 2))
            let store = TaskStore.codexSessionMonitorFixture(localHooksEnabled: true)
            let monitor = CodexSessionLogMonitor(root: fixture.root)
            _ = await store.pollCodexSessionMonitorForTesting(monitor, now: fixture.date(3),
                isInitialSnapshot: true, restoringBefore: fixture.date(0))
            await store.ingestLocalAgentEvent(source: "codex", event: .init(sessionId: "configuration-session",
                action: .waiting(phase: "Approval", message: nil)))
            XCTAssertNil(store.tasks.first?.currentActivity)
            let request = AgentActionRequest(source: "codex", sessionId: "configuration-session",
                                             kind: .permission, title: "Approve Bash", message: "swift test")
            let pending = Task { await store.awaitActionResponse(for: request) }
            for _ in 0..<200 where !store.pendingActionRequests.contains(where: { $0.id == request.id }) {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            XCTAssertTrue(store.respond(to: request.id, decision: .allow))
            _ = await pending.value
            XCTAssertEqual(store.tasks.first?.currentActivity?.stage, .started, ending)

            if ending == "finished" {
                // The result is older than the decision, so the decision row
                // still leads; it must not go on naming a call that is over.
                try fixture.append(fixture.record("response_item", at: 4, ["type": "function_call_output",
                    "call_id": "call-1", "turn_id": "turn-1", "output": "Wall time: 1.0 seconds\nOutput:\nok"]))
                _ = await store.pollCodexSessionMonitorForTesting(monitor, now: fixture.date(5),
                    restoringBefore: fixture.date(0))
                XCTAssertNotEqual(store.tasks.first?.currentActivity?.stage, .started, ending)
            } else {
                store.setCodexSessionMonitoringEnabled(false)
                XCTAssertNil(store.tasks.first { $0.id == "configuration-session" }?.currentActivity,
                             "the copy came from the log that is no longer read")
            }
            _ = await store.shutdown()
        }
    }

    func testAPassReadBeforeSwitchingOffCannotBringAStepBack() async throws {
        let fixture = try CodexChecklistConfigurationFile(base: recentBase)
        defer { fixture.remove() }
        try fixture.appendStart()
        try fixture.append(shellCall(fixture, at: 2))
        let store = TaskStore.codexSessionMonitorFixture()
        let monitor = CodexSessionLogMonitor(root: fixture.root)
        _ = await store.pollCodexSessionMonitorForTesting(monitor, now: fixture.date(3),
            isInitialSnapshot: true, restoringBefore: fixture.date(0), beforePublication: {
                store.setCodexToolActivityEnabled(false)
            })
        XCTAssertNil(store.tasks.first?.currentActivity)
        XCTAssertEqual(store.tasks.first?.status, .running)
        _ = await store.shutdown()
    }
}
