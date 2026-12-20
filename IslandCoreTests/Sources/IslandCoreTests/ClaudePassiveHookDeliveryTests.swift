import Foundation
import XCTest
@testable import IslandCore

final class ClaudePassiveHookDeliveryTests: XCTestCase {
    func testQueuedParentStartAndMultipleChildrenReachRealConnectorInOrder() async throws {
        try await withHeldDelivery { fixture in
            try await fixture.enqueue(.sessionStart)
            try await fixture.enqueue(.subagentStart, child: "first-child")
            try await fixture.enqueue(.subagentStart, child: "second-child")

            let tasks = try await fixture.flush()
            let owner = try XCTUnwrap(tasks.first { $0.id == "owner" })
            XCTAssertEqual(owner.status, .running)
            let children = tasks.filter { $0.parentIdentity == owner.identity }
            XCTAssertEqual(children.count, 2)
            XCTAssertTrue(children.allSatisfy { $0.status == .running })
            let events = await fixture.probe.eventsForOwner()
            XCTAssertEqual(events.count, 3)
            XCTAssertEqual(events.compactMap { $0.subagentActivity?.agentId }, [
                "first-child", "second-child",
            ])
        }
    }

    func testAQueuedPromptThatTitlesItsSessionIsNotReplacedByTheNextEvent() async throws {
        try await withHeldDelivery { fixture in
            let prompt = try XCTUnwrap(ClaudeCodeEvent(
                hookEventName: .userPromptSubmit, sessionId: "owner", prompt: "Fix the login bug"
            ).normalized)
            let stop = try XCTUnwrap(ClaudeCodeEvent(hookEventName: .stop, sessionId: "owner").normalized)
            await fixture.delivery.enqueuePassive(source: ClaudePassiveDeliveryFixture.source, event: prompt)
            await fixture.delivery.enqueuePassive(source: ClaudePassiveDeliveryFixture.source, event: stop)

            let tasks = try await fixture.flush()
            let owner = try XCTUnwrap(tasks.first { $0.id == "owner" })
            XCTAssertEqual(owner.sessionTitle?.text, "Fix the login bug",
                           "the title is taken once, so the event that carries it must arrive")
            XCTAssertEqual(owner.status, .completed)
            let events = await fixture.probe.eventsForOwner()
            XCTAssertEqual(events.map(\.action), [.running, .completed(phase: nil)])
        }
    }

    func testQueuedParentEndCannotBeReplacedByChildStop() async throws {
        try await withHeldDelivery { fixture in
            await fixture.seedOwnerAndChild()
            try await fixture.enqueue(.sessionEnd)
            try await fixture.enqueue(.subagentStop, child: "child")

            let tasks = try await fixture.flush()
            XCTAssertTrue(tasks.isEmpty)
            let events = await fixture.probe.eventsForOwner()
            XCTAssertEqual(events.map(\.action), [.sessionEnd, .ignored])
        }
    }

    func testQueuedChildStartMustArriveBeforeItsStop() async throws {
        try await withHeldDelivery { fixture in
            _ = await fixture.connector.apply(ClaudeCodeEvent(
                hookEventName: .sessionStart, sessionId: "owner"
            ), now: ClaudePassiveDeliveryFixture.now)
            try await fixture.enqueue(.subagentStart, child: "child")
            try await fixture.enqueue(.subagentStop, child: "child")

            let tasks = try await fixture.flush()
            XCTAssertEqual(tasks.first { $0.id == "owner" }?.status, .running)
            let child = try XCTUnwrap(tasks.first { $0.parentIdentity != nil })
            XCTAssertEqual(child.status, .completed)
            let events = await fixture.probe.eventsForOwner()
            XCTAssertEqual(events.compactMap { $0.subagentActivity?.kind }, [
                .started, .responseFinished,
            ])
        }
    }

    func testIgnoredNotificationCannotEraseQueuedParentStart() async throws {
        try await withHeldDelivery { fixture in
            try await fixture.enqueue(.sessionStart)
            try await fixture.enqueue(.notification, notification: "auth_success")

            let tasks = try await fixture.flush()
            XCTAssertEqual(tasks.map(\.id), ["owner"])
            XCTAssertEqual(tasks.first?.status, .running)
            let events = await fixture.probe.eventsForOwner()
            XCTAssertEqual(events.map(\.action), [.running, .ignored])
        }
    }

    func testPassiveStateCannotOvertakeActionBarrierForSameOwner() async throws {
        try await withHeldDelivery { fixture in
            try await fixture.enqueue(.sessionStart)
            let waiting = try XCTUnwrap(ClaudeCodeEvent(
                hookEventName: .permissionRequest, sessionId: "owner", toolName: "Bash"
            ).normalized)
            let action = Task {
                await fixture.delivery.deliverBeforeAction(
                    source: ClaudePassiveDeliveryFixture.source, event: waiting
                )
            }
            try await awaitClaudeDelivery {
                await fixture.delivery.queuedActionBarrierCount(
                    source: ClaudePassiveDeliveryFixture.source
                ) == 1
            }
            try await fixture.enqueue(.stop)

            let tasks = try await fixture.flush()
            let actionDelivered = await action.value
            XCTAssertTrue(actionDelivered)
            XCTAssertEqual(tasks.first?.status, .completed)
            let events = await fixture.probe.eventsForOwner()
            XCTAssertEqual(events.map(\.action), [
                .running, waiting.action, .completed(phase: nil),
            ])
        }
    }

    func testQueuedEndBeforeRestartClearsPreviousChildren() async throws {
        try await withHeldDelivery { fixture in
            await fixture.seedOwnerAndChild()
            try await fixture.enqueue(.sessionEnd)
            try await fixture.enqueue(.sessionStart)

            let tasks = try await fixture.flush()
            XCTAssertEqual(tasks.map(\.id), ["owner"])
            XCTAssertEqual(tasks.first?.status, .running)
            let events = await fixture.probe.eventsForOwner()
            XCTAssertEqual(events.map(\.action), [.sessionEnd, .running])
        }
    }

    func testPassiveStateCannotOvertakeAnotherSession() async throws {
        try await withHeldDelivery { fixture in
            try await fixture.enqueue(.sessionStart)
            try await fixture.enqueue(.sessionStart, owner: "other-owner")
            try await fixture.enqueue(.stop)

            let tasks = try await fixture.flush()
            XCTAssertEqual(tasks.first { $0.id == "owner" }?.status, .completed)
            XCTAssertEqual(tasks.first { $0.id == "other-owner" }?.status, .running)
            let events = await fixture.probe.lifecycleEvents()
            XCTAssertEqual(events.map(\.sessionId), ["owner", "other-owner", "owner"])
        }
    }

    func testVersionedStartsSurviveToRejectSupersededStop() async throws {
        try await withHeldDelivery { fixture in
            for event in [
                LocalAgentEvent(sessionId: "owner", generationId: "old", action: .running),
                LocalAgentEvent(sessionId: "owner", generationId: "new", action: .running),
                LocalAgentEvent(sessionId: "owner", generationId: "old", action: .completed(phase: nil)),
            ] {
                await fixture.delivery.enqueuePassive(
                    source: ClaudePassiveDeliveryFixture.source, event: event
                )
            }

            let tasks = try await fixture.flush()
            XCTAssertEqual(tasks.first?.status, .running)
            let events = await fixture.probe.eventsForOwner()
            XCTAssertEqual(events.map(\.generationId), ["old", "new", "old"])
        }
    }

    private func withHeldDelivery(
        _ body: (ClaudePassiveDeliveryFixture) async throws -> Void
    ) async throws {
        let fixture = ClaudePassiveDeliveryFixture()
        do {
            await fixture.delivery.enqueuePassive(
                source: ClaudePassiveDeliveryFixture.source,
                event: LocalAgentEvent(sessionId: ClaudePassiveDeliveryFixture.gateID, action: .ignored)
            )
            try await awaitClaudeDelivery { await fixture.probe.isHeld }
            try await body(fixture)
        } catch {
            await fixture.close()
            throw error
        }
        await fixture.close()
    }
}

private struct ClaudePassiveDeliveryFixture: Sendable {
    static let source = "claude-code"
    static let gateID = "delivery-gate"
    static let flushID = "delivery-flush"
    static let now = Date(timeIntervalSince1970: 100_000)

    let connector: LocalAgentConnector
    let probe: ClaudePassiveDeliveryProbe
    let delivery: LocalHookEventDelivery

    init() {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let probe = ClaudePassiveDeliveryProbe(connector: connector)
        self.connector = connector
        self.probe = probe
        self.delivery = LocalHookEventDelivery(
            onEvent: { _, event in await probe.handle(event) },
            isLive: { true }
        )
    }

    func enqueue(
        _ kind: ClaudeCodeEvent.Kind,
        owner: String = "owner",
        child: String? = nil,
        notification: String? = nil
    ) async throws {
        let event = try XCTUnwrap(ClaudeCodeEvent(
            hookEventName: kind, sessionId: owner,
            notificationType: notification, agentId: child, agentType: child == nil ? nil : "Explore"
        ).normalized)
        await delivery.enqueuePassive(source: Self.source, event: event)
    }

    func seedOwnerAndChild() async {
        _ = await connector.apply(ClaudeCodeEvent(
            hookEventName: .sessionStart, sessionId: "owner"
        ), now: Self.now)
        _ = await connector.apply(ClaudeCodeEvent(
            hookEventName: .subagentStart, sessionId: "owner", agentId: "child", agentType: "Explore"
        ), now: Self.now)
    }

    func flush() async throws -> [AgentTask] {
        await delivery.enqueuePassive(
            source: Self.source,
            event: LocalAgentEvent(sessionId: Self.flushID, action: .ignored)
        )
        await probe.release()
        try await awaitClaudeDelivery { await probe.didFlush }
        return await probe.latestTasks
    }

    func close() async {
        await probe.release()
        await delivery.stop()
    }
}

private actor ClaudePassiveDeliveryProbe {
    let connector: LocalAgentConnector
    private var heldContinuation: CheckedContinuation<Void, Never>?
    private var isReleased = false
    private var delivered: [LocalAgentEvent] = []
    private(set) var isHeld = false
    private(set) var latestTasks: [AgentTask] = []
    var didFlush: Bool { delivered.last?.sessionId == ClaudePassiveDeliveryFixture.flushID }

    init(connector: LocalAgentConnector) { self.connector = connector }

    func handle(_ event: LocalAgentEvent) async {
        if event.sessionId == ClaudePassiveDeliveryFixture.gateID, !isReleased {
            isHeld = true
            await withCheckedContinuation { heldContinuation = $0 }
        }
        latestTasks = await connector.apply(event, now: ClaudePassiveDeliveryFixture.now)
        delivered.append(event)
    }

    func release() {
        isReleased = true
        heldContinuation?.resume()
        heldContinuation = nil
    }

    func eventsForOwner() -> [LocalAgentEvent] {
        delivered.filter { $0.sessionId == "owner" }
    }

    func lifecycleEvents() -> [LocalAgentEvent] {
        delivered.filter {
            $0.sessionId != ClaudePassiveDeliveryFixture.gateID
                && $0.sessionId != ClaudePassiveDeliveryFixture.flushID
        }
    }
}

private func awaitClaudeDelivery(
    _ condition: @Sendable () async -> Bool
) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while !(await condition()) {
        guard ContinuousClock.now < deadline else {
            throw ClaudePassiveDeliveryTimeout()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

private struct ClaudePassiveDeliveryTimeout: Error {}
