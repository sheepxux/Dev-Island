import Foundation
import XCTest
@testable import IslandCore

final class LocalAgentConnectorReceiptTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)
    private let origin = LocalAgentRuntimeOrigin(pid: 42, processStartMicroseconds: 100_000_000)

    private func event(_ action: LocalAgentEvent.Action, session: String = "first",
                       turn: String? = "turn-a", origin: LocalAgentRuntimeOrigin? = nil) -> LocalAgentEvent {
        LocalAgentEvent(sessionId: session, generationId: turn,
                        rejectsSupersededGenerationRestart: true,
                        runtimeOrigin: origin, action: action)
    }

    private func row(_ receipt: LocalAgentConnectorReceipt, session: String = "first",
                     file: StaticString = #filePath, line: UInt = #line) throws -> LocalAgentConnectorRow {
        try XCTUnwrap(receipt.rows.first { $0.task.id == session }, file: file, line: line)
    }

    private func assertMatchingOwners(_ receipt: LocalAgentConnectorReceipt,
                                      file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(receipt.rows.map(\.task), receipt.tasks, file: file, line: line)
        XCTAssertEqual(Set(receipt.rows.map { $0.task.identity }).count, receipt.rows.count,
                       file: file, line: line)
        XCTAssertLessThanOrEqual(receipt.rows.count, LocalAgentConnector.maximumSessions,
                                 file: file, line: line)
    }

    func testLaterPublicationCarriesEveryOwnersLatestMetadata() async throws {
        let connector = LocalAgentConnector(descriptor: .hermes)
        let initial = await connector.applyWithReceipt(event(.running, origin: origin), now: start)
        _ = await connector.applyWithReceipt(event(.running, session: "second"), now: start)

        // The consumer may receive this publication after the next one. The
        // later full snapshot must carry first's new metadata, not only second's.
        let delayed = await connector.applyWithReceipt(
            event(.running, turn: "turn-b", origin: origin), now: start.addingTimeInterval(1))
        let deliveredFirst = await connector.applyWithReceipt(
            event(.waiting(phase: "Approval", message: nil), session: "second"),
            now: start.addingTimeInterval(2))

        let latestFirst = try row(deliveredFirst)
        let delayedFirst = try row(delayed)
        XCTAssertGreaterThan(deliveredFirst.publicationRevision, delayed.publicationRevision)
        XCTAssertEqual(latestFirst.task, delayedFirst.task)
        XCTAssertEqual(latestFirst.acceptedRevision, delayedFirst.acceptedRevision)
        XCTAssertEqual(latestFirst.generationID, "turn-b")
        XCTAssertEqual(latestFirst.runtimeOrigin, origin)
        XCTAssertEqual(latestFirst.action, .running)
        XCTAssertEqual(try row(deliveredFirst, session: "second").task.status, .waiting)
        XCTAssertEqual(try row(initial).generationID, "turn-a", "Earlier receipts remain immutable")
        XCTAssertGreaterThan(latestFirst.acceptedRevision, try row(initial).acceptedRevision)
        assertMatchingOwners(deliveredFirst)
    }

    func testRejectedSupersededEventsPreserveAcceptedRowAndOrigin() async throws {
        let connector = LocalAgentConnector(descriptor: .hermes)
        _ = await connector.applyWithReceipt(event(.running, origin: origin), now: start)
        let newerOrigin = LocalAgentRuntimeOrigin(pid: 43, processStartMicroseconds: 200_000_000)
        _ = await connector.applyWithReceipt(
            event(.running, turn: "turn-b", origin: newerOrigin), now: start.addingTimeInterval(1))
        let current = await connector.applyWithReceipt(
            event(.waiting(phase: "Approval", message: nil), turn: "turn-b", origin: newerOrigin),
            now: start.addingTimeInterval(2))
        let expected = try row(current)
        var publication = current.publicationRevision

        let staleActions: [LocalAgentEvent.Action] = [
            .running, .waiting(phase: "Old approval", message: nil),
            .completed(phase: nil), .failed(phase: "Old failure")
        ]
        for action in staleActions {
            let rejected = await connector.applyWithReceipt(event(action, origin: origin),
                                                            now: start.addingTimeInterval(3))
            let actual = try row(rejected)
            XCTAssertFalse(rejected.acceptedMutation)
            XCTAssertGreaterThan(rejected.publicationRevision, publication)
            XCTAssertEqual(actual.task, expected.task)
            XCTAssertEqual(actual.acceptedRevision, expected.acceptedRevision)
            XCTAssertEqual(actual.generationID, expected.generationID)
            XCTAssertEqual(actual.action, expected.action)
            XCTAssertEqual(actual.runtimeOrigin, newerOrigin)
            assertMatchingOwners(rejected)
            publication = rejected.publicationRevision
        }
    }

    func testNoopAndInvalidReceiptsDoNotRewriteAcceptedMetadata() async throws {
        let connector = LocalAgentConnector(descriptor: .hermes)
        let accepted = await connector.applyWithReceipt(event(.running, origin: origin), now: start)
        let expected = try row(accepted)
        let ignored = event(.ignored, turn: "unaccepted-turn")
        let invalid = event(.running, session: " ", turn: "invalid-turn")
        var publication = accepted.publicationRevision

        let inputs: [LocalAgentEvent?] = [nil, ignored, invalid]
        for input in inputs {
            let receipt = await connector.applyWithReceipt(input, now: start.addingTimeInterval(1))
            let actual = try row(receipt)
            XCTAssertFalse(receipt.acceptedMutation)
            XCTAssertGreaterThan(receipt.publicationRevision, publication)
            XCTAssertEqual(actual.task, expected.task)
            XCTAssertEqual(actual.acceptedRevision, expected.acceptedRevision)
            XCTAssertEqual(actual.generationID, expected.generationID)
            XCTAssertEqual(actual.runtimeOrigin, origin)
            assertMatchingOwners(receipt)
            publication = receipt.publicationRevision
        }
    }

    func testAcceptedUnscopedRunningClearsPreviousTurnAndOriginEvenAtSameTimestamp() async throws {
        let connector = LocalAgentConnector(descriptor: .hermes)
        let scoped = await connector.applyWithReceipt(event(.running, origin: origin), now: start)
        let unscoped = await connector.applyWithReceipt(event(.running, turn: nil), now: start)
        let actual = try row(unscoped)

        XCTAssertTrue(unscoped.acceptedMutation)
        XCTAssertEqual(actual.task, try row(scoped).task,
                       "Visually identical work still changes its accepted correlation evidence")
        XCTAssertGreaterThan(actual.acceptedRevision, try row(scoped).acceptedRevision)
        XCTAssertNil(actual.generationID)
        XCTAssertNil(actual.runtimeOrigin)
        XCTAssertEqual(actual.action, .running)
    }

    func testWaitingFirstUsesItsAcceptedGenerationRatherThanPriorRunningGeneration() async throws {
        let connector = LocalAgentConnector(descriptor: .hermes)
        _ = await connector.applyWithReceipt(event(.running, origin: origin), now: start)
        let waiting = await connector.applyWithReceipt(
            event(.waiting(phase: "Approval", message: nil), turn: "turn-b"),
            now: start.addingTimeInterval(1))
        let actual = try row(waiting)

        XCTAssertTrue(waiting.acceptedMutation)
        XCTAssertEqual(actual.generationID, "turn-b")
        XCTAssertNil(actual.runtimeOrigin, "A later event cannot borrow the previous process provenance")
        XCTAssertEqual(actual.task.status, .waiting)
        XCTAssertEqual(actual.action, .waiting(phase: "Approval", message: nil))
    }

    func testRepeatedRunningAndApprovalResumeAdvanceAcceptedRevisionWithoutChangingTurn() async throws {
        let connector = LocalAgentConnector(descriptor: .hermes)
        var previous: UInt64 = 0
        let actions: [LocalAgentEvent.Action] = [
            .running, .running, .waiting(phase: "Approval", message: nil),
            .running, .completed(phase: nil)
        ]
        var last: LocalAgentConnectorReceipt?
        for (index, action) in actions.enumerated() {
            let receipt = await connector.applyWithReceipt(event(action, origin: origin),
                                                           now: start.addingTimeInterval(Double(index)))
            let actual = try row(receipt)
            XCTAssertTrue(receipt.acceptedMutation)
            XCTAssertGreaterThan(actual.acceptedRevision, previous)
            XCTAssertEqual(actual.generationID, "turn-a")
            XCTAssertEqual(actual.runtimeOrigin, origin)
            XCTAssertEqual(actual.action, action)
            previous = actual.acceptedRevision
            last = receipt
        }
        let lateResume = await connector.applyWithReceipt(event(.running, origin: origin),
                                                          now: start.addingTimeInterval(5))
        XCTAssertFalse(lateResume.acceptedMutation)
        XCTAssertEqual(try row(lateResume).acceptedRevision, previous)
        XCTAssertEqual(lateResume.tasks, try XCTUnwrap(last).tasks)
    }

    func testFinalizeDropsMetadataAndLaterSameSessionGetsFreshReceipt() async throws {
        let connector = LocalAgentConnector(descriptor: .hermes)
        let initial = await connector.applyWithReceipt(event(.running, origin: origin), now: start)
        let removed = await connector.applyWithReceipt(event(.sessionEnd), now: start.addingTimeInterval(1))
        XCTAssertTrue(removed.acceptedMutation)
        XCTAssertTrue(removed.rows.isEmpty)
        XCTAssertTrue(removed.tasks.isEmpty)

        let duplicate = await connector.applyWithReceipt(event(.sessionEnd), now: start.addingTimeInterval(2))
        XCTAssertFalse(duplicate.acceptedMutation)
        XCTAssertGreaterThan(duplicate.publicationRevision, removed.publicationRevision)
        let fresh = await connector.applyWithReceipt(event(.running, turn: nil),
                                                     now: start.addingTimeInterval(3))
        XCTAssertGreaterThan(try row(fresh).acceptedRevision, try row(initial).acceptedRevision)
        XCTAssertNil(try row(fresh).generationID)
        XCTAssertNil(try row(fresh).runtimeOrigin)
        assertMatchingOwners(fresh)
    }

    func testTTLPruningPublishesRemovalWithoutRetainingCorrelationMetadata() async throws {
        let connector = LocalAgentConnector(descriptor: .hermes)
        let old = await connector.applyWithReceipt(event(.completed(phase: nil), origin: origin), now: start)
        let survivorTime = start.addingTimeInterval(LocalAgentConnector.finishedTTL - 1)
        let both = await connector.applyWithReceipt(event(.running, session: "second"), now: survivorTime)
        let survivor = try row(both, session: "second")
        let expiredAt = start.addingTimeInterval(LocalAgentConnector.finishedTTL)
        let pruned = await connector.applyWithReceipt(nil, now: expiredAt)

        XCTAssertFalse(pruned.acceptedMutation, "Maintenance is not accepted event evidence")
        XCTAssertGreaterThan(pruned.publicationRevision, both.publicationRevision)
        XCTAssertEqual(pruned.tasks.map(\.id), ["second"])
        XCTAssertEqual(try row(pruned, session: "second").acceptedRevision, survivor.acceptedRevision)
        assertMatchingOwners(pruned)
        let fresh = await connector.applyWithReceipt(event(.running, turn: nil), now: expiredAt)
        XCTAssertGreaterThan(try row(fresh).acceptedRevision, try row(old).acceptedRevision)
        XCTAssertNil(try row(fresh).generationID)
        XCTAssertNil(try row(fresh).runtimeOrigin)

        let allExpired = await connector.applyWithReceipt(nil,
            now: expiredAt.addingTimeInterval(LocalAgentConnector.staleTTL))
        XCTAssertTrue(allExpired.rows.isEmpty)
        XCTAssertTrue(allExpired.tasks.isEmpty)
    }

    func testCapacityEvictionKeepsOnlyMatchingBoundedOwnerMetadata() async throws {
        let connector = LocalAgentConnector(descriptor: .hermes)
        var latest: LocalAgentConnectorReceipt?
        for index in 0...LocalAgentConnector.maximumSessions {
            let receipt = await connector.applyWithReceipt(
                event(.running, session: "session-\(index)", origin: origin),
                now: start.addingTimeInterval(Double(index)))
            assertMatchingOwners(receipt)
            latest = receipt
        }
        let bounded = try XCTUnwrap(latest)
        XCTAssertEqual(bounded.rows.count, LocalAgentConnector.maximumSessions)
        XCTAssertFalse(bounded.rows.contains { $0.task.id == "session-0" })
        let fresh = await connector.applyWithReceipt(event(.running, session: "session-0", turn: nil),
            now: start.addingTimeInterval(Double(LocalAgentConnector.maximumSessions + 1)))
        XCTAssertNil(try row(fresh, session: "session-0").generationID)
        XCTAssertNil(try row(fresh, session: "session-0").runtimeOrigin)
        assertMatchingOwners(fresh)
    }
}
