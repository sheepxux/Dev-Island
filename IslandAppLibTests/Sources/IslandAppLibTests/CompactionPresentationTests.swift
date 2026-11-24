import IslandCore
import XCTest
@testable import IslandAppLib

/// A session compacting its context says so in purple, with the seconds
/// running on its card, as Vibe Island shows it. It never hides a request.
final class CompactionPresentationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func task(_ status: TaskStatus, compactingFor seconds: TimeInterval? = nil) -> AgentTask {
        var task = AgentTask(id: "s", source: "claude-code", title: "dev-island", status: status,
                             createdAt: now.addingTimeInterval(-600), updatedAt: now.addingTimeInterval(-90),
                             taskURL: "file:///tmp/dev-island",
                             currentActivity: status == .running
                                 ? AgentToolActivity(tool: "Bash", subject: "npm test", stage: .started) : nil)
        if let seconds { task.compactingSince = now.addingTimeInterval(-seconds) }
        return task
    }

    func testTheSecondsRunUpToAMinuteThenMinutesAndSeconds() {
        XCTAssertEqual(CompactionPresentation.elapsed(0), "0s")
        XCTAssertEqual(CompactionPresentation.elapsed(4.9), "4s")
        XCTAssertEqual(CompactionPresentation.elapsed(59), "59s")
        XCTAssertEqual(CompactionPresentation.elapsed(60), "1m 00s")
        XCTAssertEqual(CompactionPresentation.elapsed(125), "2m 05s")
        XCTAssertEqual(CompactionPresentation.elapsed(-3), "0s")
    }

    func testTheCardSaysCompactingWithTheTimeSoFar() {
        XCTAssertEqual(CompactionPresentation.line(for: task(.running, compactingFor: 12), at: now, language: .english),
                       "Compacting · 12s")
        XCTAssertEqual(CompactionPresentation.line(for: task(.completed, compactingFor: 4), at: now,
                                                   language: .simplifiedChinese), "压缩中 · 4s")
        XCTAssertNil(CompactionPresentation.line(for: task(.running), at: now, language: .english))
        XCTAssertNil(CompactionPresentation.line(for: task(.running, compactingFor: AgentTask.compactionDisplayLimit + 1),
                                                 at: now, language: .english), "a compaction that never ended")
    }

    func testTheCompactIslandSaysCompactingInPlaceOfTheToolCall() throws {
        let working = try XCTUnwrap(IslandLiveActivityPresentation.make(
            task: task(.running), state: .running, needsYou: false, branch: nil, language: .english, now: now))
        XCTAssertFalse(working.isCompacting)
        XCTAssertTrue(working.centerIsToolCall)

        let compacting = try XCTUnwrap(IslandLiveActivityPresentation.make(
            task: task(.running, compactingFor: 8), state: .running, needsYou: false, branch: nil,
            language: .english, now: now))
        XCTAssertTrue(compacting.isCompacting)
        XCTAssertEqual(compacting.centerLine, "Compacting")
        XCTAssertEqual(compacting.status, "Compacting")
        XCTAssertEqual(compacting.bandLine, "Compacting")
        XCTAssertFalse(compacting.centerIsToolCall, "the word does not change with every tool, so the island may fit it")
        XCTAssertEqual(compacting.state, .running, "the state is the session's own")

        let resting = try XCTUnwrap(IslandLiveActivityPresentation.make(
            task: task(.completed, compactingFor: 8), state: .completed, needsYou: false, branch: nil,
            language: .simplifiedChinese, now: now))
        XCTAssertTrue(resting.isCompacting)
        XCTAssertEqual(resting.centerLine, "压缩中")
        XCTAssertEqual(resting.state, .completed)
    }

    func testARequestIsNeverHiddenBehindCompaction() throws {
        let asking = try XCTUnwrap(IslandLiveActivityPresentation.make(
            task: task(.waiting, compactingFor: 8), state: .waiting, needsYou: true, branch: nil,
            language: .english, now: now))
        XCTAssertFalse(asking.isCompacting)
        XCTAssertEqual(asking.status, "Needs you")
    }

    func testTheLightTurnsPurpleWhateverTheState() {
        for state in [BarState.running, .completed, .waiting] {
            XCTAssertEqual(IslandLiveMark(state: state, isCompacting: true).ramp, IslandLiveMark.compactingRamp)
            XCTAssertEqual(IslandLiveMark(state: state).ramp, state.spriteRamp)
            XCTAssertNotEqual(IslandLiveMark(state: state, isCompacting: true).markKey, IslandLiveMark(state: state).markKey,
                              "so the change of hue cross-fades")
        }
        XCTAssertNotEqual(IslandLiveMark.compactingRamp, BarState.running.spriteRamp)
        XCTAssertNotEqual(IslandLiveMark.compactingRamp, BarState.waiting.spriteRamp)
    }
}
