import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class CodexChecklistConfigurationMonitorTests: XCTestCase {
    func testChecklistChangesRetainLongTurnRecapWitnessAndTransferFinalOnlyOnce() async throws {
        let fixture = try CodexChecklistConfigurationFile()
        defer { fixture.remove() }
        try fixture.appendStart()
        var limits = CodexSessionLogMonitor.Limits()
        limits.tailBytes = 1_536
        let monitor = CodexSessionLogMonitor(root: fixture.root, limits: limits,
                                             completionRecapsEnabledSince: fixture.date(0))
        _ = await monitor.poll(now: fixture.date(2))
        for offset in 3...10 {
            try fixture.append(fixture.record("event_msg", at: Double(offset),
                ["type": "token_count", "padding": String(repeating: "x", count: 450)]))
            _ = await monitor.poll(now: fixture.date(Double(offset)))
        }
        let tail = try Data(contentsOf: fixture.file).suffix(limits.tailBytes)
        XCTAssertFalse(String(decoding: tail, as: UTF8.self).contains("task_started"),
                       "The original start must no longer fit a replacement reader's tail")
        _ = await monitor.poll(now: fixture.date(11), taskChecklistConfiguration: .init(revision: 1, isEnabled: false))
        _ = await monitor.poll(now: fixture.date(12), taskChecklistConfiguration:
            .init(revision: 2, isEnabled: true, earliestPlanCallAt: fixture.date(12)))
        try fixture.append(fixture.final(at: 13, text: "LONG_TURN_FINAL_ONCE"))

        let final = await monitor.poll(now: fixture.date(14))
        XCTAssertEqual(final.first?.completionRecap?.markdown, "LONG_TURN_FINAL_ONCE")
        XCTAssertEqual(final.first?.completionRecap?.turnID, "turn-1")
        let repeated = await monitor.poll(now: fixture.date(15))
        XCTAssertEqual(repeated.first?.task.status, .completed)
        XCTAssertNil(repeated.first?.completionRecap)
    }

    func testDisableClearsConfirmedAndPendingPlansButKeepsAnExplicitStartObservedWhileOff() async throws {
        let fixture = try CodexChecklistConfigurationFile()
        defer { fixture.remove() }
        try fixture.appendStart()
        try fixture.appendPlan(call: "confirmed", at: 2, text: "Confirmed before disabling")
        let monitor = CodexSessionLogMonitor(root: fixture.root)
        let initial = await monitor.poll(now: fixture.date(4))
        XCTAssertNotNil(initial.first?.taskChecklist)
        try fixture.append(fixture.call("pending-before-off", at: 5, text: "Must be released"))
        _ = await monitor.poll(now: fixture.date(6))
        let disabled = await monitor.poll(now: fixture.date(7), taskChecklistConfiguration: .init(revision: 1, isEnabled: false))
        XCTAssertNil(disabled.first?.taskChecklist)
        let clearedDeadline = await monitor.nextTaskChecklistExpiry
        XCTAssertNil(clearedDeadline, "Both confirmed and pending plan content must be released")

        try fixture.append(fixture.start(at: 8, turn: "turn-2"))
        try fixture.appendPlan(call: "disabled-call", at: 9, text: "Never retain while disabled", turn: "turn-2")
        let off = await monitor.poll(now: fixture.date(11))
        XCTAssertEqual(off.first?.turnID, "turn-2")
        XCTAssertNil(off.first?.taskChecklist)
        let enabled = CodexTaskChecklistConfiguration(revision: 2, isEnabled: true, earliestPlanCallAt: fixture.date(12))
        let unchanged = await monitor.poll(now: fixture.date(12), taskChecklistConfiguration: enabled)
        XCTAssertNil(unchanged.first?.taskChecklist, "Re-enabling does not replay old bytes")
        try fixture.append(fixture.output("pending-before-off", at: 13, turn: "turn-2"))
        try fixture.append(fixture.output("disabled-call", at: 14, turn: "turn-2"))
        let orphanOutputs = await monitor.poll(now: fixture.date(15))
        XCTAssertNil(orphanOutputs.first?.taskChecklist)
        try fixture.appendPlan(call: "new-pair", at: 16, text: "New confirmed steps", turn: "turn-2")
        let fresh = await monitor.poll(now: fixture.date(18))
        XCTAssertEqual(fresh.first?.taskChecklist?.steps.first?.text, "New confirmed steps")
        XCTAssertEqual(fresh.first?.taskChecklist?.turnID, "turn-2")
    }

    func testRapidOffOnWithSameFinalBooleanRevokesConfirmedAndPendingPlan() async throws {
        let fixture = try CodexChecklistConfigurationFile()
        defer { fixture.remove() }
        try fixture.appendStart()
        try fixture.appendPlan(call: "confirmed", at: 2, text: "Old confirmed")
        let monitor = CodexSessionLogMonitor(root: fixture.root)
        _ = await monitor.poll(now: fixture.date(4), taskChecklistConfiguration: .init(revision: 0, isEnabled: true))
        try fixture.append(fixture.call("old-pending", at: 5, text: "Old pending"))
        _ = await monitor.poll(now: fixture.date(6))

        // Both preference transitions happened before the reader woke. It
        // sees a newer revision with the same Boolean, never the intermediate off.
        let reenabled = await monitor.poll(now: fixture.date(8), taskChecklistConfiguration:
            .init(revision: 2, isEnabled: true, earliestPlanCallAt: fixture.date(8)))
        XCTAssertNil(reenabled.first?.taskChecklist)
        let clearedDeadline = await monitor.nextTaskChecklistExpiry
        XCTAssertNil(clearedDeadline)
        try fixture.append(fixture.output("old-pending", at: 9))
        let oldResult = await monitor.poll(now: fixture.date(10))
        XCTAssertNil(oldResult.first?.taskChecklist)
        try fixture.appendPlan(call: "fresh", at: 11, text: "Current revision")
        let fresh = await monitor.poll(now: fixture.date(13))
        XCTAssertEqual(fresh.first?.taskChecklist?.steps.first?.text, "Current revision")
    }

    func testPartialPlanCannotCrossRevisionButPartialFinalStillTransfers() async throws {
        let fixture = try CodexChecklistConfigurationFile()
        defer { fixture.remove() }
        try fixture.appendStart()
        let monitor = CodexSessionLogMonitor(root: fixture.root, completionRecapsEnabledSince: fixture.date(0))
        _ = await monitor.poll(now: fixture.date(2), taskChecklistConfiguration: .init(revision: 0, isEnabled: true))
        let call = try fixture.call("fragmented", at: 12, text: "PREVIOUS_REVISION_FRAGMENT")
        let split = call.count / 2
        try fixture.append(Data(call.prefix(split)))
        _ = await monitor.poll(now: fixture.date(3))
        try fixture.append(Data(call.dropFirst(split)))
        try fixture.append(fixture.output("fragmented", at: 13))
        let crossed = await monitor.poll(now: fixture.date(14), taskChecklistConfiguration:
            .init(revision: 2, isEnabled: true, earliestPlanCallAt: fixture.date(10)))
        XCTAssertNil(crossed.first?.taskChecklist,
                     "The call timestamp passes the cutoff, so logical-line provenance must reject it")
        try fixture.appendPlan(call: "wholly-new", at: 15, text: "A complete new call is eligible")
        let fresh = await monitor.poll(now: fixture.date(17))
        XCTAssertNotNil(fresh.first?.taskChecklist)

        let final = try fixture.final(at: 18, text: "FINAL_FRAGMENT_MUST_SURVIVE")
        let finalSplit = final.count / 2
        try fixture.append(Data(final.prefix(finalSplit)))
        let partial = await monitor.poll(now: fixture.date(18))
        XCTAssertNil(partial.first?.completionRecap)
        try fixture.append(Data(final.dropFirst(finalSplit)))
        let completed = await monitor.poll(now: fixture.date(19), taskChecklistConfiguration:
            .init(revision: 3, isEnabled: false, earliestPlanCallAt: fixture.date(10)))
        XCTAssertEqual(completed.first?.completionRecap?.markdown, "FINAL_FRAGMENT_MUST_SURVIVE")
        XCTAssertNil(completed.first?.taskChecklist)
        let repeated = await monitor.poll(now: fixture.date(20))
        XCTAssertNil(repeated.first?.completionRecap)
    }

    func testReenableCutoffAppliesToDiscoveryAndReplacementButFreshStartupStillRestoresPlan() async throws {
        let fixture = try CodexChecklistConfigurationFile()
        defer { fixture.remove() }
        let monitor = CodexSessionLogMonitor(root: fixture.root, completionRecapsEnabledSince: fixture.date(0))
        _ = await monitor.poll(now: fixture.date(8), taskChecklistConfiguration: .init(revision: 1, isEnabled: false))
        let enabled = CodexTaskChecklistConfiguration(revision: 2, isEnabled: true, earliestPlanCallAt: fixture.date(10))
        _ = await monitor.poll(now: fixture.date(10), taskChecklistConfiguration: enabled)

        // The file did not exist when the setting changed. Its old call must
        // not become eligible merely because its successful output is newer.
        try fixture.appendStart()
        try fixture.append(fixture.call("old-discovered-call", at: 2, text: "Old discovered plan"))
        try fixture.append(fixture.output("old-discovered-call", at: 12))
        let discovered = await monitor.poll(now: fixture.date(13), forceDiscovery: true)
        XCTAssertNil(discovered.first?.taskChecklist)
        let replacement = CodexSessionLogMonitor(root: fixture.root, completionRecapsEnabledSince: fixture.date(14))
        let rebuilt = await replacement.poll(now: fixture.date(15), taskChecklistConfiguration: enabled)
        XCTAssertNil(rebuilt.first?.taskChecklist, "A same-app monitor replacement must receive the retained cutoff")
        let startup = CodexSessionLogMonitor(root: fixture.root)
        let restored = await startup.poll(now: fixture.date(15))
        XCTAssertEqual(restored.first?.taskChecklist?.steps.first?.text, "Old discovered plan",
                       "A fresh enabled app with no re-enable cutoff keeps bounded startup restoration")

        try fixture.appendPlan(call: "new-after-enable", at: 16, text: "New discovered plan")
        let fresh = await replacement.poll(now: fixture.date(18))
        XCTAssertEqual(fresh.first?.taskChecklist?.steps.first?.text, "New discovered plan")
        try fixture.append(fixture.final(at: 19, text: "OLD_RECAP_PERIOD"))
        let final = await replacement.poll(now: fixture.date(20))
        XCTAssertNil(final.first?.completionRecap,
                     "Preserving the checklist cutoff must not borrow recap eligibility from before its own new opt-in")
    }

    func testPreferenceChangesCannotRepairAMalformedOrSkippedStartWitness() async throws {
        for skipped in [false, true] {
            let fixture = try CodexChecklistConfigurationFile()
            defer { fixture.remove() }
            try fixture.appendStart()
            var limits = CodexSessionLogMonitor.Limits()
            limits.tailBytes = 1_536
            let monitor = CodexSessionLogMonitor(root: fixture.root, limits: limits)
            _ = await monitor.poll(now: fixture.date(2))
            if skipped {
                for _ in 0..<12 {
                    try fixture.append(fixture.record("event_msg", at: 3,
                        ["type": "token_count", "padding": String(repeating: "x", count: 450)]))
                }
            } else {
                try fixture.append(Data("not-json\n".utf8))
            }
            _ = await monitor.poll(now: fixture.date(4))
            _ = await monitor.poll(now: fixture.date(5), taskChecklistConfiguration: .init(revision: 1, isEnabled: false))
            _ = await monitor.poll(now: fixture.date(6), taskChecklistConfiguration:
                .init(revision: 2, isEnabled: true, earliestPlanCallAt: fixture.date(6)))
            try fixture.appendPlan(call: "unwitnessed", at: 7, text: "Cannot repair source proof")
            let invalid = await monitor.poll(now: fixture.date(9))
            XCTAssertTrue(invalid.allSatisfy { $0.taskChecklist == nil })
            try fixture.append(fixture.start(at: 10, turn: "turn-2"))
            try fixture.appendPlan(call: "new-turn", at: 11, text: "New explicit start", turn: "turn-2")
            let valid = await monitor.poll(now: fixture.date(13))
            XCTAssertEqual(valid.first?.taskChecklist?.steps.first?.text, "New explicit start")
        }
    }
}

/// Each disposable fixture lives under the repository's .build directory,
/// keeping synthetic logs on the same volume without changing global TMPDIR.
/// Fixtures never access the user's CODEX_HOME or rollout files.
struct CodexChecklistConfigurationFile {
    let root: URL
    let file: URL
    let base: Date

    init(base: Date = Date(timeIntervalSince1970: 1_791_158_400)) throws {
        self.base = base
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        root = repository.appendingPathComponent(".build/checklist-configuration-tests/\(UUID())", isDirectory: true)
        let calendar = Calendar(identifier: .gregorian)
        var utc = calendar
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = utc.dateComponents([.year, .month, .day], from: base)
        let folder = root.appendingPathComponent(String(format: "%04d/%02d/%02d", parts.year!, parts.month!, parts.day!))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("rollout-checklist-configuration.jsonl")
    }

    func date(_ offset: TimeInterval) -> Date { base.addingTimeInterval(offset) }
    func remove() { try? FileManager.default.removeItem(at: root) }

    func record(_ type: String, at offset: TimeInterval, _ payload: [String: Any]) throws -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var bytes = try JSONSerialization.data(withJSONObject: [
            "type": type, "timestamp": formatter.string(from: date(offset)), "payload": payload
        ], options: [.sortedKeys])
        bytes.append(10)
        return bytes
    }

    func append(_ bytes: Data) throws {
        if !FileManager.default.fileExists(atPath: file.path) {
            try bytes.write(to: file)
            return
        }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: bytes)
    }

    func appendStart() throws {
        try append(record("session_meta", at: 0, ["id": "configuration-session", "source": "cli"]))
        try append(start(at: 1))
    }

    func start(at offset: TimeInterval, turn: String = "turn-1") throws -> Data {
        try record("event_msg", at: offset, ["type": "task_started", "turn_id": turn])
    }

    func call(_ id: String, at offset: TimeInterval, text: String, turn: String = "turn-1") throws -> Data {
        let arguments = try JSONSerialization.data(withJSONObject: ["plan": [["step": text, "status": "in_progress"]]], options: [.sortedKeys])
        return try record("response_item", at: offset, ["type": "function_call", "name": "update_plan",
            "call_id": id, "turn_id": turn, "arguments": String(decoding: arguments, as: UTF8.self)])
    }

    func output(_ id: String, at offset: TimeInterval, turn: String = "turn-1") throws -> Data {
        try record("response_item", at: offset, ["type": "function_call_output", "call_id": id,
                                                 "turn_id": turn, "output": "Plan updated"])
    }

    func appendPlan(call id: String, at offset: TimeInterval, text: String, turn: String = "turn-1") throws {
        try append(call(id, at: offset, text: text, turn: turn))
        try append(output(id, at: offset + 1, turn: turn))
    }

    func final(at offset: TimeInterval, text: String, turn: String = "turn-1") throws -> Data {
        try record("event_msg", at: offset, ["type": "task_complete", "turn_id": turn, "last_agent_message": text])
    }
}
