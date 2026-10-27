import XCTest
@testable import IslandCore
@testable import IslandAppLib

final class IslandAttentionPresentationTests: XCTestCase {
    func testNativeQuestionKeepsItsPlaceWhenLaterPermissionArrives() {
        let entry = nativeEntry("native", questions: ["one"])
        let request = action("permission")
        var queue = IslandAttentionQueue()
        queue.reconcile([.nativeQuestion(entry.id)])
        let presentation = IslandAttentionPresentation(tasks: [], requests: [request], nativeEntries: [entry], queue: queue)
        XCTAssertEqual(presentation.items.map(\.id), [.nativeQuestion(entry.id), .action(request.id)])
        XCTAssertFalse(presentation.isKeyboardPrimary(request), "An unseen Hook must not own Return below an older native question")
    }

    func testSameSnapshotStartsWithBlockingRequestsAndRepeatedUpdatesStayStable() {
        let first = action("first"), second = action("second")
        let entry = nativeEntry("native", questions: ["one"])
        var queue = IslandAttentionQueue()
        let initial = IslandAttentionPresentation(tasks: [], requests: [first, second], nativeEntries: [entry], queue: queue)
        queue.reconcile(initial.currentIDs)
        let refreshed = IslandAttentionPresentation(tasks: [], requests: [first, second], nativeEntries: [entry], queue: queue)
        XCTAssertEqual(refreshed.items.map(\.id), [.action(first.id), .action(second.id), .nativeQuestion(entry.id)])
        XCTAssertTrue(refreshed.isKeyboardPrimary(first))
        XCTAssertFalse(refreshed.isKeyboardPrimary(second))
    }

    func testQueuedSiblingKeepsOriginalPositionAndOnlyOneFormPerSessionIsVisible() {
        let first = action("same"), second = action("same")
        let entry = nativeEntry("native", questions: ["one"])
        var queue = IslandAttentionQueue()
        queue.reconcile([.action(first.id), .nativeQuestion(entry.id), .action(second.id)])
        let initial = IslandAttentionPresentation(tasks: [], requests: [first, second], nativeEntries: [entry], queue: queue)
        XCTAssertEqual(initial.items.map(\.id), [.action(first.id), .nativeQuestion(entry.id)])
        let resolved = IslandAttentionPresentation(tasks: [], requests: [second], nativeEntries: [entry], queue: queue)
        XCTAssertEqual(resolved.items.map(\.id), [.nativeQuestion(entry.id), .action(second.id)])
    }

    func testHeaderCountsQuestionsAndOrphanRequestsWithoutDoubleCountingWaitingSessions() {
        let request = action("hook")
        let entry = nativeEntry("native", questions: ["one", "two", "answered"], answered: ["answered"])
        let presentation = IslandAttentionPresentation(
            tasks: [task("hook", source: "claude-code", status: .waiting),
                    task("native", source: "codex", status: .running),
                    task("passive", status: .waiting)],
            requests: [request, action("orphan")], nativeEntries: [entry], queue: .init())
        XCTAssertEqual(presentation.count, 5)
        XCTAssertEqual(presentation.items.count, 3)
    }

    func testEndedAndAnsweredQuestionsDoNotRaiseAttention() {
        var ended = nativeEntry("ended", questions: ["old"])
        ended.availability = .turnEnded
        let answered = nativeEntry("done", questions: ["answer"], answered: ["answer"])
        let presentation = IslandAttentionPresentation(tasks: [], requests: [], nativeEntries: [ended, answered], queue: .init())
        XCTAssertEqual(presentation.count, 0)
        XCTAssertTrue(presentation.items.isEmpty)
    }

    func testResolvedItemsArePrunedAndAReappearingRequestJoinsTheTail() {
        var queue = IslandAttentionQueue()
        let one = IslandAttentionItem.ID.action(UUID()), two = IslandAttentionItem.ID.nativeQuestion("two")
        queue.reconcile([one, two])
        queue.reconcile([two])
        XCTAssertEqual(queue.ordered([one, two]), [two, one])
    }

    func testHermesQueueKeepsEveryNativeRequestAndCountsWaitingSessionOnce() {
        let first = hermesEntry("first"), second = hermesEntry("second")
        let codex = nativeEntry("codex", questions: ["one", "two"])
        let hook = action("hook")
        var queue = IslandAttentionQueue()
        queue.reconcile([.hermesApproval(first.id)])
        let presentation = IslandAttentionPresentation(
            tasks: [task("hermes-session", source: "hermes", status: .waiting), task("passive", status: .waiting)],
            requests: [hook], nativeEntries: [codex], hermesEntries: [first, second], queue: queue
        )
        XCTAssertEqual(presentation.items.map(\.id), [
            .hermesApproval(first.id), .action(hook.id), .nativeQuestion(codex.id), .hermesApproval(second.id)
        ])
        XCTAssertEqual(presentation.count, 6, "Two Hermes + two Codex + one Hook + one passive waiting session")
        XCTAssertTrue(presentation.representedTaskIDs.contains(first.taskIdentity))
        XCTAssertFalse(presentation.isKeyboardPrimary(hook), "A later Hook cannot receive a shortcut behind the native card")
    }

    func testHermesReceiptsLeaveAttentionAndUnknownResultsRemainVisible() {
        let presentation = IslandAttentionPresentation(tasks: [], requests: [], nativeEntries: [], hermesEntries: [
            hermesEntry("allowed", state: .confirmed(.once)), hermesEntry("denied", state: .confirmed(.deny)),
            hermesEntry("ended", state: .handledElsewhere),
            hermesEntry("sending", state: .sending), hermesEntry("unknown", state: .unconfirmed),
            hermesEntry("unavailable", state: .unavailable)
        ], queue: .init())
        XCTAssertEqual(presentation.count, 3)
        XCTAssertEqual(presentation.items.map(\.id), [
            .hermesApproval("sending"), .hermesApproval("unknown"), .hermesApproval("unavailable")
        ])
    }

    func testOpenClawRequestsKeepMixedOrderWithoutInventingAnOrphanSession() {
        let first = openClawEntry("first")
        let plugin = openClawEntry("plugin", kind: .plugin)
        let orphan = openClawEntry("orphan", sessionKey: nil)
        let hook = action("hook")
        let hermes = hermesEntry("hermes")
        let codex = nativeEntry("codex", questions: ["one", "two"])
        var queue = IslandAttentionQueue()
        queue.reconcile([.openClawApproval(first.id)])
        let presentation = IslandAttentionPresentation(
            tasks: [task("openclaw-session", source: "openclaw", status: .waiting),
                    task("passive", status: .waiting)],
            requests: [hook], nativeEntries: [codex], hermesEntries: [hermes],
            openClawEntries: [first, plugin, orphan], queue: queue)
        XCTAssertEqual(presentation.items.map(\.id), [
            .openClawApproval(first.id), .action(hook.id), .nativeQuestion(codex.id),
            .hermesApproval(hermes.id), .openClawApproval(plugin.id), .openClawApproval(orphan.id)
        ])
        XCTAssertEqual(presentation.count, 8, "Three OpenClaw requests count independently; its waiting session counts once")
        XCTAssertEqual(presentation.representedTaskIDs.filter { $0.source == "openclaw" },
                       [.init(source: "openclaw", id: "openclaw-session")])
        XCTAssertNil(presentation.items.last?.taskIdentity)
        XCTAssertFalse(presentation.isKeyboardPrimary(hook))
    }

    func testOpenClawTerminalReceiptsDoNotCountButUnknownOutcomesRemainAccessible() {
        let presentation = IslandAttentionPresentation(tasks: [], requests: [], nativeEntries: [], openClawEntries: [
            openClawEntry("confirmed", state: .confirmed(.once)), openClawEntry("gone", state: .handledElsewhere),
            openClawEntry("expired", state: .expired), openClawEntry("sending", state: .sending),
            openClawEntry("unknown", state: .unconfirmed), openClawEntry("unavailable", state: .unavailable)
        ], queue: .init())
        XCTAssertEqual(presentation.count, 3)
        XCTAssertEqual(presentation.items.map(\.id), [
            .openClawApproval("execution:sending"), .openClawApproval("execution:unknown"),
            .openClawApproval("execution:unavailable")
        ])
    }

    func testSameNativeIDAcrossApprovalKindsAndMissingSessionRemainIndependent() {
        let execution = openClawEntry("same", sessionKey: nil)
        let plugin = openClawEntry("same", kind: .plugin, sessionKey: nil)
        let presentation = IslandAttentionPresentation(tasks: [], requests: [], nativeEntries: [],
                                                       openClawEntries: [execution, plugin], queue: .init())
        XCTAssertEqual(presentation.count, 2)
        XCTAssertEqual(presentation.items.count, 2)
        XCTAssertTrue(presentation.representedTaskIDs.isEmpty)
        XCTAssertNotEqual(presentation.items[0].id, presentation.items[1].id)
    }

    func testGroupingJoinsAgentsByFullProjectPathAndPreservesTaskOrder() {
        let first = task("one", source: "codex", path: "/work/app")
        let second = task("two", source: "claude-code", path: "/work/app")
        let third = task("three", path: "/work/site")
        let groups = IslandProjectGroup.groups(for: [first, third, second])
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].tasks.map(\.identity), [first.identity, second.identity])
        XCTAssertEqual(groups[0].title, "app")
    }

    func testSameNamedDirectoriesStaySeparateAndRemoteSessionsDoNotBecomeLocalProjects() {
        var remote = task("remote")
        remote = AgentTask(id: remote.id, source: remote.source, title: remote.title, status: remote.status,
                           createdAt: remote.createdAt, updatedAt: remote.updatedAt, taskURL: "https://example.invalid/app")
        let groups = IslandProjectGroup.groups(for: [task("one", path: "/work/app"), task("two", path: "/other/app"), remote])
        XCTAssertEqual(groups.map(\.title), ["/work/app", "/other/app", nil])
        XCTAssertEqual(Set(groups.map(\.id)).count, 3)
    }

    private func action(_ session: String) -> AgentActionRequest {
        .init(source: "claude-code", sessionId: session, kind: .permission, title: "Permission", message: "Confirm")
    }

    private func hermesEntry(_ id: String, state: HermesNativeApprovalState = .pending) -> HermesNativeApprovalEntry {
        .init(id: id, revision: "revision", taskIdentity: .init(source: "hermes", id: "hermes-session"),
              command: "echo \(id)", detail: "Native approval", choices: [.once, .deny], state: state)
    }

    private func openClawEntry(_ id: String, kind: OpenClawApprovalKind = .execution,
                               sessionKey: String? = "openclaw-session", state: OpenClawApprovalState = .pending) -> OpenClawApprovalEntry {
        .init(id: "\(kind.rawValue):\(id)", nativeID: id, revision: "revision", kind: kind, sessionKey: sessionKey,
              command: kind == .execution ? "echo native command" : nil, host: kind == .execution ? "gateway" : nil,
              nodeID: nil, cwd: nil, warningText: nil, title: kind == .plugin ? "Native plugin" : nil,
              description: kind == .plugin ? "Review native plugin action" : nil, severity: nil, toolName: nil,
              choices: [.once, .deny], expiresAt: .distantFuture, state: state)
    }

    private func task(_ id: String, source: String = "claude-code", status: TaskStatus = .running,
                      path: String = "/work/app") -> AgentTask {
        .init(id: id, source: source, title: id, status: status, createdAt: .distantPast,
              updatedAt: .distantPast, taskURL: URL(fileURLWithPath: path).absoluteString)
    }

    private func nativeEntry(_ id: String, questions: [String], answered: Set<String> = []) -> CodexQuestionEntry {
        .init(group: .init(id: id, hostID: "local", conversationID: id, turnID: "turn", sourceItemID: "item",
                          kind: .asynchronous, questions: questions.map {
                              .init(id: $0, header: "", prompt: $0, options: [])
                          }), drafts: [:], pageIndex: 0,
              states: Dictionary(uniqueKeysWithValues: questions.map { ($0, answered.contains($0) ? .answered : .editing) }),
              availability: .ready, binding: .init(epoch: UUID(), ownerClientID: "owner"), revision: 1)
    }
}
