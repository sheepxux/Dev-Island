import XCTest
import IslandCore
@testable import IslandAppLib

@MainActor
final class IslandCoordinatorTests: XCTestCase {
    func testRepeatedExplicitRevealHasFreshIntentAndCollapseRetiresIt() throws {
        let coordinator = IslandCoordinator()
        let task = TaskIdentity(source: "codex", id: "session")
        coordinator.revealExplicitly(task)
        let first = try XCTUnwrap(coordinator.explicitRevealIntent)
        coordinator.revealExplicitly(task)
        let second = try XCTUnwrap(coordinator.explicitRevealIntent)
        XCTAssertEqual(first.target, task)
        XCTAssertEqual(second.target, task)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(coordinator.mode, .expanded)
        XCTAssertEqual(coordinator.highlightedTask, task)
        XCTAssertFalse(coordinator.automaticCollapseArmed)
        coordinator.collapse()
        XCTAssertNil(coordinator.explicitRevealIntent)
        XCTAssertNil(coordinator.highlightedTask)
    }

    func testAutomaticAttentionDoesNotPublishAnExplicitNavigation() {
        let coordinator = IslandCoordinator()
        coordinator.expand(highlighting: .init(source: "codex", id: "background"))
        XCTAssertNil(coordinator.explicitRevealIntent)
    }

    func testUntargetedExplicitRevealClearsAnOlderHighlight() {
        let coordinator = IslandCoordinator()
        coordinator.revealExplicitly(.init(source: "codex", id: "old"))
        coordinator.revealExplicitly()
        XCTAssertNotNil(coordinator.explicitRevealIntent)
        XCTAssertNil(coordinator.explicitRevealIntent?.target)
        XCTAssertNil(coordinator.highlightedTask)
    }

    func testExplicitRevealSynchronouslyCancelsOldActivationAfterChangingIntent() {
        let coordinator = IslandCoordinator()
        var cancelled = false
        let target = TaskIdentity(source: "codex", id: "new-target")
        coordinator.setNavigationCancellation(owner: UUID()) {
            XCTAssertEqual(coordinator.explicitRevealIntent?.target, target)
            cancelled = true
        }
        coordinator.revealExplicitly(target)
        XCTAssertTrue(cancelled, "Cancellation cannot wait for SwiftUI's observation callback")
    }

    func testStaleOwnerCannotClearNewNavigationAndCancellationRunsOnce() {
        let coordinator = IslandCoordinator()
        let old = UUID(), current = UUID()
        var cancellations: [UUID] = []
        coordinator.setNavigationCancellation(owner: old) { cancellations.append(old) }
        coordinator.setNavigationCancellation(owner: current) { cancellations.append(current) }
        XCTAssertEqual(cancellations, [old])
        coordinator.clearNavigationCancellation(owner: old)
        coordinator.revealExplicitly()
        coordinator.revealExplicitly()
        XCTAssertEqual(cancellations, [old, current])
    }

    func testFinishingNavigationRemovesOnlyItsCancellationAndCollapseCancelsPending() {
        let coordinator = IslandCoordinator()
        let finished = UUID()
        var cancellations = 0
        coordinator.setNavigationCancellation(owner: finished) { cancellations += 1 }
        coordinator.clearNavigationCancellation(owner: finished)
        coordinator.revealExplicitly()
        XCTAssertEqual(cancellations, 0)
        coordinator.setNavigationCancellation(owner: UUID()) { cancellations += 1 }
        coordinator.collapse()
        XCTAssertEqual(cancellations, 1)
    }

    func testThePanelFoldsAfterVibeIslandsPauseOnceThePointerLeaves() async throws {
        XCTAssertEqual(IslandCoordinator.collapseDelay, 0.15, "the pause measured on Vibe Island")
        let coordinator = IslandCoordinator()
        coordinator.expandFromPointer()
        coordinator.scheduleCollapse()
        XCTAssertEqual(coordinator.mode, .expanded, "the panel waits out the pause")
        try await waitPastHoverDelay()
        XCTAssertEqual(coordinator.mode, .collapsed)
    }

    func testAPointerThatComesBackWithinThePauseKeepsThePanel() async throws {
        let coordinator = IslandCoordinator()
        coordinator.expandFromPointer()
        coordinator.scheduleCollapse()
        try await Task.sleep(nanoseconds: UInt64(IslandCoordinator.collapseDelay / 3 * 1_000_000_000))
        coordinator.cancelCollapse()
        try await waitPastHoverDelay()
        XCTAssertEqual(coordinator.mode, .expanded)
    }

    func testWithFoldingOnLeaveOffThePanelStaysWhenThePointerLeaves() async throws {
        let coordinator = IslandCoordinator()
        coordinator.collapsesOnLeave = { false }
        coordinator.expandFromPointer()
        coordinator.scheduleCollapse()
        try await waitPastHoverDelay()
        XCTAssertEqual(coordinator.mode, .expanded, "leaving does not fold it")
        // Esc and a click outside still close it.
        coordinator.collapse()
        XCTAssertEqual(coordinator.mode, .collapsed)
    }

    func testTurningFoldingOnLeaveOffStopsAFoldAlreadyOnItsWay() async throws {
        let coordinator = IslandCoordinator()
        var folds = true
        coordinator.collapsesOnLeave = { folds }
        coordinator.expandFromPointer()
        coordinator.scheduleCollapse()
        folds = false
        try await waitPastHoverDelay()
        XCTAssertEqual(coordinator.mode, .expanded)
        // On again, the next time the pointer leaves it folds as before.
        folds = true
        coordinator.scheduleCollapse()
        try await waitPastHoverDelay()
        XCTAssertEqual(coordinator.mode, .collapsed)
    }

    func testFoldingOnLeaveIsOnUntilTheOwnerTurnsItOff() throws {
        let suite = "IslandCoordinatorTests.collapseOnLeave.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(IslandCollapseOnLeave.isOn(in: defaults), "as in Vibe Island")
        defaults.set(false, forKey: IslandCollapseOnLeave.preferenceKey)
        XCTAssertFalse(IslandCollapseOnLeave.isOn(in: defaults))
        defaults.set(true, forKey: IslandCollapseOnLeave.preferenceKey)
        XCTAssertTrue(IslandCollapseOnLeave.isOn(in: defaults))
    }

    func testReceiptCancelsAlreadyScheduledHoverCollapse() async throws {
        let coordinator = IslandCoordinator()
        coordinator.expandFromPointer()
        coordinator.scheduleCollapse()
        coordinator.setAutomaticCollapseSuppressed(true, owner: UUID())

        try await waitPastHoverDelay()

        XCTAssertEqual(coordinator.mode, .expanded)
    }

    func testReceiptHoldsAreIndependentAndReleaseRestoresHoverCollapse() async throws {
        let coordinator = IslandCoordinator()
        let firstDisplay = UUID()
        let secondDisplay = UUID()
        coordinator.expandFromPointer()
        coordinator.setAutomaticCollapseSuppressed(true, owner: firstDisplay)
        coordinator.setAutomaticCollapseSuppressed(true, owner: secondDisplay)
        coordinator.setAutomaticCollapseSuppressed(false, owner: firstDisplay)
        coordinator.scheduleCollapse()

        try await waitPastHoverDelay()
        XCTAssertEqual(coordinator.mode, .expanded)

        coordinator.setAutomaticCollapseSuppressed(false, owner: secondDisplay)
        coordinator.scheduleCollapse()
        try await waitPastHoverDelay()
        XCTAssertEqual(coordinator.mode, .collapsed)
    }

    func testExplicitCloseStillWorksDuringReceipt() {
        let coordinator = IslandCoordinator()
        coordinator.expandFromPointer()
        coordinator.setAutomaticCollapseSuppressed(true, owner: UUID())

        coordinator.collapse()

        XCTAssertEqual(coordinator.mode, .collapsed)
        XCTAssertFalse(coordinator.automaticCollapseArmed)
    }

    func testReleasingReceiptDoesNotRestartCancelledHoverTimer() async throws {
        let coordinator = IslandCoordinator()
        let owner = UUID()
        coordinator.expandFromPointer()
        coordinator.scheduleCollapse()
        coordinator.setAutomaticCollapseSuppressed(true, owner: owner)
        coordinator.setAutomaticCollapseSuppressed(false, owner: owner)

        try await waitPastHoverDelay()

        // Receipt completion owns the next transition; a stale hover event
        // must not close a new question or a newly selected session.
        XCTAssertEqual(coordinator.mode, .expanded)
    }

    private func waitPastHoverDelay() async throws {
        try await Task.sleep(nanoseconds: UInt64((IslandCoordinator.collapseDelay + 0.15) * 1_000_000_000))
    }
}
