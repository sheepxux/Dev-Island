import XCTest
@testable import IslandCore
@testable import IslandAppLib

final class NativeQuestionPresentationTests: XCTestCase {
    func testCollapsedCountCountsUnresolvedQuestionsInsteadOfGroups() {
        let snapshot = NativeQuestionPresentationSnapshot(entries: [
            entry(ids: ["a", "b", "c"], states: ["c": .answered]),
            entry(groupID: "other", ids: ["d"], availability: .turnEnded)
        ])
        XCTAssertEqual(snapshot.pendingCount, 2)
        XCTAssertEqual(snapshot.candidates.count, 2)
    }

    func testReconnectionDoesNotReannounceButNewQuestionInSameGroupDoes() {
        var tracker = NativeQuestionAttentionTracker()
        XCTAssertEqual(tracker.consume(snapshot(entry(ids: ["a"]))), "conversation")
        XCTAssertNil(tracker.consume(snapshot(entry(ids: ["a"], availability: .disconnected))))
        XCTAssertNil(tracker.consume(snapshot(entry(ids: ["a"]))))
        XCTAssertEqual(tracker.consume(snapshot(entry(ids: ["a", "b"]))), "conversation")
        XCTAssertNil(tracker.consume(snapshot(entry(ids: ["a", "b"]))))
    }

    func testEndedOrHandledQuestionNeverBecomesFreshAttention() {
        var tracker = NativeQuestionAttentionTracker()
        XCTAssertNil(tracker.consume(snapshot(entry(ids: ["ended"], availability: .turnEnded))))
        XCTAssertNil(tracker.consume(snapshot(entry(ids: ["ended"]))))
        XCTAssertNil(tracker.consume(snapshot(entry(ids: ["handled"], states: ["handled": .answered]))))
        XCTAssertNil(tracker.consume(snapshot(entry(ids: ["handled"]))))
    }

    func testInitiallyVerifyingQuestionCanAnnounceAfterVerification() {
        var tracker = NativeQuestionAttentionTracker()
        XCTAssertNil(tracker.consume(snapshot(entry(ids: ["a"], availability: .waitingForSnapshot))))
        XCTAssertEqual(tracker.consume(snapshot(entry(ids: ["a"]))), "conversation")
        XCTAssertNil(tracker.consume(snapshot(entry(ids: ["a"], states: ["a": .outcomeUnknown]))))
        XCTAssertNil(tracker.consume(snapshot(entry(ids: ["a"]))), "A safe retry must not reopen the island")
    }

    func testRefreshingAndDisconnectingKeepPendingCountWithoutNewAttention() {
        var tracker = NativeQuestionAttentionTracker()
        for (index, availability) in [CodexQuestionAvailability.ready, .waitingForSnapshot, .disconnected, .ready].enumerated() {
            let presentation = snapshot(entry(ids: ["a", "b"], availability: availability, states: ["b": .answered]))
            XCTAssertEqual(presentation.pendingCount, 1)
            if availability == .waitingForSnapshot || availability == .disconnected {
                XCTAssertTrue(presentation.candidates.isEmpty)
            }
            XCTAssertEqual(tracker.consume(presentation), index == 0 ? "conversation" : nil)
        }
    }

    func testEndedUnsupportedAndTerminalQuestionsNeverCountAsPending() {
        let presentation = NativeQuestionPresentationSnapshot(entries: [
            entry(groupID: "ended", ids: ["a"], availability: .turnEnded),
            entry(groupID: "unsupported", ids: ["b"], availability: .unsupported),
            entry(groupID: "terminal", ids: ["c", "d"], availability: .disconnected,
                  states: ["c": .answered, "d": .withdrawn])
        ])
        XCTAssertEqual(presentation.pendingCount, 0)
        XCTAssertTrue(presentation.candidates.isEmpty)
    }

    func testEndedQuestionsLeaveCurrentQuestionAndOrdinaryTaskVisible() {
        let old = entry(groupID: "old", conversationID: "old-session", ids: ["old-question"], availability: .turnEnded)
        let oldInCurrentSession = entry(groupID: "old-current", ids: ["earlier-question"], availability: .turnEnded)
        let current = entry(groupID: "current", ids: ["current-question"])
        let entries = [old, oldInCurrentSession, current]
        let tasks = ["old-session", "conversation"].map {
            AgentTask(id: $0, source: "codex", title: $0, status: .running,
                      createdAt: .distantPast, updatedAt: .distantPast, taskURL: "")
        }
        let list = NativeQuestionListPresentation(entries: entries)
        let attention = IslandAttentionPresentation(tasks: tasks, requests: [], nativeEntries: entries, queue: .init())
        XCTAssertEqual(list.entries.map(\.id), [current.id])
        XCTAssertTrue(list.fallbackEntries.isEmpty)
        XCTAssertEqual(attention.items.map(\.id), [.nativeQuestion(current.id)])
        XCTAssertEqual(attention.count, 1)
        let represented = attention.representedTaskIDs.union(list.representedTaskIDs)
        XCTAssertEqual(tasks.filter { !represented.contains($0.identity) }.map(\.id), ["old-session"],
                       "A retired question must not continue replacing its ordinary session row")
    }

    func testUnsupportedCurrentQuestionRemainsNeutralWithoutPendingCount() {
        for ids in [["question"], []] {
            let unsupported = entry(ids: ids, availability: .unsupported)
            let list = NativeQuestionListPresentation(entries: [unsupported])
            XCTAssertEqual(list.entries.map(\.id), [unsupported.id])
            XCTAssertEqual(list.fallbackEntries.map(\.id), [unsupported.id])
            XCTAssertEqual(NativeQuestionListPresentation.label(for: unsupported), .nativeFallback)
            XCTAssertEqual(NativeQuestionListPresentation.label(for: unsupported).rawValue, "Continue in Codex")
            XCTAssertEqual(snapshot(unsupported).pendingCount, 0)
            XCTAssertTrue(IslandAttentionPresentation(tasks: [], requests: [], nativeEntries: [unsupported],
                                                     queue: .init()).items.isEmpty)
        }
    }

    func testPendingQuestionIsRemovedAsSoonAsItsTurnEnds() {
        var question = entry(ids: ["question"])
        question.drafts["question"] = .init(mode: .text, text: "Retained draft")
        XCTAssertEqual(NativeQuestionListPresentation(entries: [question]).entries.map(\.id), [question.id])
        XCTAssertEqual(NativeQuestionListPresentation.label(for: question), .question)
        XCTAssertEqual(receiptObservation(nil, others: [question]).displayedListIDs.count, 1)

        question.availability = .turnEnded
        let list = NativeQuestionListPresentation(entries: [question])
        XCTAssertTrue(list.entries.isEmpty)
        XCTAssertTrue(list.fallbackEntries.isEmpty)
        XCTAssertTrue(list.representedTaskIDs.isEmpty)
        XCTAssertEqual(snapshot(question).pendingCount, 0)
        XCTAssertTrue(receiptObservation(nil, others: [question]).displayedListIDs.isEmpty)
        XCTAssertEqual(question.currentDraft?.text, "Retained draft")
        XCTAssertEqual(receiptObservation(question).question?.id, "question",
                       "The selected editor can still show the native fallback with its draft")
    }

    func testHiddenEndedQuestionCannotCreateAListAnswerReceiptLater() {
        var ended = entry(ids: ["question"], availability: .turnEnded)
        var tracker = NativeQuestionReceiptTracker()
        tracker.observe(receiptObservation(nil, others: [ended]))
        ended.states["question"] = .answered
        tracker.observe(receiptObservation(nil, others: [ended]))
        XCTAssertTrue(tracker.receipts.isEmpty, "An invisible old question was not a displayed list row")
    }

    func testRefreshKeepsSendFooterAndNoticeIdentityAcrossRevisions() {
        var checking = entry(ids: ["a", "b"], availability: .waitingForSnapshot)
        let before = NativeQuestionStatusPresentation(entry: checking)
        XCTAssertFalse(before.checksStatusInFooter)
        XCTAssertNotNil(before.snapshotNoticeIdentity)
        checking.revision += 1
        XCTAssertEqual(NativeQuestionStatusPresentation(entry: checking), before)
        checking.pageIndex = 1
        XCTAssertNotEqual(NativeQuestionStatusPresentation(entry: checking).snapshotNoticeIdentity, before.snapshotNoticeIdentity)
        checking.availability = .ready
        XCTAssertNil(NativeQuestionStatusPresentation(entry: checking).snapshotNoticeIdentity)
    }

    func testUnconfirmedOutcomeKeepsImmediateStatusCheckInsteadOfRefreshDelay() {
        for state in [CodexQuestionState.awaitingConfirmation, .outcomeUnknown] {
            let presentation = NativeQuestionStatusPresentation(entry:
                entry(ids: ["a"], availability: .waitingForSnapshot, states: ["a": state]))
            XCTAssertTrue(presentation.checksStatusInFooter)
            XCTAssertNil(presentation.snapshotNoticeIdentity)
        }
    }

    func testOnlyNativeAnsweredTransitionStartsHandledReceipt() {
        var tracker = NativeQuestionReceiptTracker()
        for state in [CodexQuestionState.editing, .submitting, .awaitingConfirmation, .outcomeUnknown, .withdrawn] {
            let selected = entry(ids: ["a"], states: ["a": state])
            XCTAssertFalse(tracker.observe(receiptObservation(selected)))
            XCTAssertNil(tracker.receipt)
        }
        let answered = entry(ids: ["a"], states: ["a": .answered])
        XCTAssertFalse(tracker.observe(receiptObservation(answered)))
        XCTAssertNotNil(tracker.receipt)
    }

    func testAnsweredReceiptCompletesOnceAndDuplicateSnapshotDoesNotRestartIt() throws {
        var tracker = NativeQuestionReceiptTracker()
        tracker.observe(receiptObservation(entry(ids: ["a"])))
        var answered = entry(ids: ["a"], states: ["a": .answered])
        tracker.observe(receiptObservation(answered))
        let id = try XCTUnwrap(tracker.receipt?.id)
        answered.revision += 10
        tracker.observe(receiptObservation(answered))
        XCTAssertEqual(tracker.receipt?.id, id)
        XCTAssertEqual(tracker.complete(id: id, current: receiptObservation(answered), selectedEntry: answered), .collapse)
        XCTAssertNil(tracker.complete(id: id, current: receiptObservation(answered), selectedEntry: answered))
        tracker.observe(receiptObservation(answered))
        XCTAssertNil(tracker.receipt)
    }

    func testOpeningAlreadyAnsweredQuestionNeverStartsDismissal() {
        var tracker = NativeQuestionReceiptTracker()
        let answered = entry(ids: ["a"], states: ["a": .answered])
        tracker.observe(receiptObservation(answered, live: false))
        tracker.observe(receiptObservation(answered))
        XCTAssertNil(tracker.receipt)
        tracker.observe(receiptObservation(entry(ids: ["other"])))
        tracker.observe(receiptObservation(answered))
        XCTAssertNil(tracker.receipt)
    }

    func testReceiptCancelsWhenUserNavigatesAway() throws {
        let answered = entry(ids: ["a"], states: ["a": .answered])
        for changed in [receiptObservation(nil), receiptObservation(entry(ids: ["other"]))] {
            var tracker = NativeQuestionReceiptTracker()
            tracker.observe(receiptObservation(entry(ids: ["a"])))
            tracker.observe(receiptObservation(answered))
            let id = try XCTUnwrap(tracker.receipt?.id)
            XCTAssertFalse(tracker.observe(changed))
            XCTAssertNil(tracker.receipt)
            XCTAssertNil(tracker.complete(id: id, current: receiptObservation(answered), selectedEntry: answered))
        }
    }

    func testExplicitClosePreservesReceiptDuringFadeThenClearsWithoutReplaying() throws {
        let answered = entry(ids: ["a"], states: ["a": .answered])
        var tracker = NativeQuestionReceiptTracker()
        tracker.observe(receiptObservation(entry(ids: ["a"])))
        tracker.observe(receiptObservation(answered))
        let id = try XCTUnwrap(tracker.receipt?.id)
        let closing = receiptObservation(answered, live: false)
        tracker.observe(closing)
        XCTAssertEqual(tracker.receipt?.id, id, "The fading card must not flash back to the list")
        XCTAssertNil(tracker.complete(id: id, current: closing, selectedEntry: answered))
        tracker.panelDidHide()
        XCTAssertTrue(tracker.receipts.isEmpty)
        tracker.observe(receiptObservation(answered))
        XCTAssertTrue(tracker.receipts.isEmpty, "Opening an old answer must not replay its receipt")
    }

    func testClosingAndQuicklyReopeningCannotLeaveAnExpiredReceiptBlockingHover() throws {
        var tracker = NativeQuestionReceiptTracker()
        tracker.observe(receiptObservation(entry(ids: ["a"])))
        let answered = entry(ids: ["a"], states: ["a": .answered])
        tracker.observe(receiptObservation(answered))
        let id = try XCTUnwrap(tracker.receipt?.id)
        let closing = receiptObservation(answered, live: false)
        tracker.observe(closing)
        XCTAssertFalse(tracker.hasActiveReceipts)
        XCTAssertNil(tracker.complete(id: id, current: closing, selectedEntry: answered))
        XCTAssertTrue(tracker.observe(receiptObservation(answered)), "Return to pending questions on quick reopen")
        XCTAssertTrue(tracker.receipts.isEmpty)
    }

    func testNewQuestionOrHookKeepsReceiptAndPreventsCollapseEvenAfterWorkDisappears() throws {
        let answered = entry(ids: ["a"], states: ["a": .answered])
        let newQuestion = entry(groupID: "new-group", ids: ["b"])
        for interrupted in [receiptObservation(answered, others: [newQuestion]),
                            receiptObservation(answered, hooks: [UUID()])] {
            var tracker = NativeQuestionReceiptTracker()
            tracker.observe(receiptObservation(entry(ids: ["a"])))
            tracker.observe(receiptObservation(answered))
            let id = try XCTUnwrap(tracker.receipt?.id)
            XCTAssertFalse(tracker.observe(interrupted))
            tracker.observe(receiptObservation(answered))
            XCTAssertEqual(tracker.receipt?.id, id, "New work must not erase or restart the receipt")
            XCTAssertEqual(tracker.complete(id: id, current: receiptObservation(answered), selectedEntry: answered),
                           .questionList)
        }
    }

    func testAnswerAndNewQuestionInSameSnapshotStillShowReceipt() throws {
        var tracker = NativeQuestionReceiptTracker()
        tracker.observe(receiptObservation(entry(ids: ["a"])))
        let answered = entry(ids: ["a"], states: ["a": .answered])
        let current = receiptObservation(answered, others: [entry(groupID: "new", ids: ["b"])])
        XCTAssertFalse(tracker.observe(current))
        let id = try XCTUnwrap(tracker.receipt?.id)
        XCTAssertEqual(tracker.complete(id: id, current: current, selectedEntry: answered), .questionList)
    }

    func testNativeAnswerFromListRetainsVisibleQuestionUntilReceiptFinishes() throws {
        var tracker = NativeQuestionReceiptTracker()
        tracker.observe(receiptObservation(nil, others: [entry(ids: ["a"])]))
        let answered = entry(ids: ["a"], states: ["a": .answered])
        let current = receiptObservation(nil, others: [answered])
        tracker.observe(current)
        let receipt = try XCTUnwrap(tracker.listReceipts.first)
        XCTAssertEqual(receipt.question.id, "a")
        XCTAssertEqual(current.pendingIDs.count, 0, "A receipt is no longer pending work")
        XCTAssertTrue(tracker.hasActiveReceipts)
        tracker.observe(current)
        XCTAssertEqual(tracker.listReceipts.first?.id, receipt.id)
        XCTAssertEqual(tracker.complete(id: receipt.id, current: current, selectedEntry: nil), .collapse)
        XCTAssertEqual(tracker.listReceipts.first?.id, receipt.id, "Keep the row through collapse animation")
        XCTAssertFalse(tracker.hasActiveReceipts)
        XCTAssertNil(tracker.complete(id: receipt.id, current: current, selectedEntry: nil))
        tracker.panelDidHide()
        XCTAssertTrue(tracker.listReceipts.isEmpty)
    }

    func testListReceiptNeverClaimsUnconfirmedOrAlreadyAnsweredQuestion() {
        for state in [CodexQuestionState.submitting, .awaitingConfirmation, .outcomeUnknown, .withdrawn] {
            var tracker = NativeQuestionReceiptTracker()
            tracker.observe(receiptObservation(nil, others: [entry(ids: ["a"])]))
            tracker.observe(receiptObservation(nil, others: [entry(ids: ["a"], states: ["a": state])]))
            XCTAssertTrue(tracker.receipts.isEmpty)
        }
        var tracker = NativeQuestionReceiptTracker()
        let current = receiptObservation(nil, others: [entry(ids: ["a"], states: ["a": .answered])])
        tracker.observe(current)
        tracker.observe(current)
        XCTAssertTrue(tracker.receipts.isEmpty)
    }

    func testUnseenSiblingAnswerDoesNotCreateListReceipt() {
        var tracker = NativeQuestionReceiptTracker()
        tracker.observe(receiptObservation(nil, others: [entry(ids: ["a", "b"])]))
        tracker.observe(receiptObservation(nil, others: [entry(ids: ["a", "b"], states: ["b": .answered])]))
        XCTAssertTrue(tracker.receipts.isEmpty, "The row displayed a, not the sibling b")
    }

    func testListReceiptsFinishIndependentlyWithoutRestartingOthers() throws {
        let a = entry(groupID: "first", ids: ["a"])
        let b = entry(groupID: "second", ids: ["b"])
        let answeredA = entry(groupID: "first", ids: ["a"], states: ["a": .answered])
        let answeredB = entry(groupID: "second", ids: ["b"], states: ["b": .answered])
        var tracker = NativeQuestionReceiptTracker()
        tracker.observe(receiptObservation(nil, others: [a, b]))
        tracker.observe(receiptObservation(nil, others: [answeredA, b]))
        let firstID = try XCTUnwrap(tracker.listReceipts.first?.id)
        let current = receiptObservation(nil, others: [answeredA, answeredB])
        tracker.observe(current)
        XCTAssertEqual(tracker.listReceipts.count, 2)
        XCTAssertEqual(tracker.listReceipts.first?.id, firstID)
        let secondID = try XCTUnwrap(tracker.listReceipts.last?.id)
        XCTAssertEqual(tracker.complete(id: firstID, current: current, selectedEntry: nil), .keepVisible)
        XCTAssertEqual(tracker.listReceipts.map(\.id), [secondID])
        XCTAssertEqual(tracker.complete(id: secondID, current: current, selectedEntry: nil), .collapse)
    }

    func testEnteringAnotherQuestionPreservesListReceiptWithoutInterruptingDraft() throws {
        var tracker = NativeQuestionReceiptTracker()
        let answered = entry(ids: ["a"], states: ["a": .answered])
        let editing = entry(groupID: "other", ids: ["b"])
        tracker.observe(receiptObservation(nil, others: [entry(ids: ["a"]), editing]))
        tracker.observe(receiptObservation(nil, others: [answered, editing]))
        let id = try XCTUnwrap(tracker.listReceipts.first?.id)
        let hidden = receiptObservation(editing, others: [answered])
        XCTAssertFalse(tracker.observe(hidden))
        XCTAssertEqual(tracker.listReceipts.map(\.id), [id])
        XCTAssertNil(tracker.complete(id: id, current: hidden, selectedEntry: editing),
                     "A stale tray timer must neither erase the receipt nor leave the user's new draft")
        XCTAssertEqual(tracker.listReceipts.map(\.id), [id])
        let visible = receiptObservation(nil, others: [answered, editing])
        tracker.observe(visible)
        XCTAssertEqual(NativeQuestionPresentationSnapshot(entries: [answered, editing]).pendingCount, 1,
                       "Retaining the answered receipt must not restore it to the pending queue")
        XCTAssertEqual(tracker.complete(id: id, current: visible, selectedEntry: nil), .questionList)
        XCTAssertTrue(tracker.listReceipts.isEmpty)
    }

    func testReopeningDuringCollapseDoesNotKeepStaleAnsweredForm() throws {
        var tracker = NativeQuestionReceiptTracker()
        tracker.observe(receiptObservation(entry(ids: ["a"])))
        let answered = entry(ids: ["a"], states: ["a": .answered])
        let current = receiptObservation(answered)
        tracker.observe(current)
        let id = try XCTUnwrap(tracker.receipt?.id)
        XCTAssertEqual(tracker.complete(id: id, current: current, selectedEntry: answered), .collapse)
        tracker.observe(receiptObservation(answered, live: false))
        XCTAssertTrue(tracker.observe(current))
        XCTAssertTrue(tracker.receipts.isEmpty)
    }

    func testHandledReceiptShowsNextUnansweredSiblingRatherThanCollapsing() throws {
        var tracker = NativeQuestionReceiptTracker()
        tracker.observe(receiptObservation(entry(ids: ["a", "b", "c"], states: ["b": .answered])))
        let answered = entry(ids: ["a", "b", "c"], states: ["a": .answered, "b": .answered])
        tracker.observe(receiptObservation(answered))
        let id = try XCTUnwrap(tracker.receipt?.id)
        XCTAssertEqual(tracker.complete(id: id, current: receiptObservation(answered), selectedEntry: answered),
                       .nextQuestion(groupID: "group", pageIndex: 2))
    }

    func testExistingOtherQuestionOrHookReturnsToListInsteadOfCollapsing() throws {
        let answered = entry(ids: ["a"], states: ["a": .answered])
        let other = entry(groupID: "other-group", ids: ["b"])
        let hookID = UUID()
        for (others, hooks) in [([other], Set<UUID>()), ([], Set([hookID]))] {
            var tracker = NativeQuestionReceiptTracker()
            tracker.observe(receiptObservation(entry(ids: ["a"]), others: others, hooks: hooks))
            let current = receiptObservation(answered, others: others, hooks: hooks)
            tracker.observe(current)
            let id = try XCTUnwrap(tracker.receipt?.id)
            XCTAssertEqual(tracker.complete(id: id, current: current, selectedEntry: answered), .questionList)
        }
    }

    private func receiptObservation(_ selected: CodexQuestionEntry?, others: [CodexQuestionEntry] = [],
                                    live: Bool = true, hooks: Set<UUID> = []) -> NativeQuestionReceiptObservation {
        NativeQuestionReceiptObservation(selectedEntry: selected,
            entries: selected.map { [$0] + others } ?? others, isLive: live, hookIDs: hooks)
    }

    private func snapshot(_ entry: CodexQuestionEntry) -> NativeQuestionPresentationSnapshot {
        NativeQuestionPresentationSnapshot(entries: [entry])
    }

    private func entry(
        groupID: String = "group",
        conversationID: String = "conversation",
        ids: [String],
        availability: CodexQuestionAvailability = .writeNotVerified,
        states: [String: CodexQuestionState] = [:]
    ) -> CodexQuestionEntry {
        let questions = ids.map {
            CodexNativeQuestion(id: $0, header: "", prompt: "Same prompt", options: [])
        }
        return CodexQuestionEntry(
            group: CodexNativeQuestionGroup(id: groupID, hostID: "local", conversationID: conversationID,
                                            turnID: "turn", sourceItemID: "item", kind: .asynchronous,
                                            questions: questions),
            drafts: [:], pageIndex: 0,
            states: Dictionary(uniqueKeysWithValues: ids.map { ($0, states[$0] ?? .editing) }),
            availability: availability,
            binding: CodexQuestionBinding(epoch: UUID(), ownerClientID: "owner"), revision: 1
        )
    }
}
