import Foundation
import XCTest
@testable import IslandCore

final class OpenClawSubagentObservationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let owner = "agent:main:conversation"
    private let child = "agent:main:subagent:child"

    func testChildRetainsNativeIdentityAndDoesNotMutateParentLifecycle() async throws {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        _ = await connector.apply(root(.runStart, sequence: 1), now: now)
        var tasks = await connector.apply(packet(.subagentStart, sequence: 2), now: now)
        let parent = try XCTUnwrap(tasks.first { $0.id == owner })
        let activity = try XCTUnwrap(tasks.first { $0.id == child })
        XCTAssertEqual(activity.parentIdentity, parent.identity)
        XCTAssertEqual(activity.id, child, "Native approvals use the same session-key task identity")
        XCTAssertEqual(activity.status, .running)
        XCTAssertEqual(activity.title, "Subagent")
        XCTAssertEqual(activity.taskURL, "", "No guessed child return route")
        tasks = await connector.apply(packet(.subagentEnd, sequence: 3), now: now.addingTimeInterval(1))
        XCTAssertEqual(tasks.first { $0.id == owner }, parent)
        XCTAssertEqual(tasks.first { $0.id == child }?.status, .completed)
        XCTAssertEqual(tasks.first { $0.id == child }?.currentPhase, "Response finished")
    }

    func testMissingOwnerWrongRunAndStaleSequenceCannotInventChild() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        var tasks = await connector.apply(packet(.subagentStart, sequence: 2), now: now)
        XCTAssertTrue(tasks.isEmpty)
        _ = await connector.apply(root(.runStart, sequence: 5), now: now)
        tasks = await connector.apply(packet(.subagentStart, sequence: 4), now: now)
        XCTAssertEqual(tasks.map(\.id), [owner])
        tasks = await connector.apply(packet(.subagentStart, sequence: 6, parentRun: "heartbeat"), now: now)
        XCTAssertEqual(tasks.map(\.id), [owner])
        _ = await connector.apply(root(.runEnd, sequence: 7), now: now)
        tasks = await connector.apply(packet(.subagentStart, sequence: 8), now: now)
        XCTAssertEqual(tasks.map(\.id), [owner], "An ended parent run no longer admits a delayed join")
    }

    func testChildTerminalCanArriveAfterParentResponseEndsButCannotEndParent() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        _ = await connector.apply(root(.runStart, sequence: 1), now: now)
        _ = await connector.apply(packet(.subagentStart, sequence: 2), now: now)
        _ = await connector.apply(root(.runEnd, sequence: 3), now: now)
        let tasks = await connector.apply(packet(.subagentFailed, sequence: 4), now: now)
        XCTAssertEqual(tasks.first { $0.id == owner }?.status, .completed)
        XCTAssertEqual(tasks.first { $0.id == child }?.status, .failed)
        XCTAssertEqual(tasks.first { $0.id == child }?.currentPhase, "Response failed")
    }

    func testTerminalBeforeStartAndDuplicateStartsDoNotResurrectChild() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        _ = await connector.apply(root(.runStart, sequence: 1), now: now)
        _ = await connector.apply(packet(.subagentEnd, sequence: 3), now: now)
        var tasks = await connector.apply(packet(.subagentStart, sequence: 2), now: now)
        XCTAssertEqual(tasks.map(\.id), [owner])
        tasks = await connector.apply(packet(.subagentStart, sequence: 4), now: now)
        XCTAssertEqual(tasks.map(\.id), [owner])
    }

    func testWrongChildRunAndObserverCannotRetireKnownActivity() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        _ = await connector.apply(root(.runStart, sequence: 1), now: now)
        _ = await connector.apply(packet(.subagentStart, sequence: 2), now: now)
        _ = await connector.apply(packet(.subagentEnd, sequence: 3, run: "other-child-run"), now: now)
        var tasks = await connector.apply(packet(.subagentEnd, sequence: 4, observer: "other-observer"), now: now)
        XCTAssertEqual(tasks.first { $0.id == child }?.status, .running)
        tasks = await connector.apply(packet(.subagentUnobserved, sequence: 5), now: now)
        XCTAssertEqual(tasks.map(\.id), [owner])
        tasks = await connector.apply(packet(.subagentStart, sequence: 6), now: now)
        XCTAssertEqual(tasks.map(\.id), [owner])
    }

    func testRootResetAndGatewayRestartRetireChildrenAndRejectOldMetadata() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        _ = await connector.apply(root(.runStart, sequence: 1), now: now)
        _ = await connector.apply(packet(.subagentStart, sequence: 2), now: now)
        var tasks = await connector.apply(root(.commandReset, sequence: 3), now: now)
        XCTAssertTrue(tasks.isEmpty)
        _ = await connector.apply(root(.runStart, sequence: 4, run: "fresh-parent"), now: now)
        tasks = await connector.apply(packet(.subagentStart, sequence: 5), now: now)
        XCTAssertEqual(tasks.map(\.id), [owner])
        _ = await connector.apply(packet(.subagentStart, sequence: 6, parentRun: "fresh-parent"), now: now)
        tasks = await connector.apply(root(.runStart, sequence: 1, observer: "new-observer"), now: now)
        XCTAssertEqual(tasks.map(\.id), [owner])
        tasks = await connector.apply(packet(.subagentEnd, sequence: 7), now: now)
        XCTAssertEqual(tasks.map(\.id), [owner])
    }

    func testChildCapacityNeverEvictsForegroundOwnerAndExpiredActivityDoesNotReappear() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        _ = await connector.apply(root(.runStart, sequence: 1), now: now)
        var tasks: [AgentTask] = []
        for index in 0..<40 {
            tasks = await connector.apply(packet(.subagentStart, sequence: Int64(index + 2),
                child: "agent:main:subagent:child-\(index)", run: "child-run-\(index)"), now: now)
        }
        XCTAssertEqual(tasks.count, OpenClawSubagentActivityTable.maximumChildrenPerOwner + 1)
        XCTAssertEqual(tasks.first { $0.id == owner }?.status, .running)
        _ = await connector.apply(root(.runStart, sequence: 100, run: "new-parent-turn"),
                                  now: now.addingTimeInterval(LocalAgentConnector.staleTTL - 1))
        tasks = await connector.apply(nil, now: now.addingTimeInterval(LocalAgentConnector.staleTTL + 1))
        XCTAssertEqual(tasks.map(\.id), [owner])
        tasks = await connector.apply(packet(.subagentStart, sequence: 101, child: "agent:main:subagent:child-0",
                                             run: "child-run-0"), now: now.addingTimeInterval(LocalAgentConnector.staleTTL + 2))
        XCTAssertEqual(tasks.map(\.id), [owner])
    }

    func testMalformedChildRelationshipsAndUnprovenKeyShapesAreRejected() {
        for key in [owner, "agent:main:cron:x", "agent:main:subagent:", "agent:main:subagent:x:extra"] {
            XCTAssertNil(packet(.subagentStart, sequence: 2, child: key).normalized)
        }
        XCTAssertNil(packet(.subagentStart, sequence: 2, parentRun: "child-run").normalized)
        XCTAssertNil(packet(.subagentStart, sequence: 2, parent: "agent:main:subagent:parent").normalized,
                     "The first increment admits only direct children of classified user roots")
        XCTAssertNil(packet(.subagentStart, sequence: 0).normalized)
        let raw = #"{"schema_version":2,"event":"subagent:start","session_key":"agent:main:subagent:x","run_id":"child-run","observer_id":"observer","event_sequence":2}"#
        XCTAssertNil(LocalAgentDescriptor.openClaw.decodeEvent(Data(raw.utf8)))
    }

    private func root(_ kind: OpenClawEvent.Kind, sequence: Int64, run: String = "parent-run",
                      observer: String = "observer") -> OpenClawEvent {
        OpenClawEvent(event: kind, sessionKey: owner, cwd: "/synthetic/project",
                      observerId: observer, eventSequence: sequence, runId: run)
    }

    private func packet(_ kind: OpenClawEvent.Kind, sequence: Int64,
                        child: String = "agent:main:subagent:child", run: String = "child-run",
                        parent: String = "agent:main:conversation", parentRun: String = "parent-run",
                        observer: String = "observer") -> OpenClawEvent {
        OpenClawEvent(event: kind, sessionKey: child, observerId: observer, eventSequence: sequence,
                      runId: run, parentSessionKey: parent, parentRunId: parentRun)
    }
}
