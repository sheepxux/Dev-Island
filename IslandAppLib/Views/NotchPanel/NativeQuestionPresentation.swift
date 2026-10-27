import Foundation
import IslandCore

extension CodexNativeQuestionGroup {
    var islandSource: String { hostID == "openclaw-local" ? "openclaw" : "codex" }
    var islandSourceName: String { islandSource == "openclaw" ? "OpenClaw" : "Codex" }
    var islandTaskIdentity: TaskIdentity { .init(source: islandSource, id: conversationID) }
}

/// List visibility is independent of retained drafts and an explicitly opened
/// editor. An ended turn no longer owns a card or hides its ordinary task row.
struct NativeQuestionListPresentation {
    enum Label: String {
        case question = "Codex question"
        case nativeFallback = "Continue in Codex"
    }

    let entries: [CodexQuestionEntry]
    let fallbackEntries: [CodexQuestionEntry]
    let representedTaskIDs: Set<TaskIdentity>

    init(entries: [CodexQuestionEntry]) {
        let visible = entries.filter(Self.isVisible)
        self.entries = visible
        fallbackEntries = visible.filter {
            NativeQuestionPresentationSnapshot(entries: [$0]).pendingCount == 0
        }
        representedTaskIDs = Set(visible.map {
            $0.group.islandTaskIdentity
        })
    }

    static func isVisible(_ entry: CodexQuestionEntry) -> Bool {
        guard entry.availability != .turnEnded else { return false }
        return entry.availability == .unsupported
            || !entry.group.questions.allSatisfy { entry.states[$0.id]?.isTerminal == true }
    }

    static func label(for entry: CodexQuestionEntry) -> Label {
        entry.availability == .unsupported || entry.availability == .turnEnded
            ? .nativeFallback : .question
    }

    static func displayedQuestion(for entry: CodexQuestionEntry) -> CodexNativeQuestion? {
        entry.currentState.isTerminal
            ? entry.group.questions.first { entry.states[$0.id]?.isTerminal == false }
            : entry.currentQuestion
    }
}

/// Keeps question attention separate from session status and draft changes.
struct NativeQuestionPresentationSnapshot: Equatable {
    struct Identity: Hashable {
        let groupID: String
        let questionID: String
    }

    struct Candidate: Equatable {
        let identity: Identity
        let conversationID: String
    }

    var pendingCount = 0
    var pendingIDs: Set<Identity> = []
    var candidates: [Candidate] = []
    var retiredIDs: Set<Identity> = []

    init(entries: [CodexQuestionEntry]) {
        for entry in entries {
            let available = entry.availability == .ready || entry.availability == .writeNotVerified
            for question in entry.group.questions {
                let identity = Identity(groupID: entry.id, questionID: question.id)
                guard let state = entry.states[question.id] else { continue }
                if state.isTerminal || entry.availability == .turnEnded {
                    retiredIDs.insert(identity)
                }
                guard !state.isTerminal, entry.availability != .turnEnded,
                      entry.availability != .unsupported else { continue }
                pendingCount += 1
                pendingIDs.insert(identity)
                if available && state == .editing {
                    candidates.append(Candidate(identity: identity, conversationID: entry.group.conversationID))
                }
            }
        }
    }
}

/// Refreshing a snapshot disables submission, but does not change its action.
/// Identity excludes revisions so repeated patches cannot postpone the notice forever.
struct NativeQuestionStatusPresentation: Equatable {
    let checksStatusInFooter: Bool
    let snapshotNoticeIdentity: NativeQuestionPresentationSnapshot.Identity?

    init(entry: CodexQuestionEntry?) {
        checksStatusInFooter = entry?.currentState == .outcomeUnknown
            || entry?.currentState == .awaitingConfirmation
        if let entry, entry.currentState == .editing, entry.availability == .waitingForSnapshot,
           let question = entry.currentQuestion {
            snapshotNoticeIdentity = .init(groupID: entry.id, questionID: question.id)
        } else {
            snapshotNoticeIdentity = nil
        }
    }
}

struct NativeQuestionAttentionTracker {
    private var announcedIDs: Set<NativeQuestionPresentationSnapshot.Identity> = []

    mutating func consume(_ snapshot: NativeQuestionPresentationSnapshot) -> String? {
        announcedIDs.formUnion(snapshot.retiredIDs)
        let next = snapshot.candidates.first { !announcedIDs.contains($0.identity) }
        // A single expansion covers all currently new questions. Reconnection,
        // another draft, or a safe retry must not reannounce the same question.
        announcedIDs.formUnion(snapshot.candidates.map(\.identity))
        return next?.conversationID
    }
}

/// Captures question identity independently of list filtering so an answer made
/// in Codex can replace the previously displayed row with a short receipt.
struct NativeQuestionReceiptObservation: Equatable {
    struct Question: Equatable {
        let question: CodexNativeQuestion
        let state: CodexQuestionState
    }

    let groupID: String?
    let question: CodexNativeQuestion?
    let state: CodexQuestionState?
    let isLive: Bool
    let pendingIDs: Set<NativeQuestionPresentationSnapshot.Identity>
    let hookIDs: Set<UUID>
    let questions: [NativeQuestionPresentationSnapshot.Identity: Question]
    let displayedListIDs: [NativeQuestionPresentationSnapshot.Identity]

    init(selectedEntry: CodexQuestionEntry?, entries: [CodexQuestionEntry],
         isLive: Bool, hookIDs: Set<UUID> = []) {
        groupID = selectedEntry?.id
        question = selectedEntry?.currentQuestion
        state = selectedEntry?.currentState
        self.isLive = isLive
        pendingIDs = NativeQuestionPresentationSnapshot(entries: entries).pendingIDs
        self.hookIDs = hookIDs
        var questions: [NativeQuestionPresentationSnapshot.Identity: Question] = [:]
        var displayedListIDs: [NativeQuestionPresentationSnapshot.Identity] = []
        for entry in entries {
            for question in entry.group.questions {
                guard let state = entry.states[question.id] else { continue }
                questions[.init(groupID: entry.id, questionID: question.id)] =
                    Question(question: question, state: state)
            }
            guard selectedEntry == nil, NativeQuestionListPresentation.isVisible(entry) else { continue }
            if let displayed = NativeQuestionListPresentation.displayedQuestion(for: entry) {
                displayedListIDs.append(.init(groupID: entry.id, questionID: displayed.id))
            }
        }
        self.questions = questions
        self.displayedListIDs = displayedListIDs
    }
}

struct NativeQuestionReceiptTracker {
    struct Receipt: Equatable, Identifiable {
        enum Location: Equatable { case selectedQuestion, listRow }
        let id = UUID()
        let identity: NativeQuestionPresentationSnapshot.Identity
        let question: CodexNativeQuestion
        let location: Location
        let observation: NativeQuestionReceiptObservation
        var sawNewWork = false
        // Retain the last receipt during the panel's fade-out. This is visual
        // continuity only; it cannot restart a timer or become answer history.
        var isCompleting = false
    }

    enum Completion: Equatable {
        case nextQuestion(groupID: String, pageIndex: Int)
        case questionList
        case keepVisible
        case collapse
    }

    private var previous: NativeQuestionReceiptObservation?
    private(set) var receipts: [Receipt] = []
    var receipt: Receipt? { receipts.first { $0.location == .selectedQuestion } }
    var listReceipts: [Receipt] { receipts.filter { $0.location == .listRow } }
    var hasActiveReceipts: Bool { receipts.contains { !$0.isCompleting } }

    @discardableResult
    mutating func observe(_ current: NativeQuestionReceiptObservation) -> Bool {
        defer { previous = current }
        // Explicit close is always allowed. Keep the rendered receipt while
        // content fades; the parent clears it once the panel is truly hidden.
        guard current.isLive else {
            for index in receipts.indices { receipts[index].isCompleting = true }
            return false
        }
        let returnToList = receipts.contains { $0.isCompleting && $0.location == .selectedQuestion }
        receipts = receipts.filter { !$0.isCompleting && matchesDisplayedQuestion(current, $0) }
        for index in receipts.indices {
            receipts[index].sawNewWork = receipts[index].sawNewWork
                || hasNewWork(current, since: receipts[index].observation)
        }
        guard let previous, previous.isLive else { return returnToList }
        if let groupID = current.groupID, let question = current.question,
           previous.groupID == groupID, previous.question == question,
           previous.state != .answered, current.state == .answered {
            appendReceipt(identity: .init(groupID: groupID, questionID: question.id),
                          question: question, location: .selectedQuestion,
                          current: current, previous: previous)
        } else if current.groupID == nil, previous.groupID == nil {
            for identity in previous.displayedListIDs {
                guard let before = previous.questions[identity], !before.state.isTerminal,
                      let after = current.questions[identity], after.state == .answered,
                      before.question == after.question else { continue }
                appendReceipt(identity: identity, question: after.question, location: .listRow,
                              current: current, previous: previous)
            }
        }
        return returnToList
    }

    mutating func complete(id: UUID, current: NativeQuestionReceiptObservation,
                           selectedEntry: CodexQuestionEntry?) -> Completion? {
        guard let index = receipts.firstIndex(where: { $0.id == id && !$0.isCompleting }),
              current.isLive else { return nil }
        let receipt = receipts[index]
        // Opening an editor hides the tray without consuming its receipts.
        // A cancelled list timer must not navigate away from the new draft.
        guard receipt.location != .listRow || current.groupID == nil else { return nil }
        guard matchesDisplayedQuestion(current, receipt) else {
            receipts.remove(at: index)
            return nil
        }
        let otherReceiptIsActive = receipts.contains { $0.id != id && !$0.isCompleting }
        let completion: Completion
        if receipt.sawNewWork || hasNewWork(current, since: receipt.observation) {
            completion = .questionList
        } else if receipt.location == .selectedQuestion,
                  let selectedEntry, selectedEntry.id == receipt.identity.groupID,
                  let page = selectedEntry.group.questions.firstIndex(where: {
                      current.pendingIDs.contains(.init(groupID: selectedEntry.id, questionID: $0.id))
                  }) {
            completion = .nextQuestion(groupID: selectedEntry.id, pageIndex: page)
        } else if otherReceiptIsActive {
            completion = .keepVisible
        } else {
            completion = current.pendingIDs.isEmpty && current.hookIDs.isEmpty ? .collapse : .questionList
        }
        if completion == .collapse {
            receipts[index].isCompleting = true
        } else {
            receipts.remove(at: index)
        }
        return completion
    }

    mutating func panelDidHide() {
        receipts.removeAll()
        previous = nil
    }

    mutating func discard(id: UUID) {
        receipts.removeAll { $0.id == id }
    }

    private mutating func appendReceipt(identity: NativeQuestionPresentationSnapshot.Identity,
                                        question: CodexNativeQuestion, location: Receipt.Location,
                                        current: NativeQuestionReceiptObservation,
                                        previous: NativeQuestionReceiptObservation) {
        guard !receipts.contains(where: { $0.identity == identity }) else { return }
        receipts.append(Receipt(identity: identity, question: question, location: location,
                                observation: current, sawNewWork: hasNewWork(current, since: previous)))
    }

    private func matchesDisplayedQuestion(_ current: NativeQuestionReceiptObservation,
                                          _ receipt: Receipt) -> Bool {
        guard current.questions[receipt.identity]?.question == receipt.question,
              current.questions[receipt.identity]?.state == .answered else { return false }
        switch receipt.location {
        case .selectedQuestion:
            return current.groupID == receipt.identity.groupID && current.question == receipt.question
        case .listRow:
            return true
        }
    }

    private func hasNewWork(_ current: NativeQuestionReceiptObservation,
                            since original: NativeQuestionReceiptObservation) -> Bool {
        !current.pendingIDs.isSubset(of: original.pendingIDs)
            || !current.hookIDs.isSubset(of: original.hookIDs)
    }
}
