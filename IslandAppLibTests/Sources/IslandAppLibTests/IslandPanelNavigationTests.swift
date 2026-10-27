import XCTest
@testable import IslandCore
@testable import IslandAppLib

@MainActor
final class IslandPanelNavigationTests: XCTestCase {
    func testExplicitRevealLeavesOldEditorWhileBackgroundAttentionDoesNot() throws {
        let coordinator = IslandCoordinator()
        var navigation = IslandPanelNavigationState(selectedNativeQuestionID: "editing-A")
        coordinator.expand(highlighting: .init(source: "codex", id: "B"))
        XCTAssertFalse(navigation.observe(coordinator.explicitRevealIntent))
        XCTAssertEqual(navigation.selectedNativeQuestionID, "editing-A")
        coordinator.revealExplicitly(.init(source: "codex", id: "B"))
        XCTAssertTrue(navigation.observe(coordinator.explicitRevealIntent))
        XCTAssertNil(navigation.selectedNativeQuestionID)
        XCTAssertEqual(navigation.pendingReveal?.target?.id, "B")
    }

    func testRevealWaitsForLiveListAndIsConsumedOnce() throws {
        let coordinator = IslandCoordinator()
        coordinator.revealExplicitly(.init(source: "codex", id: "B"))
        let intent = try XCTUnwrap(coordinator.explicitRevealIntent)
        var navigation = IslandPanelNavigationState(selectedNativeQuestionID: "A")
        navigation.observe(intent)
        XCTAssertNil(navigation.consume(intent.id, isLive: false))
        XCTAssertEqual(navigation.pendingReveal, intent)
        XCTAssertEqual(navigation.consume(intent.id, isLive: true), intent)
        XCTAssertNil(navigation.consume(intent.id, isLive: true))
        XCTAssertFalse(navigation.observe(intent), "Remounting must not replay a consumed receipt")
        XCTAssertNil(navigation.pendingReveal)
    }

    func testNewestIntentWinsIncludingRepeatedTarget() throws {
        let coordinator = IslandCoordinator()
        let target = TaskIdentity(source: "codex", id: "B")
        coordinator.revealExplicitly(target)
        let first = try XCTUnwrap(coordinator.explicitRevealIntent)
        var navigation = IslandPanelNavigationState()
        navigation.observe(first)
        coordinator.revealExplicitly(target)
        let second = try XCTUnwrap(coordinator.explicitRevealIntent)
        navigation.observe(second)
        XCTAssertNil(navigation.consume(first.id, isLive: true))
        XCTAssertEqual(navigation.consume(second.id, isLive: true), second)
    }

    func testManualSelectionSupersedesAlreadyScheduledReveal() throws {
        let coordinator = IslandCoordinator()
        coordinator.revealExplicitly()
        let intent = try XCTUnwrap(coordinator.explicitRevealIntent)
        var navigation = IslandPanelNavigationState()
        navigation.observe(intent)
        navigation.selectQuestion("chosen-after-notification")
        XCTAssertNil(navigation.consume(intent.id, isLive: true))
        XCTAssertEqual(navigation.selectedNativeQuestionID, "chosen-after-notification")
        XCTAssertFalse(navigation.observe(intent))
    }

    func testCollapseOrOtherNavigationCancelsPendingReveal() throws {
        let coordinator = IslandCoordinator()
        coordinator.revealExplicitly()
        let intent = try XCTUnwrap(coordinator.explicitRevealIntent)
        var navigation = IslandPanelNavigationState()
        navigation.observe(intent)
        coordinator.collapse()
        navigation.observe(coordinator.explicitRevealIntent)
        XCTAssertNil(navigation.consume(intent.id, isLive: true))
        coordinator.revealExplicitly()
        navigation.observe(coordinator.explicitRevealIntent)
        navigation.cancelPendingReveal()
        XCTAssertNil(navigation.pendingReveal)
    }

    func testMissingTargetIsConsumedWithoutWaitingForFutureTask() throws {
        let coordinator = IslandCoordinator()
        let target = TaskIdentity(source: "codex", id: "expired")
        coordinator.revealExplicitly(target)
        let intent = try XCTUnwrap(coordinator.explicitRevealIntent)
        var navigation = IslandPanelNavigationState(selectedNativeQuestionID: "A")
        navigation.observe(intent)
        let targets = IslandSessionRevealTargets(attention: [], fallbackQuestions: [], visibleTasks: [], families: .init(tasks: []))
        XCTAssertNil(targets.anchor(for: target))
        XCTAssertNotNil(navigation.consume(intent.id, isLive: true))
        XCTAssertNil(navigation.pendingReveal)
        XCTAssertNil(navigation.selectedNativeQuestionID)
        XCTAssertFalse(navigation.observe(intent))
    }

    func testNativeFallbackUsesTheRenderedQuestionAnchor() {
        let task = task("native")
        let entry = nativeEntry(conversation: task.id)
        let targets = IslandSessionRevealTargets(attention: [], fallbackQuestions: [entry], visibleTasks: [], families: .init(tasks: [task]))
        XCTAssertEqual(targets.anchor(for: task.identity), AnyHashable(IslandAttentionItem.ID.nativeQuestion(entry.id)))
        XCTAssertNotEqual(targets.anchor(for: task.identity), AnyHashable(task.identity))
    }

    func testRealChildRequestKeepsExactTransportAnchorBeforeFamilyFallback() {
        let parent = task("parent"), child = task("child", parent: "parent")
        let request = AgentActionRequest(source: "codex", sessionId: child.id, kind: .permission,
                                        title: "Child permission", message: "Review")
        let targets = IslandSessionRevealTargets(attention: [.action(request)], fallbackQuestions: [],
            visibleTasks: [parent], families: .init(tasks: [parent, child]))
        XCTAssertEqual(targets.anchor(for: child.identity), AnyHashable(IslandAttentionItem.ID.action(request.id)))
        XCTAssertEqual(request.taskIdentity, child.identity)
    }

    func testActivityOnlyChildRevealsOnlyKnownRenderedFamilyRoot() {
        let parent = task("parent"), child = task("child", parent: "parent")
        let orphan = task("orphan", parent: "missing")
        let targets = IslandSessionRevealTargets(attention: [], fallbackQuestions: [],
            visibleTasks: [parent], families: .init(tasks: [parent, child, orphan]))
        XCTAssertEqual(targets.anchor(for: child.identity), AnyHashable(IslandSessionRevealTargets.TaskAnchor.session(parent.identity)))
        XCTAssertNil(targets.anchor(for: orphan.identity))
        XCTAssertNil(targets.anchor(for: .init(source: "claude-code", id: child.id)))
    }

    func testOrdinaryAndWaitingRowsUseTheirRenderedContainerAnchors() {
        let ordinary = task("ordinary"), child = task("waiting-child", parent: "ordinary", status: .waiting)
        let targets = IslandSessionRevealTargets(attention: [], fallbackQuestions: [],
            visibleTasks: [ordinary, child], families: .init(tasks: [ordinary, child]))
        XCTAssertEqual(targets.anchor(for: ordinary.identity), AnyHashable(IslandSessionRevealTargets.TaskAnchor.session(ordinary.identity)))
        XCTAssertEqual(targets.anchor(for: child.identity), AnyHashable(IslandSessionRevealTargets.TaskAnchor.waiting(child.identity)))
    }

    func testWaitingRecoveryChangesRenderAndRevealAnchorWithoutChangingTaskIdentity() {
        var current = task("recovering", status: .waiting)
        let identity = current.identity
        let waitingAnchor = IslandSessionRevealTargets.TaskAnchor(current)
        let waitingTargets = IslandSessionRevealTargets(attention: [], fallbackQuestions: [],
            visibleTasks: [current], families: .init(tasks: [current]))
        XCTAssertEqual(waitingTargets.anchor(for: identity), AnyHashable(waitingAnchor))

        current.status = .running
        current.currentPhase = nil
        current.waitingMessage = nil
        let runningAnchor = IslandSessionRevealTargets.TaskAnchor(current)
        let runningTargets = IslandSessionRevealTargets(attention: [], fallbackQuestions: [],
            visibleTasks: [current], families: .init(tasks: [current]))
        XCTAssertEqual(current.identity, identity)
        XCTAssertNotEqual(waitingAnchor, runningAnchor,
                          "Moving between ForEach containers must replace the old rendered card")
        XCTAssertEqual(runningTargets.anchor(for: identity), AnyHashable(runningAnchor))

        current.currentPhase = "Running a tool"
        current.updatedAt = .now
        XCTAssertEqual(IslandSessionRevealTargets.TaskAnchor(current), runningAnchor,
                       "Normal phase and clock updates must keep the existing card mounted")
        current.status = .waiting
        XCTAssertEqual(IslandSessionRevealTargets.TaskAnchor(current), waitingAnchor)
    }

    func testFamilyRootWithItsOwnAttentionUsesThatRenderedSurface() {
        let parent = task("parent"), child = task("child", parent: "parent")
        let entry = nativeEntry(conversation: parent.id)
        let targets = IslandSessionRevealTargets(attention: [.nativeQuestion(entry)], fallbackQuestions: [],
            visibleTasks: [], families: .init(tasks: [parent, child]))
        XCTAssertEqual(targets.anchor(for: child.identity), AnyHashable(IslandAttentionItem.ID.nativeQuestion(entry.id)))
    }

    private func task(_ id: String, parent: String? = nil, status: TaskStatus = .running) -> AgentTask {
        AgentTask(id: id, source: "codex", title: id, status: status,
                  createdAt: .distantPast, updatedAt: .distantPast, taskURL: "file:///synthetic/",
                  parentIdentity: parent.map { .init(source: "codex", id: $0) })
    }

    private func nativeEntry(conversation: String) -> CodexQuestionEntry {
        .init(group: .init(id: "group-\(conversation)", hostID: "local", conversationID: conversation,
                          turnID: "turn", sourceItemID: "item", kind: .asynchronous,
                          questions: [.init(id: "q", header: "", prompt: "Question", options: [])]),
              drafts: [:], pageIndex: 0, states: ["q": .editing], availability: .unsupported,
              binding: .init(epoch: UUID(), ownerClientID: "fixture"), revision: 1)
    }
}
