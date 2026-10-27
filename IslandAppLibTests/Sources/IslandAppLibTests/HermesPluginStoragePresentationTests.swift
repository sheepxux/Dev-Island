import Foundation
import XCTest
import IslandCore
@testable import IslandAppLib

@MainActor
final class HermesPluginStoragePresentationTests: XCTestCase {
    func testRejectedPreparationLeavesRuntimeAuthorityUntouched() async {
        let log = StorageTransactionLog()
        let outcome = await transaction(log, prepare: { .failure(.ownershipNotEnforced) })
        XCTAssertEqual(outcome, .failed(.ownershipNotEnforced))
        XCTAssertEqual(log.events, [])
    }

    func testRowDepartureDuringPreparationPreventsLeaseAndCommit() async {
        let gate = StorageTransactionGate()
        let log = StorageTransactionLog()
        var visible = true
        let task = Task {
            await transaction(log, prepare: { gate.hold(); return .success(42) }, isCurrent: { visible })
        }
        await gate.waitForStart()
        visible = false
        gate.release()
        let outcome = await task.value
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertEqual(log.events, [])
    }

    func testLostOwnershipWhileWaitingForRuntimeSuspensionReleasesLeaseWithoutWriting() async {
        let log = StorageTransactionLog()
        var owns = true
        let lease = UUID()
        let outcome = await HermesPluginStorageTransaction.run(
            prepare: { .success(42) }, isCurrent: { owns },
            begin: { log.append("begin"); owns = false; return lease },
            finish: { XCTAssertEqual($0, lease); log.append("finish") },
            commit: { (_: Int) in log.append("commit"); return .success(.moved) }
        )
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertEqual(log.events, ["begin", "finish"])
    }

    func testCommitFailureAlwaysReleasesTheOriginalRuntimeLease() async {
        let log = StorageTransactionLog()
        let outcome = await transaction(log, commit: { _ in .failure(.recoveryRequired) })
        XCTAssertEqual(outcome, .failed(.recoveryRequired))
        XCTAssertEqual(log.events, ["begin", "commit", "finish"])
    }

    func testCancellationAfterCommitStartsLetsTransactionFinishAndReleasesLease() async {
        let gate = StorageTransactionGate()
        let log = StorageTransactionLog()
        let task = Task {
            await transaction(log, commit: { _ in gate.hold(); return .success(.moved) })
        }
        await gate.waitForStart()
        task.cancel()
        gate.release()
        let outcome = await task.value
        XCTAssertEqual(outcome, .succeeded(.moved))
        XCTAssertEqual(log.events, ["begin", "commit", "finish"])
    }

    func testStorageOperationsCannotReachOrdinaryInstallEnableOrRestartWorker() {
        for operation: LocalAgentConfigurationOperation in [.moveHermesPlugin, .recoverHermesPlugin] {
            var calls = 0
            let outcome = LocalAgentConfigurationWorker.perform(operation, source: "hermes",
                inspect: { .current }, install: { _ in calls += 1; return true },
                uninstall: { calls += 1 }, activateHermes: { calls += 1; return .commandSucceeded },
                restartOpenClaw: { calls += 1; return .requestAccepted })
            XCTAssertFalse(outcome.succeeded)
            XCTAssertFalse(outcome.attemptedHermesActivation)
            XCTAssertEqual(calls, 0)
            XCTAssertNil(operation.expectedState)
        }
    }

    func testStorageMutationRetainsSurfaceExclusivityUntilTheFileWorkerCompletes() throws {
        var state = LocalAgentConnectionsOperationState()
        let id = try XCTUnwrap(state.beginAgentMutation(source: "hermes", operation: .moveHermesPlugin))
        XCTAssertNil(state.beginDisconnectAll())
        XCTAssertNil(state.beginAgentMutation(source: "openclaw", operation: .update))
        XCTAssertFalse(state.completeAgentMutation(UUID()))
        XCTAssertTrue(state.isMutating)
        XCTAssertTrue(state.completeAgentMutation(id))
        XCTAssertNotNil(state.beginDisconnectAll())
    }

    private func transaction(_ log: StorageTransactionLog,
        prepare: @escaping @Sendable () -> Result<Int, HermesPluginStorageError> = { .success(42) },
        isCurrent: () -> Bool = { true },
        commit: @escaping @Sendable (Int) -> Result<HermesPluginStorageMigration.Result, HermesPluginStorageError> = { _ in .success(.moved) }
    ) async -> HermesPluginStorageTransaction.Outcome {
        let lease = UUID()
        return await HermesPluginStorageTransaction.run(
            prepare: { XCTAssertFalse(Thread.isMainThread); return prepare() },
            isCurrent: isCurrent,
            begin: { log.append("begin"); return lease },
            finish: { XCTAssertEqual($0, lease); log.append("finish") },
            commit: { value in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(value, 42)
                log.append("commit")
                return commit(value)
            }
        )
    }
}

private final class StorageTransactionLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    var events: [String] { lock.lock(); defer { lock.unlock() }; return values }
    func append(_ value: String) { lock.lock(); values.append(value); lock.unlock() }
}

private final class StorageTransactionGate: @unchecked Sendable {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var started = false
    private var didStart: Bool { lock.lock(); defer { lock.unlock() }; return started }
    func hold() {
        lock.lock(); started = true; lock.unlock()
        XCTAssertEqual(semaphore.wait(timeout: .now() + 5), .success)
    }
    func release() { semaphore.signal() }
    func waitForStart() async {
        let deadline = Date.now.addingTimeInterval(3)
        while !didStart, Date.now < deadline { try? await Task.sleep(for: .milliseconds(2)) }
        XCTAssertTrue(didStart)
    }
}
