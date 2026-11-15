import Foundation
import IslandCore

/// Keeps drafts across form navigation, while rejecting callbacks from forms
/// that disappeared after their request ended or its meaning changed.
struct QuestionAnswerDraftCache {
    private var liveQuestions: [UUID: [AgentQuestion]] = [:]
    private var drafts: [UUID: QuestionAnswerDraft] = [:]

    subscript(id: UUID) -> QuestionAnswerDraft? { drafts[id] }

    mutating func reconcile(_ requests: [AgentActionRequest]) {
        liveQuestions = requests.reduce(into: [:]) { $0[$1.id] = $1.questions }
        drafts = drafts.filter { liveQuestions[$0.key] == $0.value.questions }
    }

    mutating func save(_ draft: QuestionAnswerDraft, for id: UUID) {
        guard liveQuestions[id] == draft.questions else { return }
        drafts[id] = draft
    }

    /// Whether a question on a card other than `id` is being answered in its
    /// text editor. While one is, Command-Return belongs to that editor, so
    /// no other card may bind it.
    func hasFreeTextOpen(otherThan id: UUID) -> Bool {
        drafts.contains { $0.key != id && $0.value.isWritingFreeText }
    }
}

/// Pure, deterministic draft state for a progressive AskUserQuestion flow.
///
/// Keeping answer and navigation rules outside SwiftUI makes the safety
/// boundary testable without relying on view timing or accessibility actions:
/// each question uses either selected options or free text, inactive drafts
/// survive mode changes, and Core validates every answer before navigation or send.
struct QuestionAnswerDraft: Equatable {
    enum Outcome: Equatable {
        case blocked
        case advanced
        case submit([AgentQuestionAnswer])
    }

    let questions: [AgentQuestion]
    private(set) var currentIndex: Int
    private var selections: [String: Set<String>]
    private var freeTextQuestions: Set<String>
    private var texts: [String: String]

    /// A retained draft is valid only for the exact question payload. A
    /// reused request/question ID is not sufficient when wording, options,
    /// order or selection rules changed while the form was off screen.
    init(questions: [AgentQuestion], restoring saved: QuestionAnswerDraft? = nil) {
        if let saved, saved.questions == questions {
            self = saved
            return
        }
        self.questions = questions
        currentIndex = 0
        selections = [:]
        freeTextQuestions = []
        texts = [:]
    }

    var currentQuestion: AgentQuestion? {
        guard questions.indices.contains(currentIndex) else { return nil }
        return questions[currentIndex]
    }

    var isLastQuestion: Bool {
        !questions.isEmpty && currentIndex == questions.count - 1
    }

    /// The question on screen is being answered in the text editor.
    var isWritingFreeText: Bool {
        currentQuestion.map(isFreeText(for:)) ?? false
    }

    func hasAnswer(for question: AgentQuestion) -> Bool {
        answer(for: question) != nil
    }

    func isFreeText(for question: AgentQuestion) -> Bool {
        questions.contains(question) && freeTextQuestions.contains(question.id)
    }

    mutating func useFreeText(in question: AgentQuestion) {
        guard questions.contains(question) else { return }
        freeTextQuestions.insert(question.id)
    }

    func text(for question: AgentQuestion) -> String {
        guard questions.contains(question) else { return "" }
        return texts[question.id] ?? ""
    }

    mutating func setText(_ text: String, in question: AgentQuestion) {
        guard questions.contains(question) else { return }
        // A late editor callback may update its draft, but cannot change modes.
        texts[question.id] = text
    }

    func isSelected(_ option: AgentQuestionOption, in question: AgentQuestion) -> Bool {
        questions.contains(question) && question.options.contains(option)
            && !isFreeText(for: question) && selections[question.id]?.contains(option.label) == true
    }

    mutating func toggle(_ option: AgentQuestionOption, in question: AgentQuestion) {
        guard questions.contains(question), question.options.contains(option) else { return }
        let wasFreeText = freeTextQuestions.remove(question.id) != nil

        if question.allowsMultipleSelection {
            var selected = selections[question.id] ?? []
            if !wasFreeText && selected.contains(option.label) {
                selected.remove(option.label)
            } else {
                selected.insert(option.label)
            }
            selections[question.id] = selected
        } else {
            selections[question.id] = [option.label]
        }
    }

    @discardableResult
    mutating func goBack() -> Bool {
        guard currentIndex > 0 else { return false }
        currentIndex -= 1
        return true
    }

    mutating func advanceOrSubmit() -> Outcome {
        guard let question = currentQuestion, hasAnswer(for: question) else {
            return .blocked
        }

        if !isLastQuestion {
            currentIndex += 1
            return .advanced
        }

        guard let answers else { return .blocked }
        return .submit(answers)
    }

    var answers: [AgentQuestionAnswer]? {
        let canonical = questions.compactMap { answer(for: $0) }
        return canonical.count == questions.count ? canonical : nil
    }

    private func answer(for question: AgentQuestion) -> AgentQuestionAnswer? {
        guard questions.contains(question) else { return nil }
        let draft: AgentQuestionAnswer
        if isFreeText(for: question) {
            draft = AgentQuestionAnswer(question: question.question, freeText: text(for: question))
        } else {
            let selected = selections[question.id] ?? []
            draft = AgentQuestionAnswer(
                question: question.question,
                selectedLabels: question.options.map(\.label).filter(selected.contains)
            )
        }
        return draft.canonicalized(for: question)
    }
}
