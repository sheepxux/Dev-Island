import XCTest
@testable import IslandAppLib
import IslandCore

final class QuestionAnswerDraftTests: XCTestCase {
    func testFreeTextRejectsBlankAndOversizedDraftsWithoutTruncation() {
        let question = fixtures()[0]
        var draft = QuestionAnswerDraft(questions: [question])
        draft.toggle(question.options[0], in: question)
        draft.useFreeText(in: question)
        let byteHeavyCharacter = "a\u{0301}\u{0302}\u{0303}\u{0304}"
        let overByteLimit = String(repeating: byteHeavyCharacter,
            count: AgentQuestionAnswer.maximumFreeTextBytes / byteHeavyCharacter.utf8.count + 1)
        XCTAssertLessThanOrEqual(overByteLimit.count, AgentQuestionAnswer.maximumFreeTextCharacters)
        XCTAssertGreaterThan(overByteLimit.utf8.count, AgentQuestionAnswer.maximumFreeTextBytes)

        for invalid in ["", " \n\t", String(repeating: "a", count: AgentQuestionAnswer.maximumFreeTextCharacters + 1), overByteLimit] {
            draft.setText(invalid, in: question)
            XCTAssertEqual(draft.text(for: question), invalid, "Invalid input remains available for editing")
            XCTAssertFalse(draft.hasAnswer(for: question), "An inactive selected option cannot validate free text")
            XCTAssertNil(draft.answers)
            XCTAssertEqual(draft.advanceOrSubmit(), .blocked)
        }

        let maximumLength = String(repeating: "a", count: AgentQuestionAnswer.maximumFreeTextCharacters)
        draft.setText(maximumLength, in: question)
        XCTAssertTrue(draft.hasAnswer(for: question))
        XCTAssertEqual(draft.advanceOrSubmit(), .submit([.init(question: question.question, freeText: maximumLength)]))
    }

    func testSwitchingAnswerModesRetainsBothDraftsAndMakesClickedOptionSelected() {
        let question = fixtures()[1]
        var draft = QuestionAnswerDraft(questions: [question])
        draft.toggle(question.options[2], in: question)
        draft.toggle(question.options[0], in: question)
        draft.useFreeText(in: question)
        draft.setText("A different check\nwith details", in: question)
        XCTAssertTrue(draft.isFreeText(for: question))
        XCTAssertTrue(question.options.allSatisfy { !draft.isSelected($0, in: question) })
        XCTAssertEqual(draft.answers, [.init(question: question.question, freeText: "A different check\nwith details")])

        draft.toggle(question.options[0], in: question)
        XCTAssertFalse(draft.isFreeText(for: question))
        XCTAssertTrue(draft.isSelected(question.options[0], in: question), "Clicking a hidden former selection returns with that choice selected")
        XCTAssertTrue(draft.isSelected(question.options[2], in: question))
        XCTAssertEqual(draft.text(for: question), "A different check\nwith details")
        let selectedAnswer = AgentQuestionAnswer(question: question.question,
            selectedLabels: [question.options[0].label, question.options[2].label])
        XCTAssertEqual(draft.answers, [selectedAnswer])

        draft.setText("Final editor callback", in: question)
        XCTAssertFalse(draft.isFreeText(for: question), "A late text binding cannot switch away from selected options")
        XCTAssertEqual(draft.answers, [selectedAnswer])
        draft.toggle(question.options[0], in: question)
        XCTAssertFalse(draft.isSelected(question.options[0], in: question), "Normal multi-selection still toggles off")
        draft.useFreeText(in: question)
        XCTAssertEqual(draft.answers, [.init(question: question.question, freeText: "Final editor callback")])
    }

    func testFreeTextSurvivesNextAndBackAndSubmitsOriginalMultilineTextWithOtherChoices() {
        let questions = fixtures()
        let text = "  Keep this line, including its comma.\n第二行说明\n  "
        var draft = QuestionAnswerDraft(questions: questions)
        draft.useFreeText(in: questions[0])
        draft.setText(text, in: questions[0])
        XCTAssertEqual(draft.advanceOrSubmit(), .advanced)
        draft.toggle(questions[1].options[1], in: questions[1])

        XCTAssertTrue(draft.goBack())
        XCTAssertTrue(draft.isFreeText(for: questions[0]))
        XCTAssertEqual(draft.text(for: questions[0]), text)
        XCTAssertFalse(draft.isFreeText(for: questions[1]))
        XCTAssertEqual(draft.advanceOrSubmit(), .advanced)
        XCTAssertEqual(draft.advanceOrSubmit(), .submit([
            .init(question: questions[0].question, freeText: text),
            .init(question: questions[1].question, selectedLabels: [questions[1].options[1].label]),
        ]))
        XCTAssertEqual(draft.answers?.first?.wireValue, text, "Sending must not trim, flatten or split free text")
    }

    func testCollapsedFormCacheRestoresTextModesInactiveChoicesAndCurrentPage() throws {
        let questions = fixtures()
        let request = AgentActionRequest(source: "claude-code", sessionId: "draft", kind: .question,
                                         title: "Question", message: "", questions: questions)
        var draft = QuestionAnswerDraft(questions: questions)
        draft.useFreeText(in: questions[0])
        draft.setText("First answer\nwith detail", in: questions[0])
        XCTAssertEqual(draft.advanceOrSubmit(), .advanced)
        draft.toggle(questions[1].options[2], in: questions[1])
        draft.useFreeText(in: questions[1])
        draft.setText("Second unfinished draft", in: questions[1])
        var cache = QuestionAnswerDraftCache()
        cache.reconcile([request])
        cache.save(draft, for: request.id)
        cache.reconcile([request])

        var reopened = QuestionAnswerDraft(questions: questions, restoring: try XCTUnwrap(cache[request.id]))
        XCTAssertEqual(reopened, draft)
        XCTAssertEqual(reopened.currentIndex, 1)
        XCTAssertTrue(reopened.isFreeText(for: questions[0]))
        XCTAssertTrue(reopened.isFreeText(for: questions[1]))
        reopened.toggle(questions[1].options[0], in: questions[1])
        XCTAssertTrue(reopened.isSelected(questions[1].options[2], in: questions[1]))
        XCTAssertEqual(reopened.text(for: questions[1]), "Second unfinished draft")
        XCTAssertEqual(reopened.advanceOrSubmit(), .submit([
            .init(question: questions[0].question, freeText: "First answer\nwith detail"),
            .init(question: questions[1].question, selectedLabels: [questions[1].options[0].label, questions[1].options[2].label]),
        ]))
    }

    func testSingleSelectionReplacesThePreviousChoice() throws {
        let questions = fixtures()
        let question = questions[0]
        var draft = QuestionAnswerDraft(questions: questions)

        draft.toggle(question.options[0], in: question)
        draft.toggle(question.options[1], in: question)

        XCTAssertFalse(draft.isSelected(question.options[0], in: question))
        XCTAssertTrue(draft.isSelected(question.options[1], in: question))
        XCTAssertEqual(
            draft.answers,
            nil,
            "A choice for one question must never fabricate a complete submission"
        )
    }

    func testMultiSelectionTogglesAndPreservesVisibleOptionOrder() throws {
        let questions = fixtures()
        let question = questions[1]
        var draft = QuestionAnswerDraft(questions: questions)
        draft.toggle(questions[0].options[0], in: questions[0])
        XCTAssertEqual(draft.advanceOrSubmit(), .advanced)

        // Select out of order. The submission must still follow the visible
        // option order so Claude receives a stable wire value.
        draft.toggle(question.options[2], in: question)
        draft.toggle(question.options[0], in: question)
        XCTAssertEqual(
            draft.advanceOrSubmit(),
            .submit([
                AgentQuestionAnswer(
                    question: questions[0].question,
                    selectedLabels: [questions[0].options[0].label]
                ),
                AgentQuestionAnswer(
                    question: question.question,
                    selectedLabels: [question.options[0].label, question.options[2].label]
                ),
            ])
        )

        draft.toggle(question.options[0], in: question)
        XCTAssertFalse(draft.isSelected(question.options[0], in: question))
        XCTAssertTrue(draft.isSelected(question.options[2], in: question))
    }

    func testNextAndBackPreserveTheDraft() {
        let questions = fixtures()
        var draft = QuestionAnswerDraft(questions: questions)

        XCTAssertEqual(draft.advanceOrSubmit(), .blocked)
        draft.toggle(questions[0].options[0], in: questions[0])
        XCTAssertEqual(draft.advanceOrSubmit(), .advanced)
        XCTAssertEqual(draft.currentIndex, 1)

        XCTAssertTrue(draft.goBack())
        XCTAssertEqual(draft.currentIndex, 0)
        XCTAssertTrue(draft.isSelected(questions[0].options[0], in: questions[0]))
        XCTAssertFalse(draft.goBack())
    }

    func testLastQuestionCannotSubmitWhileAnyAnswerIsMissing() {
        let questions = fixtures()
        var draft = QuestionAnswerDraft(questions: questions)
        draft.toggle(questions[0].options[0], in: questions[0])
        XCTAssertEqual(draft.advanceOrSubmit(), .advanced)

        XCTAssertEqual(draft.advanceOrSubmit(), .blocked)
        XCTAssertNil(draft.answers)
        XCTAssertEqual(draft.currentIndex, 1)
    }

    func testCompleteTwoQuestionFlowSubmitsCanonicalAnswers() {
        let questions = fixtures()
        var draft = QuestionAnswerDraft(questions: questions)

        draft.toggle(questions[0].options[1], in: questions[0])
        XCTAssertEqual(draft.advanceOrSubmit(), .advanced)
        draft.toggle(questions[1].options[1], in: questions[1])
        draft.toggle(questions[1].options[2], in: questions[1])

        XCTAssertEqual(
            draft.advanceOrSubmit(),
            .submit([
                AgentQuestionAnswer(
                    question: questions[0].question,
                    selectedLabels: [questions[0].options[1].label]
                ),
                AgentQuestionAnswer(
                    question: questions[1].question,
                    selectedLabels: [
                        questions[1].options[1].label,
                        questions[1].options[2].label,
                    ]
                ),
            ])
        )
    }

    func testRestoringAfterLeavingTheFormPreservesSelectionsAndCurrentPage() {
        let questions = fixtures()
        var saved = QuestionAnswerDraft(questions: questions)
        saved.toggle(questions[0].options[1], in: questions[0])
        XCTAssertEqual(saved.advanceOrSubmit(), .advanced)
        saved.toggle(questions[1].options[2], in: questions[1])

        var restored = QuestionAnswerDraft(questions: questions, restoring: saved)
        XCTAssertEqual(restored.currentIndex, 1)
        XCTAssertTrue(restored.isSelected(questions[0].options[1], in: questions[0]))
        XCTAssertTrue(restored.isSelected(questions[1].options[2], in: questions[1]))
        XCTAssertEqual(restored, saved)
        XCTAssertEqual(restored.advanceOrSubmit(), .submit([
            .init(question: questions[0].question, selectedLabels: [questions[0].options[1].label]),
            .init(question: questions[1].question, selectedLabels: [questions[1].options[2].label]),
        ]))
    }

    func testSameQuestionIDWithChangedMeaningNeverRestoresEitherAnswerMode() {
        let original = fixtures()[0]
        var saved = QuestionAnswerDraft(questions: [original])
        saved.toggle(original.options[0], in: original)
        saved.useFreeText(in: original)
        saved.setText("An answer to the original question", in: original)
        let changed = [
            AgentQuestion(question: original.question, header: "Different context", options: original.options),
            AgentQuestion(question: original.question, header: original.header, options: [
                .init(label: original.options[0].label, description: "Now authorizes something different"),
                original.options[1],
            ]),
            AgentQuestion(question: original.question, header: original.header, options: Array(original.options.reversed())),
            AgentQuestion(question: original.question, header: original.header, options: original.options,
                          allowsMultipleSelection: true),
        ]
        for question in changed {
            XCTAssertEqual(question.id, original.id)
            let restored = QuestionAnswerDraft(questions: [question], restoring: saved)
            XCTAssertFalse(restored.hasAnswer(for: question))
            XCTAssertFalse(restored.isFreeText(for: question))
            XCTAssertEqual(restored.text(for: question), "")
            XCTAssertTrue(question.options.allSatisfy { !restored.isSelected($0, in: question) })
            XCTAssertNil(restored.answers)
        }
    }

    func testChangedQuestionOrderOrRemovedPageResetsDraftWithoutFabricatingAnswers() {
        let questions = fixtures()
        var saved = QuestionAnswerDraft(questions: questions)
        saved.toggle(questions[0].options[0], in: questions[0])
        XCTAssertEqual(saved.advanceOrSubmit(), .advanced)
        saved.toggle(questions[1].options[1], in: questions[1])
        saved.useFreeText(in: questions[0])
        saved.setText("First page draft", in: questions[0])
        saved.useFreeText(in: questions[1])
        saved.setText("Second page draft", in: questions[1])
        for changed in [Array(questions.reversed()), [questions[0]], []] {
            var restored = QuestionAnswerDraft(questions: changed, restoring: saved)
            XCTAssertEqual(restored.currentIndex, 0)
            XCTAssertEqual(restored.advanceOrSubmit(), .blocked)
            XCTAssertFalse(restored.hasAnswer(for: questions[0]))
            XCTAssertFalse(restored.hasAnswer(for: questions[1]))
            XCTAssertEqual(restored.text(for: questions[0]), "")
            XCTAssertEqual(restored.text(for: questions[1]), "")
        }
    }

    func testRetainedDraftRejectsLateDisappearAfterRequestResolutionInEitherOrder() {
        let questions = fixtures()
        let request = AgentActionRequest(source: "claude-code", sessionId: "draft", kind: .question,
                                         title: "Question", message: "", questions: questions)
        var draft = QuestionAnswerDraft(questions: questions)
        draft.toggle(questions[0].options[1], in: questions[0])
        draft.useFreeText(in: questions[0])
        draft.setText("Do not retain after resolution", in: questions[0])
        for callbackBeforeRemoval in [true, false] {
            var cache = QuestionAnswerDraftCache()
            cache.reconcile([request])
            cache.save(draft, for: request.id)
            XCTAssertEqual(cache[request.id], draft)
            if callbackBeforeRemoval { cache.save(draft, for: request.id) }
            cache.reconcile([])
            if !callbackBeforeRemoval { cache.save(draft, for: request.id) }
            XCTAssertNil(cache[request.id], "A resolved form must not revive its draft")
        }
    }

    func testRetainedDraftSurvivesUnrelatedRequestsButRejectsReusedIDWithChangedPayload() {
        let questions = fixtures()
        let request = AgentActionRequest(source: "claude-code", sessionId: "draft", kind: .question,
                                         title: "Question", message: "", questions: questions)
        let changed = AgentActionRequest(id: request.id, source: request.source, sessionId: request.sessionId,
                                         kind: .question, title: request.title, message: "",
                                         questions: Array(questions.reversed()))
        let unrelated = AgentActionRequest(source: "codex", sessionId: "other", kind: .permission,
                                           title: "Permission", message: "")
        var draft = QuestionAnswerDraft(questions: questions)
        draft.toggle(questions[0].options[0], in: questions[0])
        draft.useFreeText(in: questions[0])
        draft.setText("Only valid for the exact original payload", in: questions[0])
        var cache = QuestionAnswerDraftCache()
        cache.reconcile([request])
        cache.save(draft, for: request.id)
        cache.reconcile([unrelated, request])
        XCTAssertEqual(cache[request.id], draft)
        cache.reconcile([unrelated, changed])
        cache.save(draft, for: request.id)
        XCTAssertNil(cache[request.id])
    }

    private func fixtures() -> [AgentQuestion] {
        [
            AgentQuestion(
                question: "Where should approval happen?",
                header: "Surface",
                options: [
                    AgentQuestionOption(label: "Dev Island"),
                    AgentQuestionOption(label: "Claude Code"),
                ]
            ),
            AgentQuestion(
                question: "Which checks should run?",
                header: "Checks",
                options: [
                    AgentQuestionOption(label: "Unit tests"),
                    AgentQuestionOption(label: "Launch smoke"),
                    AgentQuestionOption(label: "Visual review"),
                ],
                allowsMultipleSelection: true
            ),
        ]
    }
}
