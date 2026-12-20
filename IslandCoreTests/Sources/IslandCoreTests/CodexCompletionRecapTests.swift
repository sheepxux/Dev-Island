import Foundation
import XCTest
@testable import IslandCore

final class CodexCompletionRecapTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let root = "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA"
    private let parent = "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB"

    private func record(_ type: String, at offset: TimeInterval, _ payload: [String: Any]) -> Data {
        let formatter = ISO8601DateFormatter()
        return try! JSONSerialization.data(withJSONObject: [
            "type": type, "timestamp": formatter.string(from: now.addingTimeInterval(offset)), "payload": payload
        ])
    }
    private func parser(enabled: Bool = true, parentID: String? = nil) -> CodexSessionLogParser {
        var parser = CodexSessionLogParser(completionRecapsEnabledSince: enabled ? now : nil)
        var metadata: [String: Any] = ["id": root, "source": "cli", "cwd": "/workspace"]
        if let parentID { metadata["parent_thread_id"] = parentID }
        parser.consume(line: record("session_meta", at: 0, metadata), referenceDate: now)
        return parser
    }
    private func event(_ type: String, turn: String? = "one", at offset: TimeInterval,
                       text: String? = nil, error: Any? = nil) -> Data {
        var payload: [String: Any] = ["type": type]
        if let turn { payload["turn_id"] = turn }
        if let text { payload["last_agent_message"] = text }
        if let error { payload["error"] = error }
        return record("event_msg", at: offset, payload)
    }
    private func feed(_ parser: inout CodexSessionLogParser, _ data: Data) {
        parser.consume(line: data, referenceDate: now.addingTimeInterval(10))
    }

    func testExplicitOptInAndLiveStartAreRequired() {
        for enabled in [false, true] {
            var parser = parser(enabled: enabled)
            feed(&parser, event("task_complete", at: 2, text: "not restored"))
            XCTAssertNil(parser.observation?.completionRecap)
            feed(&parser, event("task_started", turn: "two", at: 3))
            feed(&parser, event("task_complete", turn: "two", at: 4, text: "final"))
            XCTAssertEqual(parser.observation?.completionRecap?.markdown, enabled ? "final" : nil)
        }
    }

    func testOldTurnBeforeOptInIsNeverRestored() {
        var parser = parser()
        feed(&parser, event("task_started", at: -2))
        feed(&parser, event("task_complete", at: 2, text: "old active turn"))
        XCTAssertNil(parser.observation?.completionRecap)
    }

    func testOnlyRootSuccessWithExplicitMatchingTurnProducesRecap() {
        var child = parser(parentID: parent)
        feed(&child, event("task_started", at: 1))
        feed(&child, event("task_complete", at: 2, text: "child body"))
        XCTAssertNil(child.observation?.completionRecap)
        var failed = parser()
        feed(&failed, event("task_started", at: 1))
        feed(&failed, event("task_complete", at: 2, text: "error body", error: ["message": "private"]))
        XCTAssertNil(failed.observation?.completionRecap)
        XCTAssertEqual(failed.observation?.task.status, .failed)
        for turn: String? in [nil, "other", "\u{0000}"] {
            var mismatched = parser()
            feed(&mismatched, event("task_started", at: 1))
            feed(&mismatched, event("task_complete", turn: turn, at: 2, text: "unbound body"))
            XCTAssertNil(mismatched.observation?.completionRecap)
        }
    }

    func testNextTurnAndFailureClearPreviousBody() {
        var parser = parser()
        feed(&parser, event("task_started", at: 1))
        feed(&parser, event("task_complete", at: 2, text: "first"))
        XCTAssertNotNil(parser.observation?.completionRecap)
        feed(&parser, event("task_started", turn: "two", at: 3))
        XCTAssertNil(parser.observation?.completionRecap)
        feed(&parser, event("turn_aborted", turn: "two", at: 4, text: "do not retain"))
        feed(&parser, event("task_complete", turn: "two", at: 5, text: "not success"))
        XCTAssertNil(parser.observation?.completionRecap)
    }

    func testTransferAndSkippedRecordsPreventBodyReplay() {
        var parser = parser()
        feed(&parser, event("task_started", at: 1))
        feed(&parser, event("task_complete", at: 2, text: "once"))
        XCTAssertNotNil(parser.observation?.completionRecap)
        parser.clearCompletionRecap()
        feed(&parser, event("task_complete", at: 3, text: "duplicate"))
        XCTAssertNil(parser.observation?.completionRecap)
        feed(&parser, event("task_started", turn: "two", at: 4))
        parser.resetAfterSkippedRecords()
        feed(&parser, event("task_complete", turn: "two", at: 5, text: "unknown gap"))
        XCTAssertNil(parser.observation?.completionRecap)
    }

    func testMissingBlankAndExpiredTextAreNotRetained() {
        for text: String? in [nil, " \n\t "] {
            var parser = parser()
            feed(&parser, event("task_started", at: 1))
            feed(&parser, event("task_complete", at: 2, text: text))
            XCTAssertNil(parser.observation?.completionRecap)
        }
        var parser = parser()
        feed(&parser, event("task_started", at: 1))
        parser.consume(line: event("task_complete", at: 2, text: "expired"),
                       referenceDate: now.addingTimeInterval(303))
        XCTAssertNil(parser.observation?.completionRecap)
    }

    func testTruncationPreservesExtendedGraphemeClusters() throws {
        let prefix = String(repeating: "a", count: 8_188)
        for cluster in ["👨‍👩‍👧‍👦", "e\u{0301}\u{0301}\u{0301}", "🇨🇳"] {
            let recap = try XCTUnwrap(CodexCompletionRecap(taskIdentity: .init(source: "codex", id: root),
                turnID: "one", markdown: prefix + cluster + "tail", completedAt: now))
            XCTAssertEqual(recap.markdown, prefix)
            XCTAssertTrue(recap.isTruncated)
        }
    }

    func testTerminalControlsAreRemovedWithoutSplittingEmojiFormatting() throws {
        let family = "👨‍👩‍👧‍👦"
        let recap = try XCTUnwrap(CodexCompletionRecap(taskIdentity: .init(source: "codex", id: root),
            turnID: "one", markdown: "\u{0000}\u{001B}" + family + "\u{007F}\u{009B}\n\tend", completedAt: now))
        XCTAssertEqual(recap.markdown, family + "\n\tend")
        XCTAssertFalse(recap.isTruncated)
    }

    func testUnicodeBoundAndNoTaskSerialization() throws {
        let text = String(repeating: "中😀", count: 2_000)
        let recap = try XCTUnwrap(CodexCompletionRecap(taskIdentity: .init(source: "codex", id: root),
            turnID: "one", markdown: text, completedAt: now))
        XCTAssertLessThanOrEqual(recap.markdown.utf8.count, 8_192)
        XCTAssertTrue(recap.isTruncated)
        XCTAssertFalse(recap.markdown.contains("\u{fffd}"))
        XCTAssertEqual(recap.expiresAt, now.addingTimeInterval(300))
        var parser = parser()
        feed(&parser, event("task_started", at: 1))
        feed(&parser, event("task_complete", at: 2, text: "UNIQUE_FINAL_BODY"))
        let task = try XCTUnwrap(parser.observation?.task)
        let serialized = String(decoding: try JSONEncoder().encode(task), as: UTF8.self)
        XCTAssertFalse(serialized.contains("UNIQUE_FINAL_BODY"))
        XCTAssertFalse(serialized.contains("completionRecap"))
    }
}

@MainActor
final class CodexCompletionRecapStoreTests: XCTestCase {
    private func observation(at date: Date, turn: String = "one", status: TaskStatus = .completed,
                             parent: TaskIdentity? = nil, text: String? = "final") -> CodexSessionObservation {
        let task = AgentTask(id: "root", source: "codex", title: "Workspace", status: status,
                             createdAt: date.addingTimeInterval(-1), updatedAt: date, taskURL: "",
                             parentIdentity: parent)
        return CodexSessionObservation(task: task, turnID: turn,
            completionRecap: text.flatMap { CodexCompletionRecap(taskIdentity: task.identity,
                turnID: turn, markdown: $0, completedAt: date) })
    }

    func testDefaultOffInitialRestoreAndOptInBoundaries() async {
        let store = TaskStore.mock(tasks: [])
        let sample = observation(at: .now.addingTimeInterval(-1))
        await store.applyCodexSessionObservations([sample])
        XCTAssertFalse(store.codexCompletionRecapsEnabled)
        XCTAssertTrue(store.codexCompletionRecaps.isEmpty)
        store.setCodexCompletionRecapsEnabled(true)
        await store.applyCodexSessionObservations([sample], isInitialSnapshot: true)
        XCTAssertTrue(store.codexCompletionRecaps.isEmpty)
        await store.applyCodexSessionObservations([sample], restoringBefore: .now)
        XCTAssertTrue(store.codexCompletionRecaps.isEmpty)
        await store.applyCodexSessionObservations([sample])
        XCTAssertEqual(store.codexCompletionRecaps[sample.task.identity]?.markdown, "final")
        store.setCodexCompletionRecapsEnabled(false)
        XCTAssertTrue(store.codexCompletionRecaps.isEmpty)
        _ = await store.shutdown()
    }

    func testNextTurnMonitoringOffAndExpiryClearContent() async {
        let store = TaskStore.mock(tasks: [])
        store.setCodexCompletionRecapsEnabled(true)
        let date = Date.now.addingTimeInterval(-1)
        let sample = observation(at: date)
        await store.applyCodexSessionObservations([sample])
        XCTAssertEqual(store.codexCompletionRecaps.count, 1)
        await store.applyCodexSessionObservations([
            observation(at: .now, turn: "two", status: .running, text: nil)])
        XCTAssertTrue(store.codexCompletionRecaps.isEmpty)
        await store.applyCodexSessionObservations([observation(at: .now, turn: "two")])
        XCTAssertEqual(store.codexCompletionRecaps.count, 1)
        store.refreshCodexCompletionRecaps(now: .now.addingTimeInterval(301))
        XCTAssertTrue(store.codexCompletionRecaps.isEmpty)
        await store.applyCodexSessionObservations([observation(at: .now, turn: "three")])
        XCTAssertEqual(store.codexCompletionRecaps.count, 1)
        store.setCodexSessionMonitoringEnabled(false)
        XCTAssertTrue(store.codexCompletionRecaps.isEmpty)
        _ = await store.shutdown()
    }

    func testChildAndFailureNeverReceiveRecap() async {
        let store = TaskStore.mock(tasks: [])
        store.setCodexCompletionRecapsEnabled(true)
        await store.applyCodexSessionObservations([
            observation(at: .now, parent: .init(source: "codex", id: "parent"))])
        XCTAssertTrue(store.codexCompletionRecaps.isEmpty)
        await store.applyCodexSessionObservations([observation(at: .now, status: .failed)])
        XCTAssertTrue(store.codexCompletionRecaps.isEmpty)
        _ = await store.shutdown()
    }

    func testRecapIsSeparateFromTransitionAndTaskHistoryProjection() async {
        let store = TaskStore.mock(tasks: [])
        store.setCodexCompletionRecapsEnabled(true)
        var serializedTransitions: [String] = []
        store.onTaskTransition = { transition in
            if let data = try? JSONEncoder().encode(transition.task) {
                serializedTransitions.append(String(decoding: data, as: UTF8.self))
            }
        }
        await store.applyCodexSessionObservations([
            observation(at: .now.addingTimeInterval(-1), status: .running, text: nil)])
        await store.applyCodexSessionObservations([observation(at: .now, text: "UNIQUE_FINAL_BODY")])
        XCTAssertEqual(store.codexCompletionRecaps.count, 1)
        XCTAssertFalse(serializedTransitions.joined().contains("UNIQUE_FINAL_BODY"))
        _ = await store.shutdown()
        XCTAssertTrue(store.codexCompletionRecaps.isEmpty)
    }
}

final class CodexCompletionRecapMonitorTests: XCTestCase {
    func testMonitorTransfersFinalBodyOnceAndNeverReplaysUnchangedFile() async throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("CodexRecap-\(UUID())")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let root = temporary.appendingPathComponent("sessions")
        let folder = root.appendingPathComponent("2026/10/05")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let date = Date(timeIntervalSince1970: 1_791_158_400)
        let formatter = ISO8601DateFormatter()
        func line(_ type: String, _ payload: [String: Any], at date: Date) throws -> Data {
            var bytes = try JSONSerialization.data(withJSONObject: [
                "type": type, "timestamp": formatter.string(from: date), "payload": payload])
            bytes.append(10)
            return bytes
        }
        var bytes = try line("session_meta", ["id": "root", "source": "cli"], at: date)
        bytes += try line("event_msg", ["type": "task_started", "turn_id": "turn"], at: date)
        let file = folder.appendingPathComponent("rollout-recap.jsonl")
        try bytes.write(to: file)
        let monitor = CodexSessionLogMonitor(root: root, completionRecapsEnabledSince: date)
        _ = await monitor.poll(now: date)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: line("event_msg", ["type": "task_complete", "turn_id": "turn",
            "last_agent_message": "Only one transfer"], at: date.addingTimeInterval(1)))
        try handle.close()
        let first = await monitor.poll(now: date.addingTimeInterval(1))
        XCTAssertEqual(first.first?.completionRecap?.markdown, "Only one transfer")
        let second = await monitor.poll(now: date.addingTimeInterval(2))
        XCTAssertEqual(second.first?.task.status, .completed)
        XCTAssertNil(second.first?.completionRecap)
    }
}
