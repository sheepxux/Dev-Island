import XCTest
@testable import IslandAppLib
import IslandCore

final class TaskFamilyPresentationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testChildrenDoNotChangeMainSessionCountOrStealForeground() {
        let parent = task("parent", status: .running)
        let child = task("child", parent: "parent", status: .failed)
        let snapshot = IslandPresentationSnapshot(tasks: [child, parent], pendingActionRequests: [], now: now)
        XCTAssertEqual(snapshot.summary.total, 1)
        XCTAssertEqual(snapshot.summary.running, 1)
        XCTAssertEqual(snapshot.primaryTask?.identity, parent.identity)
        XCTAssertEqual(snapshot.state, .running)
        XCTAssertEqual(snapshot.families.children(of: parent.identity).map(\.id), [child.identity])
    }

    func testOnlyExplicitParentsGroupAndNestedChildrenKeepCreationOrder() {
        let parent = task("parent"), unrelated = task("same-directory")
        var first = task("first", parent: "parent")
        first.updatedAt = now.addingTimeInterval(120)
        let second = task("second", parent: "parent", age: 1)
        let grandchild = task("grandchild", parent: "first", age: 2)
        let family = TaskFamilyPresentation(tasks: [second, grandchild, parent, first, unrelated])
        XCTAssertEqual(family.roots.map(\.id), ["parent", "same-directory"])
        let rows = family.children(of: parent.identity)
        XCTAssertEqual(rows.map(\.task.id), ["first", "grandchild", "second"])
        XCTAssertEqual(rows.map(\.depth), [1, 2, 1])
    }

    func testMissingParentWaitsForDiscoveryInsteadOfBecomingAnotherSession() {
        let child = task("child", parent: "parent")
        let missing = IslandPresentationSnapshot(tasks: [child], pendingActionRequests: [], now: now)
        XCTAssertEqual(missing.summary.total, 0)
        XCTAssertNil(missing.primaryTask)
        XCTAssertEqual(missing.state, .idle)
        let parent = task("parent")
        let restored = TaskFamilyPresentation(tasks: [child, parent])
        XCTAssertEqual(restored.children(of: parent.identity).map(\.id), [child.identity])
        XCTAssertTrue(TaskFamilyPresentation(tasks: [child]).children(of: parent.identity).isEmpty)
    }

    func testCyclesSelfParentsAndCrossSourceChainsAreNotPromotedOrAttached() {
        let parent = task("parent")
        var selfParent = task("self")
        selfParent.parentIdentity = selfParent.identity
        var foreign = task("foreign")
        foreign.parentIdentity = .init(source: "claude-code", id: "parent")
        let family = TaskFamilyPresentation(tasks: [parent, selfParent, foreign,
            task("a", parent: "b"), task("b", parent: "a")])
        XCTAssertEqual(family.roots.map(\.identity), [parent.identity])
        XCTAssertTrue(family.children(of: parent.identity).isEmpty)
    }

    func testDeepChainIsBoundedWithoutLosingKnownAncestors() {
        let parent = task("root")
        var tasks = [parent]
        for depth in 1...(TaskFamilyPresentation.maximumDepth + 2) {
            tasks.append(task("level-\(depth)", parent: depth == 1 ? "root" : "level-\(depth - 1)"))
        }
        let family = TaskFamilyPresentation(tasks: tasks)
        XCTAssertEqual(family.roots.count, 1)
        XCTAssertEqual(family.children(of: parent.identity).count, TaskFamilyPresentation.maximumDepth)
    }

    func testRealChildRequestRemainsActionableOutsideCollapsedFamily() {
        let parent = task("parent"), child = task("child", parent: "parent", status: .waiting)
        let request = AgentActionRequest(source: "codex", sessionId: child.id, kind: .permission,
                                        title: "Permission", message: "Fixture permission", createdAt: now, timeout: 60)
        let attention = IslandAttentionPresentation(tasks: [parent, child], requests: [request],
                                                    nativeEntries: [], queue: .init())
        XCTAssertEqual(attention.count, 1)
        XCTAssertEqual(attention.items.first?.taskIdentity, child.identity)
        XCTAssertTrue(attention.isKeyboardPrimary(request))
        let family = TaskFamilyPresentation(tasks: [parent, child])
        XCTAssertTrue(family.children(of: parent.identity, excluding: attention.representedTaskIDs).isEmpty)
        XCTAssertEqual(family.children(of: parent.identity).count, 1)
    }

    func testParentQuestionDoesNotRemoveItsChildrenFromTheProjection() {
        let parent = task("parent", status: .waiting), child = task("child", parent: "parent")
        let family = TaskFamilyPresentation(tasks: [parent, child])
        XCTAssertEqual(family.children(of: parent.identity, excluding: [parent.identity]).map(\.id), [child.identity])
    }

    func testCustomChildNamesRemainRecognizableWhileBuiltInRolesLocalize() {
        var child = task("child", parent: "parent")
        XCTAssertEqual(TaskFamilyPresentation.title(for: child, language: .simplifiedChinese), "执行任务")
        child.title = "  Accessibility reviewer  "
        XCTAssertEqual(TaskFamilyPresentation.title(for: child, language: .simplifiedChinese),
                       "Accessibility reviewer")
        child.title = "Codex subagent"
        XCTAssertEqual(TaskFamilyPresentation.title(for: child, language: .english), "Subagent")
    }

    func testCodexResponseLabelsDoNotMisclassifyOtherAgentFailures() {
        let codex = task("codex-child", parent: "parent", status: .failed)
        XCTAssertEqual(TaskFamilyPresentation.status(for: codex, language: .english), "Response interrupted")
        let claude = AgentTask(id: "child", source: "claude-code", title: "Reviewer", status: .failed,
                               createdAt: now, updatedAt: now, taskURL: "")
        XCTAssertEqual(TaskFamilyPresentation.status(for: claude, language: .english), "Failed")
    }

    func testSubagentStopReportsEndedResponseWithoutClaimingCompletedGoal() {
        let child = AgentTask(id: "child", source: "claude-code", title: "Reviewer", status: .completed,
                              currentPhase: "Response finished", createdAt: now, updatedAt: now, taskURL: "")
        XCTAssertEqual(TaskFamilyPresentation.status(for: child, language: .english), "Response finished")
        XCTAssertEqual(TaskFamilyPresentation.status(for: child, language: .simplifiedChinese), "本轮回复已结束")
    }

    private func task(_ id: String, parent: String? = nil, status: TaskStatus = .running,
                      age: TimeInterval = 0) -> AgentTask {
        AgentTask(id: id, source: "codex", title: parent == nil ? "workspace" : "Worker",
                  status: status, createdAt: now.addingTimeInterval(age), updatedAt: now,
                  taskURL: "file:///tmp/shared-project", parentIdentity: parent.map { .init(source: "codex", id: $0) })
    }
}
