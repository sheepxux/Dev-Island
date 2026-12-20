import XCTest
import IslandCore
@testable import IslandAppLib

final class NativeAppHandoffStateTests: XCTestCase {
    func testOneLaunchOwnsTheCurrentPresentationAndDuplicateClicksWait() throws {
        var state = NativeAppHandoffState()
        let request = try XCTUnwrap(state.begin())
        XCTAssertNil(state.begin())
        XCTAssertTrue(state.finish(request))
        XCTAssertNotNil(state.begin())
    }

    func testNavigationDuringLaunchCannotCloseOrAlertTheNewQuestion() throws {
        var state = NativeAppHandoffState()
        let request = try XCTUnwrap(state.begin())
        XCTAssertEqual(state.invalidatePresentation(), request)
        let newRequest = try XCTUnwrap(state.begin())
        XCTAssertFalse(state.finish(request), "Old callbacks cannot clear the new launch owner")
        XCTAssertNil(state.begin())
        XCTAssertTrue(state.finish(newRequest))
    }

    func testCloseAndReopenNeverReusesThePreviousPresentation() throws {
        var state = NativeAppHandoffState()
        let request = try XCTUnwrap(state.begin())
        state.invalidatePresentation()
        state.invalidatePresentation()
        XCTAssertFalse(state.finish(request))
    }

    func testUnavailableRetainsPresentationAndReleasesLaunchOwnerForExplicitRetry() throws {
        var state = NativeAppHandoffState()
        let request = try XCTUnwrap(state.begin())
        XCTAssertEqual(state.finish(request, result: .unavailable), .showFailure)
        XCTAssertNotNil(state.begin(), "A failed local handoff must not permanently lock recovery")
    }

    func testBothAcceptedHostAndFallbackOutcomesHandActivationAway() throws {
        for result in [TaskNavigationResult.handoffRequested, .fallbackOpened] {
            var state = NativeAppHandoffState()
            let request = try XCTUnwrap(state.begin())
            XCTAssertEqual(state.finish(request, result: result), .handOff)
        }
    }

    func testCancelledAttemptRetiresSilently() throws {
        var state = NativeAppHandoffState()
        let request = try XCTUnwrap(state.begin())
        XCTAssertEqual(state.finish(request, result: .cancelled), .ignore)
        XCTAssertNotNil(state.begin())
    }

    @MainActor
    func testInvalidationCancelsAttachedWorkWithoutCancellingTheNextOwner() async throws {
        var state = NativeAppHandoffState()
        let old = try XCTUnwrap(state.begin())
        let oldLaunch = HeldLaunch()
        let oldOperation = Task { @MainActor in _ = await oldLaunch.open() }
        state.attach(oldOperation, to: old)
        await oldLaunch.waitUntilStarted()
        state.invalidatePresentation()
        XCTAssertTrue(oldOperation.isCancelled)

        let current = try XCTUnwrap(state.begin())
        let currentLaunch = HeldLaunch()
        let currentOperation = Task { @MainActor in _ = await currentLaunch.open() }
        state.attach(currentOperation, to: current)
        await currentLaunch.waitUntilStarted()
        oldLaunch.resume(returning: .handoffRequested)
        await oldOperation.value
        XCTAssertFalse(state.finish(old))
        XCTAssertFalse(currentOperation.isCancelled)
        state.invalidatePresentation()
        XCTAssertTrue(currentOperation.isCancelled)
        currentLaunch.resume(returning: .cancelled)
        await currentOperation.value
    }

    @MainActor
    func testExplicitRevealCancelsHandoffBeforeAnyViewObserverRuns() async throws {
        let coordinator = IslandCoordinator()
        coordinator.expandFromPointer()
        var state = NativeAppHandoffState()
        let request = try XCTUnwrap(state.begin())
        let held = HeldLaunch()
        var activations = 0
        let operation = Task { @MainActor in
            _ = await held.open()
            guard !Task.isCancelled else { return }
            activations += 1
        }
        state.attach(operation, to: request)
        coordinator.setNavigationCancellation(owner: request.id) { operation.cancel() }
        await held.waitUntilStarted()

        // Do not call invalidatePresentation/onChange: this verifies the
        // synchronous reveal boundary before SwiftUI receives its update.
        coordinator.revealExplicitly(TaskIdentity(source: "claude-code", id: "new-target"))
        XCTAssertTrue(operation.isCancelled)
        held.resume(returning: .handoffRequested)
        await operation.value
        XCTAssertEqual(activations, 0)
        XCTAssertEqual(state.finish(request, result: .cancelled), .ignore)
    }

    @MainActor
    func testExplicitRevealCancelsQueuedHandoffBeforeItCallsTheOperation() async throws {
        let coordinator = IslandCoordinator()
        coordinator.expandFromPointer()
        var state = NativeAppHandoffState()
        let request = try XCTUnwrap(state.begin())
        var opens = 0
        let operation = Task { @MainActor in
            guard !Task.isCancelled, state.isCurrent(request), coordinator.mode == .expanded else { return }
            opens += 1
        }
        state.attach(operation, to: request)
        coordinator.setNavigationCancellation(owner: request.id) { operation.cancel() }
        coordinator.revealExplicitly()
        // No actor suspension or SwiftUI observation occurred before cancel.
        await operation.value
        XCTAssertEqual(opens, 0)
        XCTAssertEqual(state.finish(request, result: .cancelled), .ignore)
    }

    @MainActor
    func testHistoryAndPanelShareCancellationOwnerWithoutLateOwnerRemoval() async throws {
        let coordinator = IslandCoordinator()
        var history = NativeAppHandoffState()
        let historyRequest = try XCTUnwrap(history.begin())
        let heldHistory = HeldLaunch()
        var oldActivations = 0
        let historyOperation = Task { @MainActor in
            _ = await heldHistory.open()
            guard !Task.isCancelled else { return }
            oldActivations += 1
        }
        history.attach(historyOperation, to: historyRequest)
        coordinator.setNavigationCancellation(owner: historyRequest.id) { historyOperation.cancel() }
        await heldHistory.waitUntilStarted()

        coordinator.revealExplicitly(TaskIdentity(source: "codex", id: "notification-target"))
        XCTAssertTrue(historyOperation.isCancelled, "History need not disappear for a notification to retire its jump")
        var panel = NativeAppHandoffState()
        let panelRequest = try XCTUnwrap(panel.begin())
        let heldPanel = HeldLaunch()
        let panelOperation = Task { @MainActor in _ = await heldPanel.open() }
        panel.attach(panelOperation, to: panelRequest)
        coordinator.setNavigationCancellation(owner: panelRequest.id) { panelOperation.cancel() }
        await heldPanel.waitUntilStarted()

        heldHistory.resume(returning: .handoffRequested)
        await historyOperation.value
        coordinator.clearNavigationCancellation(owner: historyRequest.id)
        XCTAssertEqual(oldActivations, 0)
        XCTAssertFalse(panelOperation.isCancelled)
        coordinator.revealExplicitly()
        XCTAssertTrue(panelOperation.isCancelled, "A stale history completion cannot clear the panel's cancellation owner")
        heldPanel.resume(returning: .cancelled)
        await panelOperation.value
    }

    func testSupersededSuccessAndFailureCannotCloseOrAlertNewContext() throws {
        for result in [TaskNavigationResult.handoffRequested, .fallbackOpened, .unavailable] {
            var state = NativeAppHandoffState()
            let request = try XCTUnwrap(state.begin())
            XCTAssertTrue(state.isCurrent(request))
            state.invalidatePresentation()
            XCTAssertFalse(state.isCurrent(request), "A queued operation must check its owner before opening anything")
            let current = try XCTUnwrap(state.begin())
            XCTAssertTrue(state.isCurrent(current))
            XCTAssertEqual(state.finish(request, result: result), .ignore)
            XCTAssertTrue(state.isCurrent(current), "An old callback cannot release the next operation")
        }
    }

    @MainActor
    func testNewPresentationCanNavigateWhileOldLaunchAwaitsItsCallback() async throws {
        for oldResult in [TaskNavigationResult.handoffRequested, .unavailable] {
            var state = NativeAppHandoffState()
            let coordinator = IslandCoordinator()
            coordinator.expandFromPointer()
            let old = try XCTUnwrap(state.begin())
            coordinator.setAutomaticCollapseSuppressed(true, owner: old.id)
            let oldLaunch = HeldLaunch()
            let oldOperation = Task { @MainActor in await oldLaunch.open() }
            await oldLaunch.waitUntilStarted()

            // Back/close releases the old presentation immediately; Launch
            // Services is still suspended when the new session is clicked.
            let invalidated = try XCTUnwrap(state.invalidatePresentation())
            coordinator.setAutomaticCollapseSuppressed(false, owner: invalidated.id)
            let current = try XCTUnwrap(state.begin())
            coordinator.setAutomaticCollapseSuppressed(true, owner: current.id)
            let currentLaunch = HeldLaunch()
            let currentOperation = Task { @MainActor in await currentLaunch.open() }
            await currentLaunch.waitUntilStarted()

            oldLaunch.resume(returning: oldResult)
            let completedOldResult = await oldOperation.value
            XCTAssertEqual(state.finish(old, result: completedOldResult), .ignore,
                           "A stale success cannot collapse, and a stale failure cannot present an alert")
            coordinator.setAutomaticCollapseSuppressed(false, owner: old.id)
            XCTAssertTrue(state.isCurrent(current))
            coordinator.scheduleCollapse()
            try await waitPastHoverDelay()
            XCTAssertEqual(coordinator.mode, .expanded, "The stale callback cannot release the current request's hold")

            currentLaunch.resume(returning: .unavailable)
            let completedCurrentResult = await currentOperation.value
            XCTAssertEqual(state.finish(current, result: completedCurrentResult), .showFailure)
            coordinator.scheduleCollapse()
            try await waitPastHoverDelay()
            XCTAssertEqual(coordinator.mode, .expanded, "Recovery feedback keeps the current editor visible")
            coordinator.setAutomaticCollapseSuppressed(false, owner: current.id)
            coordinator.scheduleCollapse()
            try await waitPastHoverDelay()
            XCTAssertEqual(coordinator.mode, .collapsed, "Dismissing recovery must not leave the old launch hold behind")
        }
    }

    @MainActor
    private func waitPastHoverDelay() async throws {
        try await Task.sleep(nanoseconds: UInt64((IslandCoordinator.collapseDelay + 0.15) * 1_000_000_000))
    }

    @MainActor
    private final class HeldLaunch {
        private var completion: CheckedContinuation<TaskNavigationResult, Never>?
        private var started: CheckedContinuation<Void, Never>?

        func open() async -> TaskNavigationResult {
            await withCheckedContinuation { continuation in
                completion = continuation
                started?.resume()
                started = nil
            }
        }

        func waitUntilStarted() async {
            guard completion == nil else { return }
            await withCheckedContinuation { continuation in started = continuation }
        }

        func resume(returning result: TaskNavigationResult) {
            completion?.resume(returning: result)
            completion = nil
        }
    }
}
