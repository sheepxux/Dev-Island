import Carbon.HIToolbox
import IslandCore
import XCTest
@testable import IslandAppLib

/// Control-G goes through the sessions, letting go of Control jumps.
final class SessionSwitcherTests: XCTestCase {
    private let a = TaskIdentity(source: "claude-code", id: "a")
    private let b = TaskIdentity(source: "codex", id: "b")
    private let c = TaskIdentity(source: "claude-code", id: "c")

    func testATapOpensTheListOnTheSessionThatNeedsYouFirstAndReturnGoesThere() {
        // As in Vibe Island: one press and a release leaves the list open.
        var state = SessionSwitcherState()
        XCTAssertEqual(state.press(candidates: [a, b, c]), .highlight(a))
        XCTAssertEqual(state.release(), .list(a))
        XCTAssertTrue(state.isOpen)
        XCTAssertTrue(state.isListing)
        XCTAssertEqual(state.release(), .none, "Control is already up")
        XCTAssertEqual(state.confirm(), .jump(a))
        XCTAssertFalse(state.isOpen)
    }

    func testInTheOpenListTheArrowsMoveAndWrapAndEscCloses() {
        var state = SessionSwitcherState()
        _ = state.press(candidates: [a, b, c])
        _ = state.release()
        XCTAssertEqual(state.move(candidates: [a, b, c], backwards: false), .highlight(b))
        XCTAssertEqual(state.move(candidates: [a, b, c], backwards: false), .highlight(c))
        XCTAssertEqual(state.move(candidates: [a, b, c], backwards: false), .highlight(a))
        XCTAssertEqual(state.move(candidates: [a, b, c], backwards: true), .highlight(c))
        XCTAssertEqual(state.confirm(), .jump(c))

        _ = state.press(candidates: [a, b, c])
        _ = state.release()
        XCTAssertEqual(state.cancel(), .close)
        XCTAssertEqual(state.confirm(), .none)
        XCTAssertEqual(state.move(candidates: [a, b, c], backwards: false), .none, "a closed switcher ignores the arrows")
    }

    func testThePlainKeysDoNothingWhileControlIsHeld() {
        var state = SessionSwitcherState()
        _ = state.press(candidates: [a, b, c])
        XCTAssertFalse(state.isListing)
        XCTAssertEqual(state.move(candidates: [a, b, c], backwards: false), .none)
        XCTAssertEqual(state.confirm(), .none)
        XCTAssertEqual(state.highlighted, a)
    }

    func testPressingAgainFromTheOpenListMovesOnAndASecondPressInOneHoldJumps() {
        var state = SessionSwitcherState()
        _ = state.press(candidates: [a, b, c])
        XCTAssertEqual(state.release(), .list(a))
        // A new hold from the list: one press moves on and stays.
        XCTAssertEqual(state.press(candidates: [a, b, c]), .highlight(b))
        XCTAssertEqual(state.release(), .list(b))
        // Two presses in one hold cycle and jump on release.
        XCTAssertEqual(state.press(candidates: [a, b, c]), .highlight(c))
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

    func testASessionThatEndsWhileTheListIsOpenStartsTheRoundOver() {
        var state = SessionSwitcherState()
        _ = state.press(candidates: [a, b, c])
        _ = state.release()
        XCTAssertEqual(state.move(candidates: [b, c], backwards: false), .highlight(b), "`a` ended: start over")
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

    func testTheListsKeysArePlainArrowsReturnAndEsc() {
        XCTAssertEqual(SessionSwitcherKey.listKeys, [.up, .down, .confirm, .dismiss])
        XCTAssertEqual(SessionSwitcherKey.up.carbonKeyCode, UInt32(kVK_UpArrow))
        XCTAssertEqual(SessionSwitcherKey.down.carbonKeyCode, UInt32(kVK_DownArrow))
        XCTAssertEqual(SessionSwitcherKey.confirm.carbonKeyCode, UInt32(kVK_Return))
        XCTAssertEqual(SessionSwitcherKey.dismiss.carbonKeyCode, UInt32(kVK_Escape))
        for key in SessionSwitcherKey.listKeys {
            XCTAssertEqual(key.carbonModifiers, 0, "the list is used with Control let go")
        }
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
    func testAQuickFlickDoesNotOpenTheIslandAndAnIdleSwitcherCloses() {
        XCTAssertLessThanOrEqual(SessionSwitcherService.revealDelay, 0.2, "short enough to feel immediate when held")
        XCTAssertGreaterThanOrEqual(SessionSwitcherService.revealDelay, 0.1, "long enough for two quick presses")
        XCTAssertGreaterThan(SessionSwitcherService.idleLimit, 3)
        XCTAssertLessThanOrEqual(SessionSwitcherService.idleLimit, 15,
                                 "the arrows and Return are held for the list no longer than this without a key")
    }

    func testOnByDefaultAndFollowsTheUser() {
        let defaults = UserDefaults(suiteName: "session-switcher-\(UUID().uuidString)")!
        SessionSwitcherPreferences.registerDefaults(in: defaults)
        XCTAssertTrue(SessionSwitcherPreferences.isEnabled(in: defaults))
        defaults.set(false, forKey: SessionSwitcherPreferences.enabledKey)
        XCTAssertFalse(SessionSwitcherPreferences.isEnabled(in: defaults))
    }
}
