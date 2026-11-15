import XCTest
@testable import IslandAppLib
import IslandCore

/// The next request takes over the panel's shortcuts at once when the user
/// answered the one before it, and not when that one removed itself.
final class RequestShortcutHoldTests: XCTestCase {
    private let a = UUID(), b = UUID(), c = UUID()
    private let token = UUID()

    func testAnsweringARequestHereHandsTheShortcutsOnAtOnce() {
        var hold = RequestShortcutHold()
        hold.noteAnsweredHere(a)
        hold.observe(previous: [a, b], current: [b], wasBeingWrittenTo: { _ in false }, token: token)
        XCTAssertFalse(hold.isActive, "answering several requests in a row stays quick")
    }

    func testARequestThatExpiredHoldsTheShortcutsForAMoment() {
        var hold = RequestShortcutHold()
        hold.observe(previous: [a, b], current: [b], wasBeingWrittenTo: { _ in false }, token: token)
        XCTAssertTrue(hold.isActive)
        XCTAssertEqual(hold.graceToken, token)
        XCTAssertFalse(hold.explainsItself)

        hold.endGrace(UUID())
        XCTAssertTrue(hold.isActive, "an older timer cannot end a newer hold")
        hold.endGrace(token)
        XCTAssertFalse(hold.isActive)
    }

    func testARequestThatLeftWhileBeingWrittenToHoldsUntilTheUserActs() {
        var hold = RequestShortcutHold()
        hold.observe(previous: [a, b], current: [b], wasBeingWrittenTo: { $0 == self.a }, token: token)
        XCTAssertTrue(hold.isActive)
        XCTAssertNil(hold.graceToken, "no delay is long enough for someone finishing a sentence")
        XCTAssertTrue(hold.explainsItself)

        // A later, ordinary expiry must not downgrade it to a timed hold.
        hold.observe(previous: [b, c], current: [c], wasBeingWrittenTo: { _ in false }, token: UUID())
        XCTAssertNil(hold.graceToken)
        XCTAssertTrue(hold.isActive)

        hold.endOnInteraction()
        XCTAssertFalse(hold.isActive)
    }

    func testTheHoldOutlastsAnEmptyQueue() {
        // The composed request expires with nothing else pending; a request
        // that arrives next must still not inherit the Command-Return.
        var hold = RequestShortcutHold()
        hold.observe(previous: [a], current: [], wasBeingWrittenTo: { _ in true }, token: token)
        hold.observe(previous: [], current: [b], wasBeingWrittenTo: { _ in false }, token: UUID())
        XCTAssertTrue(hold.isActive)
        XCTAssertTrue(hold.explainsItself)
    }

    func testARefusedAnswerDoesNotCountAsAnswered() {
        var hold = RequestShortcutHold()
        hold.noteAnsweredHere(a)
        hold.forgetAnswer(a)
        hold.observe(previous: [a, b], current: [b], wasBeingWrittenTo: { _ in false }, token: token)
        XCTAssertTrue(hold.isActive, "the request had already gone when the answer was sent")
    }

    func testNothingLeavingAndNewArrivalsNeverStartAHold() {
        var hold = RequestShortcutHold()
        hold.observe(previous: [a], current: [a], wasBeingWrittenTo: { _ in true }, token: token)
        hold.observe(previous: [a], current: [a, b], wasBeingWrittenTo: { _ in true }, token: token)
        XCTAssertFalse(hold.isActive)
    }

    func testWhileAReasonIsWrittenOnOneCardNoOtherCardMayBindTheShortcuts() {
        var drafts = DenialReasonDraftCache()
        XCTAssertFalse(drafts.hasOpenDraft(otherThan: a))
        drafts.save("", for: b)
        XCTAssertTrue(drafts.hasOpenDraft(otherThan: a), "an empty draft is still an open editor")
        XCTAssertFalse(drafts.hasOpenDraft(otherThan: b), "the card being written on keeps its own")
        drafts.save(nil, for: b)
        XCTAssertFalse(drafts.hasOpenDraft(otherThan: a))
    }

    func testWhileAQuestionIsAnsweredInWordsOnOneCardNoOtherCardMayBindTheShortcuts() {
        let question = AgentQuestion(question: "Which?", header: "Pick", options: [.init(label: "A"), .init(label: "B")])
        let asking = AgentActionRequest(source: "claude-code", sessionId: "q", kind: .question, title: "Q", message: "",
                                        questions: [question])
        let other = AgentActionRequest(source: "claude-code", sessionId: "p", kind: .permission, title: "P", message: "")
        var cache = QuestionAnswerDraftCache()
        cache.reconcile([other, asking])
        var draft = QuestionAnswerDraft(questions: [question])
        cache.save(draft, for: asking.id)
        XCTAssertFalse(cache.hasFreeTextOpen(otherThan: other.id), "choosing among options uses no editor")

        draft.useFreeText(in: question)
        cache.save(draft, for: asking.id)
        XCTAssertTrue(cache.hasFreeTextOpen(otherThan: other.id))
        XCTAssertFalse(cache.hasFreeTextOpen(otherThan: asking.id), "the card being written on keeps its own")

        cache.reconcile([other])
        XCTAssertFalse(cache.hasFreeTextOpen(otherThan: other.id), "the gate leaves with the request")
    }

    func testAnEditorLeftEmptyClosesWithThePanel() {
        var drafts = DenialReasonDraftCache()
        drafts.save("  \n", for: a)
        drafts.save("Use staging.", for: b)
        drafts.discardEmpty()
        XCTAssertNil(drafts[a])
        XCTAssertEqual(drafts[b], "Use staging.", "what the user wrote is kept")
    }

    func testAQuestionBeingAnsweredInWordsCountsAsBeingWrittenTo() {
        let question = AgentQuestion(question: "Which?", header: "Pick", options: [.init(label: "A"), .init(label: "B")])
        var draft = QuestionAnswerDraft(questions: [question])
        XCTAssertFalse(draft.isWritingFreeText)
        draft.useFreeText(in: question)
        XCTAssertTrue(draft.isWritingFreeText)
        draft.toggle(question.options[0], in: question)
        XCTAssertFalse(draft.isWritingFreeText, "choosing an option leaves the editor")
    }

    func testAReasonThatCannotBeSentSaysWhy() {
        XCTAssertNil(DenialReasonPresentation.problem(with: "", language: .english), "nothing typed, nothing to explain")
        XCTAssertNil(DenialReasonPresentation.problem(with: "Use staging 🙅‍♂️", language: .english))
        XCTAssertEqual(
            DenialReasonPresentation.problem(with: String(repeating: "x", count: AgentDenialReason.maximumCharacters + 1),
                                             language: .english),
            "Your reason is too long. Shorten it before sending."
        )
        XCTAssertEqual(DenialReasonPresentation.problem(with: "bell\u{0007}", language: .english),
                       "Your reason has a character that cannot be sent. Remove it and try again.")
        XCTAssertEqual(DenialReasonPresentation.problem(with: "bell\u{0007}", language: .simplifiedChinese),
                       "理由里有无法发送的字符，请删除后重试。")
    }
}
