import Foundation
import XCTest
@testable import IslandCore

final class HermesHookReconciliationPolicyTests: XCTestCase {
    private let epoch: UInt64 = 1
    private let identity = TaskIdentity(source: "hermes", id: "session")
    private let origin = LocalAgentRuntimeOrigin(pid: 42, processStartMicroseconds: 100_000_000)
    private let backend = HermesRuntimeBackendIdentity(pid: 42, processStartMicroseconds: 100_000_000, port: 1234)

    private func row(revision: UInt64 = 1, turn: String? = "turn", session: String = "session",
                     status: TaskStatus = .running, hasOrigin: Bool = true) -> LocalAgentConnectorRow {
        let action: LocalAgentEvent.Action
        switch status {
        case .running: action = .running
        case .waiting: action = .waiting(phase: "Approval", message: nil)
        case .completed: action = .completed(phase: nil)
        case .failed: action = .failed(phase: "Failed")
        }
        let date = Date(timeIntervalSince1970: 1_000)
        let task = AgentTask(id: session, source: "hermes", title: "Hermes", status: status,
                             createdAt: date, updatedAt: date, taskURL: "")
        return LocalAgentConnectorRow(task: task, acceptedRevision: revision, generationID: turn,
                                      action: action, runtimeOrigin: hasOrigin ? origin : nil)
    }

    private func sample(_ status: HermesDesktopRuntimeSession.Status?, lease: String = "lease",
                        supported: Bool = true) -> HermesRuntimeSample {
        let runtime = HermesRuntimeIdentity(backend: backend, leaseID: lease, runtimeID: "runtime", sessionID: identity.id)
        let rows = status.map { [HermesRuntimeObservation(identity: runtime, status: $0)] } ?? []
        return HermesRuntimeSample(backend: backend, rows: rows, stableLeaseIdentities: [runtime],
                                   supportsHookReconciliation: supported, recoverySessions: [])
    }

    private func accept(_ rows: [LocalAgentConnectorRow], into policy: inout HermesHookReconciliationPolicy,
                        at now: ContinuousClock.Instant, sequence: UInt64 = 0, epoch: UInt64 = 1) {
        policy.accept(rows, rawSequences: [identity: sequence], epoch: epoch, canEnroll: true, now: now)
    }

    @discardableResult
    private func read(_ sample: HermesRuntimeSample?, using policy: inout HermesHookReconciliationPolicy,
                      at now: ContinuousClock.Instant, completedAt: ContinuousClock.Instant? = nil,
                      sequence: UInt64 = 0, epoch: UInt64 = 1, operation: UUID = UUID(),
                      file: StaticString = #filePath, line: UInt = #line) -> [HermesHookReconciliationPolicy.ReadTicket] {
        let tickets = policy.beginRead(operationID: operation, now: now, pending: [], blocked: [])
        XCTAssertEqual(tickets.count, 1, file: file, line: line)
        policy.apply(sample, tickets: tickets, rawSequences: [identity: sequence], pending: [], blocked: [],
                     epoch: epoch, now: completedAt ?? now)
        return tickets
    }

    func testLegacyAndUnscopedRowsNeverEnroll() {
        var policy = HermesHookReconciliationPolicy()
        let now = ContinuousClock().now
        accept([row(hasOrigin: false), row(turn: nil, session: "no-turn"),
                row(session: "waiting", status: .waiting), row(session: "done", status: .completed)],
               into: &policy, at: now)
        XCTAssertFalse(policy.hasCandidates)
        XCTAssertEqual(policy.ledgerCount, 0)
        XCTAssertNil(policy.nextDue(now: now))
    }

    func testInitialIdleStopsAfterThreeReadsAndSameTurnCannotReopenEnrollment() {
        var policy = HermesHookReconciliationPolicy()
        let start = ContinuousClock().now
        accept([row()], into: &policy, at: start)
        for offset in [0, 15, 30] {
            read(sample(.idle), using: &policy, at: start.advanced(by: .seconds(offset)))
            XCTAssertFalse(policy.isWithdrawn(row().task, epoch: epoch))
        }
        XCTAssertFalse(policy.hasCandidates)
        accept([row(revision: 2)], into: &policy, at: start.advanced(by: .seconds(45)))
        XCTAssertFalse(policy.hasCandidates)
        XCTAssertEqual(policy.attempts(for: identity, turnID: "turn"), 3)
        accept([row(revision: 3, turn: "next")], into: &policy, at: start.advanced(by: .seconds(45)))
        XCTAssertTrue(policy.hasCandidates)
    }

    func testIdleConfirmationStartsFifteenSecondsAfterFirstReadFinishes() {
        var policy = HermesHookReconciliationPolicy()
        let start = ContinuousClock().now
        let original = row()
        accept([original], into: &policy, at: start)
        read(sample(.working), using: &policy, at: start)
        read(sample(.idle), using: &policy, at: start.advanced(by: .seconds(30)),
             completedAt: start.advanced(by: .seconds(33)))
        XCTAssertFalse(policy.isWithdrawn(original.task, epoch: epoch))
        XCTAssertEqual(policy.nextDue(now: start.advanced(by: .seconds(47))), start.advanced(by: .seconds(48)))
        XCTAssertTrue(policy.beginRead(operationID: UUID(), now: start.advanced(by: .seconds(47)),
                                       pending: [], blocked: []).isEmpty)
        read(sample(.idle), using: &policy, at: start.advanced(by: .seconds(48)))
        XCTAssertTrue(policy.isWithdrawn(original.task, epoch: epoch))
        XCTAssertFalse(policy.hasCandidates)
        XCTAssertNil(policy.nextDue(now: start.advanced(by: .seconds(90))))
        XCTAssertFalse(policy.isWithdrawn(original.task, epoch: epoch + 1))
        XCTAssertEqual(original.task.status, .running)
        XCTAssertEqual(original.task.updatedAt, Date(timeIntervalSince1970: 1_000))
    }

    func testWorkingBreaksIdleStreakAndRepeatedOperationIsNotConfirmation() {
        var policy = HermesHookReconciliationPolicy()
        let start = ContinuousClock().now
        accept([row()], into: &policy, at: start)
        read(sample(.starting), using: &policy, at: start)
        read(sample(.idle), using: &policy, at: start.advanced(by: .seconds(30)))
        read(sample(.working), using: &policy, at: start.advanced(by: .seconds(45)))
        let operation = UUID()
        read(sample(.idle), using: &policy, at: start.advanced(by: .seconds(75)), operation: operation)
        read(sample(.idle), using: &policy, at: start.advanced(by: .seconds(90)), operation: operation)
        XCTAssertFalse(policy.isWithdrawn(row().task, epoch: epoch))
        read(sample(.idle), using: &policy, at: start.advanced(by: .seconds(105)))
        XCTAssertTrue(policy.isWithdrawn(row().task, epoch: epoch))
    }

    func testRawReceiptInvalidatesReadButRejectedEventDoesNotRevealExistingOverlay() {
        var policy = HermesHookReconciliationPolicy()
        let start = ContinuousClock().now
        let original = row()
        accept([original], into: &policy, at: start)
        read(sample(.working), using: &policy, at: start)
        read(sample(.idle), using: &policy, at: start.advanced(by: .seconds(30)))
        let held = policy.beginRead(operationID: UUID(), now: start.advanced(by: .seconds(45)), pending: [], blocked: [])
        policy.receiveRaw(for: identity, sequence: 1)
        policy.apply(sample(.idle), tickets: held, rawSequences: [identity: 1], pending: [], blocked: [],
                     epoch: epoch, now: start.advanced(by: .seconds(45)))
        XCTAssertFalse(policy.isWithdrawn(original.task, epoch: epoch))
        // Rejected T0 is represented by unchanged accepted row metadata.
        accept([original], into: &policy, at: start.advanced(by: .seconds(45)), sequence: 1)
        read(sample(.idle), using: &policy, at: start.advanced(by: .seconds(60)), sequence: 1)
        XCTAssertFalse(policy.isWithdrawn(original.task, epoch: epoch))
        read(sample(.idle), using: &policy, at: start.advanced(by: .seconds(75)), sequence: 1)
        XCTAssertTrue(policy.isWithdrawn(original.task, epoch: epoch))
        policy.receiveRaw(for: identity, sequence: 2)
        accept([original, row(session: "unrelated", hasOrigin: false)], into: &policy,
               at: start.advanced(by: .seconds(90)), sequence: 2)
        XCTAssertTrue(policy.isWithdrawn(original.task, epoch: epoch))
        accept([row(revision: 2, turn: "next")], into: &policy,
               at: start.advanced(by: .seconds(90)), sequence: 2)
        XCTAssertFalse(policy.isWithdrawn(row(revision: 2, turn: "next").task, epoch: epoch))
        read(sample(.idle), using: &policy, at: start.advanced(by: .seconds(90)), sequence: 2)
        XCTAssertTrue(policy.overlays.isEmpty, "A new turn must establish its own working witness")
    }

    func testUnavailableAndIdleShareThreeRecoveryReadsWithoutReusingWitness() {
        var policy = HermesHookReconciliationPolicy()
        let start = ContinuousClock().now
        accept([row()], into: &policy, at: start)
        read(sample(.working), using: &policy, at: start)
        read(nil, using: &policy, at: start.advanced(by: .seconds(30)))
        XCTAssertEqual(policy.nextDue(now: start.advanced(by: .seconds(30))), start.advanced(by: .seconds(45)))
        read(sample(.idle), using: &policy, at: start.advanced(by: .seconds(45)))
        XCTAssertEqual(policy.nextDue(now: start.advanced(by: .seconds(45))), start.advanced(by: .seconds(75)))
        read(nil, using: &policy, at: start.advanced(by: .seconds(75)))
        XCTAssertEqual(policy.nextDue(now: start.advanced(by: .seconds(75))), start.advanced(by: .seconds(135)))
        read(sample(.idle), using: &policy, at: start.advanced(by: .seconds(135)))
        XCTAssertFalse(policy.hasCandidates)
        XCTAssertTrue(policy.overlays.isEmpty)
        XCTAssertEqual(policy.attempts(for: identity, turnID: "turn"), 5)
    }

    func testAbsenceReplacementAndUnsupportedOwnerNeverWithdrawHookRow() {
        let start = ContinuousClock().now
        let observations = [sample(nil), sample(.idle, lease: "replacement"), sample(.idle, supported: false)]
        for observation in observations {
            var policy = HermesHookReconciliationPolicy()
            accept([row()], into: &policy, at: start)
            read(sample(.working), using: &policy, at: start)
            read(observation, using: &policy, at: start.advanced(by: .seconds(30)))
            XCTAssertFalse(policy.hasCandidates)
            XCTAssertTrue(policy.overlays.isEmpty)
        }
    }

    func testWaitingAndUnresolvedApprovalStopObservation() {
        let start = ContinuousClock().now
        var policy = HermesHookReconciliationPolicy()
        accept([row()], into: &policy, at: start)
        read(sample(.working), using: &policy, at: start)
        read(sample(.waiting), using: &policy, at: start.advanced(by: .seconds(30)))
        XCTAssertFalse(policy.hasCandidates)
        accept([row(revision: 2)], into: &policy, at: start.advanced(by: .seconds(45)))
        XCTAssertTrue(policy.beginRead(operationID: UUID(), now: start.advanced(by: .seconds(45)),
                                       pending: [], blocked: [identity]).isEmpty)
        XCTAssertFalse(policy.hasCandidates)
        XCTAssertEqual(policy.attempts(for: identity, turnID: "turn"), 2)
        XCTAssertTrue(policy.overlays.isEmpty)
    }

    func testSleepRequiresNewWitnessAndKeepsOriginalDeadline() {
        var policy = HermesHookReconciliationPolicy()
        let start = ContinuousClock().now
        accept([row()], into: &policy, at: start)
        read(sample(.working), using: &policy, at: start)
        policy.sleep()
        policy.wake(epoch: 2, rawSequences: [:], canEnroll: true, now: start.advanced(by: .seconds(30)))
        read(sample(.idle), using: &policy, at: start.advanced(by: .seconds(30)), epoch: 2)
        XCTAssertTrue(policy.overlays.isEmpty)
        XCTAssertEqual(policy.attempts(for: identity, turnID: "turn"), 2)
        policy.sleep()
        policy.wake(epoch: 3, rawSequences: [:], canEnroll: true,
                    now: start.advanced(by: HermesHookReconciliationPolicy.maximumDuration))
        XCTAssertFalse(policy.hasCandidates)
        accept([row(revision: 2)], into: &policy,
               at: start.advanced(by: HermesHookReconciliationPolicy.maximumDuration), epoch: 3)
        XCTAssertFalse(policy.hasCandidates, "Wake or repeated activity must not reset this turn's deadline")
    }

    func testSleepClearsRetiredOverlayWithoutSchedulingIdleWatcher() {
        var policy = HermesHookReconciliationPolicy()
        let start = ContinuousClock().now
        accept([row()], into: &policy, at: start)
        read(sample(.working), using: &policy, at: start)
        read(sample(.idle), using: &policy, at: start.advanced(by: .seconds(30)))
        read(sample(.idle), using: &policy, at: start.advanced(by: .seconds(45)))
        XCTAssertFalse(policy.hasCandidates)
        policy.sleep()
        policy.wake(epoch: 2, rawSequences: [:], canEnroll: true, now: start.advanced(by: .seconds(60)))
        XCTAssertTrue(policy.overlays.isEmpty)
        XCTAssertFalse(policy.hasCandidates)
        XCTAssertNil(policy.nextDue(now: start.advanced(by: .seconds(60))))
    }

    func testSupersededAttemptsExhaustBudgetAndCannotReopenSameTurn() {
        var policy = HermesHookReconciliationPolicy()
        let start = ContinuousClock().now
        accept([row()], into: &policy, at: start)
        read(sample(.working), using: &policy, at: start)
        var now = start.advanced(by: .seconds(30))
        for attempt in 1..<HermesHookReconciliationPolicy.maximumAttempts {
            let tickets = policy.beginRead(operationID: UUID(), now: now, pending: [], blocked: [])
            XCTAssertEqual(tickets.count, 1)
            let sequence = UInt64(attempt)
            policy.receiveRaw(for: identity, sequence: sequence)
            policy.apply(nil, tickets: tickets, rawSequences: [identity: sequence], pending: [], blocked: [],
                         epoch: epoch, now: now)
            now = now.advanced(by: .seconds(15))
        }
        XCTAssertEqual(policy.attempts(for: identity, turnID: "turn"), HermesHookReconciliationPolicy.maximumAttempts)
        XCTAssertFalse(policy.hasCandidates)
        policy.invalidate()
        accept([row(revision: 2)], into: &policy, at: now, sequence: 1_000, epoch: 2)
        XCTAssertFalse(policy.hasCandidates)
        XCTAssertTrue(policy.overlays.isEmpty)
    }

    func testLedgerSaturationRejectsNewTurnWithoutEvictingOldBudget() {
        var policy = HermesHookReconciliationPolicy()
        let now = ContinuousClock().now
        for index in 0..<HermesHookReconciliationPolicy.maximumLedgerEntries {
            accept([row(revision: UInt64(index + 1), turn: "turn-\(index)")], into: &policy, at: now)
        }
        XCTAssertEqual(policy.ledgerCount, HermesHookReconciliationPolicy.maximumLedgerEntries)
        accept([row(revision: UInt64(HermesHookReconciliationPolicy.maximumLedgerEntries + 1), turn: "overflow")],
               into: &policy, at: now)
        XCTAssertEqual(policy.ledgerCount, HermesHookReconciliationPolicy.maximumLedgerEntries)
        XCTAssertFalse(policy.hasCandidates)
        XCTAssertNil(policy.nextDue(now: now))
    }

    func testThreeSupersededEnrollmentReadsCannotAdmitAFourthRead() {
        for previouslyWitnessed in [false, true] {
            var policy = HermesHookReconciliationPolicy()
            let start = ContinuousClock().now
            accept([row()], into: &policy, at: start)
            var activeEpoch: UInt64 = 1
            if previouslyWitnessed {
                read(sample(.working), using: &policy, at: start)
                policy.sleep()
                activeEpoch = 2
                policy.wake(epoch: activeEpoch, rawSequences: [:], canEnroll: true,
                            now: start.advanced(by: .seconds(30)))
            }
            for index in 0..<3 {
                let now = start.advanced(by: .seconds(30 + index * 15))
                let tickets = policy.beginRead(operationID: UUID(), now: now, pending: [], blocked: [])
                XCTAssertEqual(tickets.count, 1)
                let sequence = UInt64(index + 1)
                policy.receiveRaw(for: identity, sequence: sequence)
                policy.apply(sample(.working), tickets: tickets, rawSequences: [identity: sequence],
                             pending: [], blocked: [], epoch: activeEpoch, now: now)
            }
            let later = start.advanced(by: .seconds(90))
            XCTAssertFalse(policy.hasCandidates)
            XCTAssertNil(policy.nextDue(now: later))
            XCTAssertTrue(policy.beginRead(operationID: UUID(), now: later, pending: [], blocked: []).isEmpty)
            XCTAssertEqual(policy.attempts(for: identity, turnID: "turn"), previouslyWitnessed ? 4 : 3)
        }
    }

    func testThreeSupersededRecoveryReadsCannotAdmitAFourthRead() {
        var policy = HermesHookReconciliationPolicy()
        let start = ContinuousClock().now
        accept([row()], into: &policy, at: start)
        read(sample(.working), using: &policy, at: start)
        read(nil, using: &policy, at: start.advanced(by: .seconds(30)))
        for index in 0..<3 {
            let now = start.advanced(by: .seconds(45 + index * 15))
            let tickets = policy.beginRead(operationID: UUID(), now: now, pending: [], blocked: [])
            XCTAssertEqual(tickets.count, 1)
            let sequence = UInt64(index + 1)
            policy.receiveRaw(for: identity, sequence: sequence)
            policy.apply(sample(.working), tickets: tickets, rawSequences: [identity: sequence],
                         pending: [], blocked: [], epoch: epoch, now: now)
        }
        let later = start.advanced(by: .seconds(90))
        XCTAssertFalse(policy.hasCandidates)
        XCTAssertNil(policy.nextDue(now: later))
        XCTAssertTrue(policy.beginRead(operationID: UUID(), now: later, pending: [], blocked: []).isEmpty)
        XCTAssertEqual(policy.attempts(for: identity, turnID: "turn"), 5)
        XCTAssertTrue(policy.overlays.isEmpty)
    }

    func testAcceptedSameTurnRevisionDuringLastRecoveryAttemptDoesNotReopenPhase() {
        var policy = HermesHookReconciliationPolicy()
        let start = ContinuousClock().now
        accept([row()], into: &policy, at: start)
        read(sample(.working), using: &policy, at: start)
        read(nil, using: &policy, at: start.advanced(by: .seconds(30)))
        read(nil, using: &policy, at: start.advanced(by: .seconds(45)))
        read(nil, using: &policy, at: start.advanced(by: .seconds(75)))
        let thirdStart = start.advanced(by: .seconds(135))
        let tickets = policy.beginRead(operationID: UUID(), now: thirdStart, pending: [], blocked: [])
        XCTAssertEqual(tickets.count, 1)
        policy.receiveRaw(for: identity, sequence: 1)
        accept([row(revision: 2)], into: &policy, at: thirdStart, sequence: 1)
        policy.apply(sample(.working), tickets: tickets, rawSequences: [identity: 1], pending: [], blocked: [],
                     epoch: epoch, now: thirdStart)
        XCTAssertFalse(policy.hasCandidates)
        XCTAssertTrue(policy.beginRead(operationID: UUID(), now: thirdStart.advanced(by: .seconds(60)),
                                       pending: [], blocked: []).isEmpty)
        XCTAssertEqual(policy.attempts(for: identity, turnID: "turn"), 5)
    }
}
