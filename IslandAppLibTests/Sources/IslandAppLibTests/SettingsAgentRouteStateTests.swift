import XCTest
@testable import IslandAppLib

final class SettingsAgentRouteStateTests: XCTestCase {
    func testRouteWaitsForRowsThenIsConsumedOnce() {
        var state = SettingsAgentRouteState()
        XCTAssertTrue(state.begin(source: "hermes", id: 1))
        let request = state.pending!
        XCTAssertNil(state.ready)
        state.complete(request)
        XCTAssertEqual(state.pending, request)
        state.markReady(request)
        XCTAssertEqual(state.ready?.rowID, "settings-agent-hermes")
        state.complete(request)
        XCTAssertNil(state.pending)
        XCTAssertNil(state.ready)
        state.markReady(request)
        XCTAssertNil(state.ready, "A later diagnostic refresh cannot scroll again")
    }

    func testRepeatedSourceNeedsANewRequestAndRejectsOlderLayoutCallbacks() {
        var state = SettingsAgentRouteState()
        XCTAssertTrue(state.begin(source: "openclaw", id: 1))
        let older = state.pending!
        XCTAssertFalse(state.begin(source: "openclaw", id: 1))
        XCTAssertTrue(state.begin(source: "openclaw", id: 2))
        let current = state.pending!
        XCTAssertFalse(state.begin(source: "hermes", id: 1))
        state.markReady(older)
        XCTAssertNil(state.ready)
        state.markReady(current)
        state.complete(older)
        XCTAssertEqual(state.pending, current)
        state.complete(current)
        XCTAssertNil(state.pending)
    }

    func testUserNavigationCancelsPendingRevealWithoutReplayingIt() {
        var state = SettingsAgentRouteState()
        XCTAssertTrue(state.begin(source: "codex", id: 3))
        let request = state.pending!
        state.cancel()
        state.markReady(request)
        XCTAssertNil(state.ready)
        XCTAssertFalse(state.begin(source: "codex", id: 3))
        XCTAssertTrue(state.begin(source: "codex", id: 4))
    }

    func testInvalidDestinationDoesNotReplaceValidRoute() {
        var state = SettingsAgentRouteState()
        XCTAssertFalse(state.begin(source: "hermes", id: 0))
        XCTAssertTrue(state.begin(source: "hermes", id: 1))
        let request = state.pending
        XCTAssertFalse(state.begin(source: "not-an-agent", id: 2))
        XCTAssertFalse(state.begin(source: nil, id: 2))
        XCTAssertEqual(state.pending, request)
    }

    func testNewInspectionDefersQueuedRevealWithoutLosingDestination() {
        var state = SettingsAgentRouteState()
        XCTAssertTrue(state.begin(source: "hermes", id: 1))
        let request = state.pending!
        state.markReady(request)
        state.deferReveal()
        XCTAssertEqual(state.pending, request)
        XCTAssertNil(state.ready)
        state.complete(request)
        XCTAssertEqual(state.pending, request)
        state.markReady(request)
        state.complete(request)
        XCTAssertNil(state.pending)
        state.deferReveal()
        state.markReady(request)
        XCTAssertNil(state.ready, "Background refresh cannot resurrect a consumed route")
    }
}
