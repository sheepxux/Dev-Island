import Carbon.HIToolbox
import IslandCore
import XCTest
@testable import IslandAppLib

/// Control-G goes through the sessions, letting go of Control jumps.
final class SessionSwitcherTests: XCTestCase {
    private let a = TaskIdentity(source: "claude-code", id: "a")
    private let b = TaskIdentity(source: "codex", id: "b")
    private let c = TaskIdentity(source: "claude-code", id: "c")

    func testAQuickTapGoesToTheSessionThatNeedsYouFirst() {
        var state = SessionSwitcherState()
        XCTAssertEqual(state.press(candidates: [a, b, c]), .highlight(a))
        XCTAssertEqual(state.release(), .jump(a))
        XCTAssertFalse(state.isOpen)
    }

    func testEachPressMovesOnAndWraps() {
        var state = SessionSwitcherState()
        XCTAssertEqual(state.press(candidates: [a, b, c]), .highlight(a))
        XCTAssertEqual(state.press(candidates: [a, b, c]), .highlight(b))
        XCTAssertEqual(state.press(candidates: [a, b, c]), .highlight(c))
        XCTAssertEqual(state.press(candidates: [a, b, c]), .highlight(a))
        XCTAssertEqual(state.release(), .jump(a))
    }

    func testShiftGoesBack() {
        var state = SessionSwitcherState()
        XCTAssertEqual(state.press(candidates: [a, b, c], backwards: true), .highlight(c))
        XCTAssertEqual(state.press(candidates: [a, b, c], backwards: true), .highlight(b))
        XCTAssertEqual(state.press(candidates: [a, b, c]), .highlight(c))
        XCTAssertEqual(state.release(), .jump(c))
    }

    func testCancelGoesNowhere() {
        var state = SessionSwitcherState()
        _ = state.press(candidates: [a, b])
        XCTAssertEqual(state.cancel(), .close)
        XCTAssertEqual(state.release(), .none, "letting go afterwards does nothing")
        XCTAssertEqual(state.cancel(), .none)
    }

    func testWithNoSessionsTheIslandOpensAndClosesAgain() {
        var state = SessionSwitcherState()
        XCTAssertEqual(state.press(candidates: []), .highlight(nil))
        XCTAssertEqual(state.release(), .close)
    }

    func testASessionThatEndsWhileHighlightedStartsTheRoundOver() {
        var state = SessionSwitcherState()
        _ = state.press(candidates: [a, b, c])
        XCTAssertEqual(state.press(candidates: [a, b, c]), .highlight(b))
        // `b` ended between two presses.
        XCTAssertEqual(state.press(candidates: [a, c]), .highlight(a))
    }

    func testLettingGoWhenClosedDoesNothing() {
        var state = SessionSwitcherState()
        XCTAssertEqual(state.release(), .none)
    }

    func testTheSessionsAreTheIslandsRootsInItsOrder() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func task(_ id: String, _ status: TaskStatus, parent: TaskIdentity? = nil) -> AgentTask {
            var task = AgentTask(id: id, source: "claude-code", title: id, status: status,
                                 createdAt: now.addingTimeInterval(-60), updatedAt: now.addingTimeInterval(-30),
                                 taskURL: "")
            task.parentIdentity = parent
            return task
        }
        let running = task("running", .running)
        let waiting = task("waiting", .waiting)
        let child = task("child", .running, parent: running.identity)
        let ordered = SessionSwitcherCandidates.identities(tasks: [running, child, waiting], requests: [], now: now)
        XCTAssertEqual(ordered.first, waiting.identity, "the one that needs you first")
        XCTAssertFalse(ordered.contains(child.identity), "a subagent is reached through its session")
        XCTAssertEqual(Set(ordered), [running.identity, waiting.identity])
    }

    func testTheKeysAreVibeIslandsControlGAndOnlyThoseTwoMore() {
        XCTAssertEqual(SessionSwitcherKey.next.carbonKeyCode, UInt32(kVK_ANSI_G))
        XCTAssertEqual(SessionSwitcherKey.next.carbonModifiers, UInt32(controlKey))
        XCTAssertEqual(SessionSwitcherKey.previous.carbonKeyCode, UInt32(kVK_ANSI_G))
        XCTAssertEqual(SessionSwitcherKey.previous.carbonModifiers, UInt32(controlKey | shiftKey))
        XCTAssertEqual(SessionSwitcherKey.cancel.carbonKeyCode, UInt32(kVK_Escape))
        XCTAssertEqual(SessionSwitcherKey.cancel.carbonModifiers, UInt32(controlKey))
        // The modifier whose release jumps is the one the keys are held with.
        XCTAssertEqual(SessionSwitcherKey.modifierFlag, .control)
        XCTAssertEqual(SessionSwitcherKey.carbonModifier, UInt32(controlKey))
        // They share Control with the decision keys, so none may share a
        // key with them: Control-Y and Control-N must stay theirs.
        for key in SessionSwitcherKey.allCases {
            XCTAssertFalse(GlobalDecisionShortcut.allCases.map(\.carbonKeyCode).contains(key.carbonKeyCode))
        }
    }

    @MainActor
    func testAQuickTapDoesNotOpenTheIslandAndAnIdleSwitcherCloses() {
        XCTAssertLessThanOrEqual(SessionSwitcherService.revealDelay, 0.2, "short enough to feel immediate when held")
        XCTAssertGreaterThanOrEqual(SessionSwitcherService.revealDelay, 0.1, "long enough for a tap")
        XCTAssertGreaterThan(SessionSwitcherService.idleLimit, 3)
    }

    func testOnByDefaultAndFollowsTheUser() {
        let defaults = UserDefaults(suiteName: "session-switcher-\(UUID().uuidString)")!
        SessionSwitcherPreferences.registerDefaults(in: defaults)
        XCTAssertTrue(SessionSwitcherPreferences.isEnabled(in: defaults))
        defaults.set(false, forKey: SessionSwitcherPreferences.enabledKey)
        XCTAssertFalse(SessionSwitcherPreferences.isEnabled(in: defaults))
    }
}
