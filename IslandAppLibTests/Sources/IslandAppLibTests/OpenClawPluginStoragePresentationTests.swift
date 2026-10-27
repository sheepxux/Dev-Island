import Foundation
import XCTest
import IslandCore
@testable import IslandAppLib

@MainActor
final class OpenClawPluginStoragePresentationTests: XCTestCase {
    func testRejectedPreparationLeavesRuntimeAuthorityUntouched() async {
        let log = OpenClawStorageTransactionLog()
        let outcome = await transaction(log, prepare: { .failure(.ownershipNotEnforced) })
        XCTAssertEqual(outcome, .failed(.ownershipNotEnforced))
        XCTAssertEqual(log.events, [])
    }

    func testRowDepartureDuringPreparationPreventsLeaseAndCommit() async {
        let gate = OpenClawStorageTransactionGate()
        let log = OpenClawStorageTransactionLog()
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
        let log = OpenClawStorageTransactionLog()
        var owns = true
        let lease = UUID()
        let outcome = await OpenClawPluginStorageTransaction.run(
            prepare: { .success(42) }, isCurrent: { owns },
            begin: { log.append("begin"); owns = false; return lease },
            finish: { XCTAssertEqual($0, lease); log.append("finish") },
            commit: { (_: Int) in log.append("commit"); return .success(.moved) }
        )
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertEqual(log.events, ["begin", "finish"])
    }

    func testCommitFailureAlwaysReleasesTheOriginalRuntimeLease() async {
        let log = OpenClawStorageTransactionLog()
        let outcome = await transaction(log, commit: { _ in .failure(.recoveryRequired) })
        XCTAssertEqual(outcome, .failed(.recoveryRequired))
        XCTAssertEqual(log.events, ["begin", "commit", "finish"])
    }

    func testCancellationAfterCommitStartsLetsTransactionFinishAndReleasesLease() async {
        let gate = OpenClawStorageTransactionGate()
        let log = OpenClawStorageTransactionLog()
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
        for operation: LocalAgentConfigurationOperation in [.moveOpenClawPlugin, .recoverOpenClawPlugin] {
            var calls = 0
            let outcome = LocalAgentConfigurationWorker.perform(operation, source: "openclaw",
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
        let id = try XCTUnwrap(state.beginAgentMutation(source: "openclaw", operation: .moveOpenClawPlugin))
        XCTAssertNil(state.beginDisconnectAll())
        XCTAssertNil(state.beginAgentMutation(source: "openclaw", operation: .update))
        XCTAssertFalse(state.completeAgentMutation(UUID()))
        XCTAssertTrue(state.isMutating)
        XCTAssertTrue(state.completeAgentMutation(id))
        XCTAssertNotNil(state.beginDisconnectAll())
    }

    func testExternalProfileGuidanceDoesNotRequestAnotherMoveOrClaimPluginActivity() {
        let key = "Plugin files are stored with your OpenClaw profile on an external disk. Keep it connected. No separate move is needed."
        for restartPending in [false, true] {
            for hasActivity in [false, true] {
                XCTAssertEqual(OpenClawPluginStoragePresentation.messageKey(.profileOnExternalDisk,
                    restartPending: restartPending, hasCurrentScopedActivity: hasActivity), key)
            }
        }
        XCTAssertEqual(L10n.string(key, language: .english), key)
        XCTAssertEqual(L10n.string(key, language: .simplifiedChinese),
                       "插件文件随 OpenClaw 配置存放在外置磁盘，请保持磁盘连接，无需单独迁移。")
    }

    func testStorageGuidanceFollowsRestartRequestActivityAndConfigurationTransitions() {
        let externalStorage = "Plugin files are on your chosen external disk. Keep it connected."
        let restartGuidance = externalStorage + " After moving or updating files, finish your work, then restart the OpenClaw Gateway."

        for outcome: OpenClawGatewayRestartResult in [.requestAccepted, .timedOut] {
            let session = OpenClawRestartSessionState()
            var status: OpenClawPluginStorageMigration.Status = .local
            var hasCurrentScopedActivity = false
            func message() -> String {
                OpenClawPluginStoragePresentation.messageKey(status,
                    restartPending: session.hasPendingRequest,
                    hasCurrentScopedActivity: hasCurrentScopedActivity)
            }

            XCTAssertEqual(message(), "Move the connection plugin to a private folder on an external disk. The move installs the current plugin files and keeps your enabled state and permissions.")
            status = .external
            XCTAssertEqual(message(), restartGuidance, "Moving files alone still requires restart guidance")

            let request = UUID()
            XCTAssertTrue(session.begin(id: request, hasCurrentPluginActivityAfterReset: false))
            XCTAssertEqual(message(), externalStorage, "An in-flight request must not prompt a duplicate restart")
            session.finish(id: request, result: outcome, hasCurrentPluginActivityAfterReset: false)
            XCTAssertEqual(session.result, outcome, "Accepted and unknown outcomes remain distinct")
            XCTAssertTrue(session.hasPendingRequest, "Neither outcome confirms current plugin activity")
            XCTAssertEqual(message(), externalStorage)

            session.observeCurrentPluginActivity(hasCurrentPluginActivityAfterReset: false)
            XCTAssertTrue(session.hasPendingRequest, "Activity outside the current plugin scope cannot resolve the request")
            hasCurrentScopedActivity = true
            session.observeCurrentPluginActivity(hasCurrentPluginActivityAfterReset: hasCurrentScopedActivity)
            XCTAssertFalse(session.hasPendingRequest)
            XCTAssertEqual(message(), externalStorage, "Confirmed current activity keeps the storage reminder without another restart prompt")

            session.configurationChanged()
            hasCurrentScopedActivity = false
            XCTAssertEqual(message(), restartGuidance, "A changed configuration requires fresh restart or activity evidence")
            session.finish(id: request, result: outcome, hasCurrentPluginActivityAfterReset: false)
            XCTAssertNil(session.result, "The old request cannot restore evidence for a changed configuration")
            XCTAssertEqual(message(), restartGuidance)
        }
    }

    private func transaction(_ log: OpenClawStorageTransactionLog,
        prepare: @escaping @Sendable () -> Result<Int, OpenClawPluginStorageError> = { .success(42) },
        isCurrent: () -> Bool = { true },
        commit: @escaping @Sendable (Int) -> Result<OpenClawPluginStorageMigration.Result, OpenClawPluginStorageError> = { _ in .success(.moved) }
    ) async -> OpenClawPluginStorageTransaction.Outcome {
        let lease = UUID()
        return await OpenClawPluginStorageTransaction.run(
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

private final class OpenClawStorageTransactionLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    var events: [String] { lock.lock(); defer { lock.unlock() }; return values }
    func append(_ value: String) { lock.lock(); values.append(value); lock.unlock() }
}

private final class OpenClawStorageTransactionGate: @unchecked Sendable {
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
