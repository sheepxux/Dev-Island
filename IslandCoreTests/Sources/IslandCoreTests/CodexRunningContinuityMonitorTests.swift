import Foundation
import XCTest
@testable import IslandCore

final class CodexRunningContinuityMonitorTests: XCTestCase {
    private let now = CodexRunningFixture.now
    private let key = CodexRunningFixture.key()

    func testFreshCompleteSourceKeepsExactTurnAtThirtyOneMinutesAndTwoHours() async throws {
        let fixture = try CodexRunningLogFixture()
        defer { fixture.remove() }
        let monitor = CodexSessionLogMonitor(root: fixture.root)
        let first = await monitor.poll(now: now)
        XCTAssertEqual(first.count, 1)
        let ages: [TimeInterval] = [31 * 60, 2 * 60 * 60]
        for age in ages {
            let retained = await monitor.poll(now: now.addingTimeInterval(age), desktopRunningTurns: [key])
            XCTAssertEqual(retained, first, "Only visibility changes, never source time, phase, or task identity")
            let admitted = await monitor.continuousRunningTurns
            let candidates = await monitor.continuousRunningCandidates
            XCTAssertEqual(admitted, [key])
            XCTAssertEqual(candidates, [.init(turn: key, updatedAt: now)])
        }
    }

    func testMissingOrDifferentTurnProofPreservesOrdinaryThirtyMinuteExpiry() async throws {
        let fixture = try CodexRunningLogFixture()
        defer { fixture.remove() }
        let monitor = CodexSessionLogMonitor(root: fixture.root)
        _ = await monitor.poll(now: now)
        let proofs: [Set<CodexDesktopRunningTurn>] = [[], [CodexRunningFixture.key(turn: "other")], [CodexRunningFixture.key(id: CodexRunningFixture.secondID)]]
        for proof in proofs {
            let expired = await monitor.poll(now: now.addingTimeInterval(31 * 60), desktopRunningTurns: proof)
            XCTAssertTrue(expired.isEmpty)
            let admitted = await monitor.continuousRunningTurns
            XCTAssertTrue(admitted.isEmpty)
        }
    }

    func testColdOldSourceCannotEnrollEvenWithMatchingProof() async throws {
        let fixture = try CodexRunningLogFixture()
        defer { fixture.remove() }
        let monitor = CodexSessionLogMonitor(root: fixture.root)
        let old = await monitor.poll(now: now.addingTimeInterval(31 * 60), desktopRunningTurns: [key])
        XCTAssertTrue(old.isEmpty)
        let candidates = await monitor.continuousRunningCandidates
        XCTAssertTrue(candidates.isEmpty)
    }

    func testChildAndInvalidConversationNeverEnroll() async throws {
        for (id, extra) in [(CodexRunningFixture.rootID, ["parent_thread_id": CodexRunningFixture.secondID]), ("invalid-id", [:])] {
            let fixture = try CodexRunningLogFixture(id: id, metadataExtra: extra)
            defer { fixture.remove() }
            let monitor = CodexSessionLogMonitor(root: fixture.root)
            _ = await monitor.poll(now: now)
            let expired = await monitor.poll(now: now.addingTimeInterval(31 * 60), desktopRunningTurns: [CodexRunningFixture.key(id: id)])
            XCTAssertTrue(expired.isEmpty)
            let candidates = await monitor.continuousRunningCandidates
            XCTAssertTrue(candidates.isEmpty)
        }
    }

    func testDeletedAndArchivedSourceCannotLeaveContinuousTask() async throws {
        for archive in [false, true] {
            let fixture = try CodexRunningLogFixture()
            defer { fixture.remove() }
            let monitor = CodexSessionLogMonitor(root: fixture.root)
            _ = await monitor.poll(now: now)
            if archive {
                try FileManager.default.moveItem(at: fixture.file, to: fixture.base.appendingPathComponent("archived.jsonl"))
            } else { try FileManager.default.removeItem(at: fixture.file) }
            let missing = await monitor.poll(now: now.addingTimeInterval(31 * 60), forceDiscovery: true, desktopRunningTurns: [key])
            XCTAssertTrue(missing.isEmpty)
            let candidates = await monitor.continuousRunningCandidates
            let admitted = await monitor.continuousRunningTurns
            XCTAssertTrue(candidates.isEmpty)
            XCTAssertTrue(admitted.isEmpty)
        }
    }

    func testSameIdentityAndTurnCannotInheritEnrollmentAfterReplacementOrTruncation() async throws {
        for atomic in [true, false] {
            let fixture = try CodexRunningLogFixture()
            defer { fixture.remove() }
            try fixture.append(Data((String(repeating: " ", count: 1_024) + "\n").utf8))
            let monitor = CodexSessionLogMonitor(root: fixture.root)
            _ = await monitor.poll(now: now)
            let original = try fixture.initialBytes()
            if atomic {
                try original.write(to: fixture.file, options: .atomic)
            } else {
                let handle = try FileHandle(forWritingTo: fixture.file)
                try handle.truncate(atOffset: 0)
                try handle.write(contentsOf: original)
                try handle.close()
            }
            let replaced = await monitor.poll(now: now.addingTimeInterval(31 * 60), forceDiscovery: true, desktopRunningTurns: [key])
            XCTAssertTrue(replaced.isEmpty, "Same task/turn strings must not transfer file provenance")
            let candidates = await monitor.continuousRunningCandidates
            XCTAssertTrue(candidates.isEmpty)
        }
    }

    func testPartialTurnBoundaryWithdrawsExtensionButPreservesSameFileCandidate() async throws {
        let fixture = try CodexRunningLogFixture()
        defer { fixture.remove() }
        let monitor = CodexSessionLogMonitor(root: fixture.root)
        _ = await monitor.poll(now: now)
        let terminal = try fixture.event("task_complete", at: 31 * 60)
        try fixture.append(terminal.prefix(20))
        let partial = await monitor.poll(now: now.addingTimeInterval(31 * 60), desktopRunningTurns: [key])
        XCTAssertTrue(partial.isEmpty)
        let candidates = await monitor.continuousRunningCandidates
        let admitted = await monitor.continuousRunningTurns
        XCTAssertEqual(candidates, [.init(turn: key, updatedAt: now)])
        XCTAssertTrue(admitted.isEmpty)
        try fixture.append(terminal.dropFirst(20))
        let complete = await monitor.poll(now: now.addingTimeInterval(31 * 60 + 1), desktopRunningTurns: [key])
        XCTAssertEqual(complete.first?.task.status, .completed)
        let endedCandidates = await monitor.continuousRunningCandidates
        XCTAssertTrue(endedCandidates.isEmpty)
    }

    func testCompleteSameTurnTailCanResumeAfterTemporaryPartialVeto() async throws {
        let fixture = try CodexRunningLogFixture()
        defer { fixture.remove() }
        let monitor = CodexSessionLogMonitor(root: fixture.root)
        let first = await monitor.poll(now: now)
        let passive = try fixture.event("token_count", at: 31 * 60)
        try fixture.append(passive.prefix(10))
        let partial = await monitor.poll(now: now.addingTimeInterval(31 * 60), desktopRunningTurns: [key])
        XCTAssertTrue(partial.isEmpty)
        try fixture.append(passive.dropFirst(10))
        let restored = await monitor.poll(now: now.addingTimeInterval(31 * 60 + 1), desktopRunningTurns: [key])
        XCTAssertEqual(restored, first)
    }

    func testNewTurnDoesNotInheritOldNativeProof() async throws {
        let fixture = try CodexRunningLogFixture()
        defer { fixture.remove() }
        let monitor = CodexSessionLogMonitor(root: fixture.root)
        _ = await monitor.poll(now: now)
        try fixture.append(fixture.event("task_started", at: 31 * 60, turn: "turn-2"))
        let current = await monitor.poll(now: now.addingTimeInterval(31 * 60), desktopRunningTurns: [key])
        XCTAssertEqual(current.first?.turnID, "turn-2")
        let admitted = await monitor.continuousRunningTurns
        XCTAssertTrue(admitted.isEmpty)
        let expired = await monitor.poll(now: now.addingTimeInterval(62 * 60), desktopRunningTurns: [key])
        XCTAssertTrue(expired.isEmpty)
    }

    func testGlobalReadBudgetVetoesExtensionOfOtherwiseCompleteOldSource() async throws {
        let fixture = try CodexRunningLogFixture()
        defer { fixture.remove() }
        var limits = CodexSessionLogMonitor.Limits()
        limits.pollBytes = 2_048
        limits.tailBytes = 16_384
        let monitor = CodexSessionLogMonitor(root: fixture.root, limits: limits)
        _ = await monitor.poll(now: now)
        let busy = fixture.file.deletingLastPathComponent().appendingPathComponent("rollout-busy.jsonl")
        var burst = try fixture.initialBytes(id: CodexRunningFixture.secondID)
        for _ in 0..<40 { burst += try fixture.line("event_msg", ["type": "token_count", "padding": String(repeating: "x", count: 100)], at: 1) }
        try burst.write(to: busy)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(31 * 60)], ofItemAtPath: busy.path)
        let deferred = await monitor.poll(now: now.addingTimeInterval(31 * 60), forceDiscovery: true, desktopRunningTurns: [key])
        let hasDeferred = await monitor.hasDeferredReads
        XCTAssertTrue(hasDeferred)
        XCTAssertFalse(deferred.contains { $0.task.id == CodexRunningFixture.rootID })
        let admitted = await monitor.continuousRunningTurns
        XCTAssertTrue(admitted.isEmpty)
    }

    func testSkippedOversizedRecordNeedsNewCompleteActivityBeforeEnrollment() async throws {
        let fixture = try CodexRunningLogFixture()
        defer { fixture.remove() }
        var limits = CodexSessionLogMonitor.Limits()
        limits.lineBytes = 512
        let monitor = CodexSessionLogMonitor(root: fixture.root, limits: limits)
        _ = await monitor.poll(now: now)
        try fixture.append(Data((String(repeating: "x", count: 600) + "\n").utf8))
        _ = await monitor.poll(now: now.addingTimeInterval(60), desktopRunningTurns: [key])
        let expired = await monitor.poll(now: now.addingTimeInterval(31 * 60), desktopRunningTurns: [key])
        XCTAssertTrue(expired.isEmpty, "A still-fresh cached observation cannot reenroll across unread lifecycle bytes")
        try fixture.append(fixture.event("task_started", at: 31 * 60, turn: "turn-2"))
        _ = await monitor.poll(now: now.addingTimeInterval(31 * 60))
        let renewed = await monitor.poll(now: now.addingTimeInterval(62 * 60), desktopRunningTurns: [CodexRunningFixture.key(turn: "turn-2")])
        XCTAssertEqual(renewed.first?.turnID, "turn-2")
    }

    func testNewerDuplicateTerminalCannotExposeOlderEnrolledRunningFile() async throws {
        let fixture = try CodexRunningLogFixture()
        defer { fixture.remove() }
        let monitor = CodexSessionLogMonitor(root: fixture.root)
        _ = await monitor.poll(now: now)
        let newer = fixture.file.deletingLastPathComponent().appendingPathComponent("rollout-newer.jsonl")
        var bytes = try fixture.line("session_meta", ["id": CodexRunningFixture.rootID, "source": "cli"], at: 0)
        bytes += try fixture.event("task_complete", at: 60)
        try bytes.write(to: newer)
        let expired = await monitor.poll(now: now.addingTimeInterval(3 * 60 * 60), forceDiscovery: true, desktopRunningTurns: [key])
        XCTAssertTrue(expired.isEmpty, "The newer expired terminal still retires old running provenance")
        let admitted = await monitor.continuousRunningTurns
        let candidates = await monitor.continuousRunningCandidates
        XCTAssertTrue(admitted.isEmpty)
        XCTAssertTrue(candidates.isEmpty)
    }

    func testFarFutureEventCannotGainImmortalContinuity() async throws {
        let fixture = try CodexRunningLogFixture(eventOffset: 6 * 60)
        defer { fixture.remove() }
        let monitor = CodexSessionLogMonitor(root: fixture.root)
        let future = await monitor.poll(now: now, desktopRunningTurns: [key])
        XCTAssertTrue(future.isEmpty)
        let candidates = await monitor.continuousRunningCandidates
        XCTAssertTrue(candidates.isEmpty)
    }

    func testScheduleSkipsOnlyAdmittedExactRootAndKeepsDeferredOrOtherExpiry() {
        let old = observation(.running, age: 2 * 60 * 60)
        XCTAssertNil(CodexSessionMonitorSchedule.nextDeadline(for: [old], hasDeferredReads: false, now: now, continuousRunningTurns: [key]))
        XCTAssertEqual(CodexSessionMonitorSchedule.nextDeadline(for: [old], hasDeferredReads: true, now: now, continuousRunningTurns: [key]), now.addingTimeInterval(1))
        let ordinary = observation(.running, age: 60, id: CodexRunningFixture.secondID)
        XCTAssertEqual(CodexSessionMonitorSchedule.nextDeadline(for: [old, ordinary], hasDeferredReads: false, now: now, continuousRunningTurns: [key]), now.addingTimeInterval(29 * 60))
        XCTAssertEqual(CodexSessionMonitorSchedule.nextDeadline(for: [old], hasDeferredReads: false, now: now, continuousRunningTurns: [CodexRunningFixture.key(turn: "other")]), now.addingTimeInterval(1))
        let ended = observation(.completed, age: 60)
        XCTAssertEqual(CodexSessionMonitorSchedule.nextDeadline(for: [ended], hasDeferredReads: false, now: now, continuousRunningTurns: [key]), now.addingTimeInterval(119 * 60))
        var childTask = old.task
        childTask.parentIdentity = .init(source: "codex", id: CodexRunningFixture.secondID)
        let child = CodexSessionObservation(task: childTask, turnID: old.turnID)
        XCTAssertEqual(CodexSessionMonitorSchedule.nextDeadline(for: [child], hasDeferredReads: false, now: now, continuousRunningTurns: [key]), now.addingTimeInterval(1))
    }

    func testRunningContinuityDoesNotExtendChecklistContentLifetime() async throws {
        let fixture = try CodexRunningLogFixture()
        defer { fixture.remove() }
        try fixture.append(fixture.line("response_item", ["type": "function_call", "name": "update_plan", "call_id": "plan-1",
            "arguments": "{\"plan\":[{\"step\":\"SYNTHETIC_CHECKLIST\",\"status\":\"in_progress\"}]}"], at: 1))
        try fixture.append(fixture.line("response_item", ["type": "function_call_output", "call_id": "plan-1", "output": "Plan updated"], at: 2))
        let monitor = CodexSessionLogMonitor(root: fixture.root)
        let fresh = await monitor.poll(now: now.addingTimeInterval(3))
        XCTAssertNotNil(fresh.first?.taskChecklist)
        let retained = await monitor.poll(now: now.addingTimeInterval(31 * 60 + 3), desktopRunningTurns: [key])
        XCTAssertEqual(retained.first?.task.status, .running)
        XCTAssertNil(retained.first?.taskChecklist)
        XCTAssertNil(retained.first?.completionRecap)
        let admitted = await monitor.continuousRunningTurns
        XCTAssertEqual(admitted, [key])
    }

    func testUnterminatedDroppedLineCannotExtendCachedTask() async throws {
        let fixture = try CodexRunningLogFixture()
        defer { fixture.remove() }
        var limits = CodexSessionLogMonitor.Limits()
        limits.lineBytes = 512
        let monitor = CodexSessionLogMonitor(root: fixture.root, limits: limits)
        _ = await monitor.poll(now: now)
        try fixture.append(Data(String(repeating: "x", count: 600).utf8))
        let dropped = await monitor.poll(now: now.addingTimeInterval(31 * 60), desktopRunningTurns: [key])
        XCTAssertTrue(dropped.isEmpty)
        let admitted = await monitor.continuousRunningTurns
        XCTAssertTrue(admitted.isEmpty)
    }

    func testUnavailableDiscoveryVetoesContinuityEvenForRetainedCompleteSource() async throws {
        let fixture = try CodexRunningLogFixture()
        defer { fixture.remove() }
        var limits = CodexSessionLogMonitor.Limits()
        limits.maximumEntries = 24
        let monitor = CodexSessionLogMonitor(root: fixture.root, limits: limits)
        _ = await monitor.poll(now: now)
        let initialStatus = await monitor.status
        XCTAssertEqual(initialStatus, .available)
        // Days are scanned newest first. The enrolled file is read before an
        // older sibling directory exhausts the shared enumeration budget.
        let older = fixture.root.appendingPathComponent("2026/10/04", isDirectory: true)
        try FileManager.default.createDirectory(at: older, withIntermediateDirectories: true)
        for index in 0..<40 {
            try Data().write(to: older.appendingPathComponent("unrelated-\(index)"))
        }
        let degraded = await monitor.poll(now: now.addingTimeInterval(31 * 60), forceDiscovery: true, desktopRunningTurns: [key])
        let status = await monitor.status
        let candidates = await monitor.continuousRunningCandidates
        let admitted = await monitor.continuousRunningTurns
        XCTAssertEqual(status, .unavailable)
        XCTAssertEqual(candidates, [.init(turn: key, updatedAt: now)], "The test must retain the same source to isolate the global status veto")
        XCTAssertTrue(degraded.isEmpty)
        XCTAssertTrue(admitted.isEmpty)
    }

    func testSkippedAppendBurstCannotReenrollCachedTurnFromStillFreshTimestamp() async throws {
        let fixture = try CodexRunningLogFixture()
        defer { fixture.remove() }
        var limits = CodexSessionLogMonitor.Limits()
        limits.tailBytes = 1_024
        let monitor = CodexSessionLogMonitor(root: fixture.root, limits: limits)
        _ = await monitor.poll(now: now)
        try fixture.append(Data(String(repeating: "ignored\n", count: 1_000).utf8))
        _ = await monitor.poll(now: now.addingTimeInterval(60), desktopRunningTurns: [key])
        let candidatesAfterSkip = await monitor.continuousRunningCandidates
        XCTAssertTrue(candidatesAfterSkip.isEmpty)
        let expired = await monitor.poll(now: now.addingTimeInterval(31 * 60), desktopRunningTurns: [key])
        XCTAssertTrue(expired.isEmpty, "A discarded append gap may contain a turn boundary; cached task time is insufficient")
        let admitted = await monitor.continuousRunningTurns
        XCTAssertTrue(admitted.isEmpty)
    }

    func testGrowingPrefixRewriteCannotTransferSameSessionAndTurnProvenance() async throws {
        let fixture = try CodexRunningLogFixture()
        defer { fixture.remove() }
        let monitor = CodexSessionLogMonitor(root: fixture.root)
        _ = await monitor.poll(now: now)
        let original = try Data(contentsOf: fixture.file)
        // JSON accepts leading whitespace. This changes byte zero regardless
        // of dictionary encoding order while preserving the entire lifecycle.
        let replacement = Data([0x20]) + original
        let handle = try FileHandle(forWritingTo: fixture.file)
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: replacement)
        try handle.close()
        let changed = await monitor.poll(now: now.addingTimeInterval(31 * 60), forceDiscovery: true, desktopRunningTurns: [key])
        XCTAssertTrue(changed.isEmpty)
        let candidates = await monitor.continuousRunningCandidates
        XCTAssertTrue(candidates.isEmpty, "The same inode and lifecycle strings cannot hide a rewritten metadata prefix")
    }

    func testEqualTimestampConflictingSourcesCannotExtendEarlierRunningFile() async throws {
        for terminal in [true, false] {
            let fixture = try CodexRunningLogFixture()
            defer { fixture.remove() }
            let monitor = CodexSessionLogMonitor(root: fixture.root)
            _ = await monitor.poll(now: now)
            let enrolled = await monitor.continuousRunningCandidates
            XCTAssertEqual(enrolled, [.init(turn: key, updatedAt: now)])
            // The enrolled source sorts first. A same-time conflicting source
            // must veto its age extension regardless of that stable ordering.
            let conflictFile = fixture.file.deletingLastPathComponent().appendingPathComponent("rollout-zzz-conflict.jsonl")
            var conflict = try fixture.line("session_meta", ["id": CodexRunningFixture.rootID, "source": "cli"], at: 0)
            conflict += try fixture.event(terminal ? "task_complete" : "task_started", at: 0,
                                           turn: terminal ? "turn-1" : "turn-2")
            try conflict.write(to: conflictFile)
            let observations = await monitor.poll(now: now.addingTimeInterval(31 * 60), forceDiscovery: true, desktopRunningTurns: [key])
            if terminal {
                XCTAssertEqual(observations.count, 1)
                XCTAssertEqual(observations.first?.task.status, .completed,
                               "Ordinary ended retention must not be shadowed by ambiguous extended running")
            } else {
                XCTAssertTrue(observations.isEmpty, "Neither conflicting old running turn can inherit continuity")
            }
            let admitted = await monitor.continuousRunningTurns
            let candidates = await monitor.continuousRunningCandidates
            XCTAssertTrue(admitted.isEmpty)
            XCTAssertTrue(candidates.isEmpty)
        }
    }

    private func observation(_ status: TaskStatus, age: TimeInterval, id: String = CodexRunningFixture.rootID) -> CodexSessionObservation {
        .init(task: .init(id: id, source: "codex", title: "Synthetic", status: status,
                         createdAt: now.addingTimeInterval(-age - 60), updatedAt: now.addingTimeInterval(-age), taskURL: ""), turnID: "turn-1")
    }
}

/// Disposable synthetic files shared with the production TaskStore reader tests.
struct CodexRunningLogFixture {
    let base: URL
    let root: URL
    let file: URL
    let id: String
    let metadataExtra: [String: String]
    let eventOffset: TimeInterval
    let now: Date

    init(id: String = CodexRunningFixture.rootID, metadataExtra: [String: String] = [:], eventOffset: TimeInterval = 0, now: Date = CodexRunningFixture.now) throws {
        self.id = id
        self.metadataExtra = metadataExtra
        self.eventOffset = eventOffset
        self.now = now
        base = FileManager.default.temporaryDirectory.appendingPathComponent("CodexRunning-\(UUID())", isDirectory: true)
        root = base.appendingPathComponent("sessions", isDirectory: true)
        let folder = root.appendingPathComponent("2026/10/05", isDirectory: true)
        file = folder.appendingPathComponent("rollout-running.jsonl")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try initialBytes().write(to: file)
    }

    func initialBytes(id: String? = nil) throws -> Data {
        var metadata: [String: Any] = ["id": id ?? self.id, "source": "cli", "cwd": "/synthetic"]
        for (key, value) in metadataExtra { metadata[key] = value }
        return try line("session_meta", metadata, at: 0) + event("task_started", at: eventOffset)
    }

    func event(_ type: String, at offset: TimeInterval, turn: String = "turn-1", extra: [String: Any] = [:]) throws -> Data {
        let payload: [String: Any] = ["type": type, "turn_id": turn]
        return try line("event_msg", payload.merging(extra) { _, value in value }, at: offset)
    }

    func line(_ type: String, _ payload: [String: Any], at offset: TimeInterval) throws -> Data {
        var data = try JSONSerialization.data(withJSONObject: ["type": type, "payload": payload,
            "timestamp": ISO8601DateFormatter().string(from: now.addingTimeInterval(offset))])
        data.append(10)
        return data
    }

    func append(_ data: Data) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    func remove() { try? FileManager.default.removeItem(at: base) }
}
