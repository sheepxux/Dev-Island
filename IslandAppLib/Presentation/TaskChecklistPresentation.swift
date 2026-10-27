import Foundation
import IslandCore

enum TaskChecklistPresentation {
    static func displayText(_ step: CodexTaskChecklist.Step) -> String {
        step.text + (step.isTruncated ? "…" : "")
    }

    static func preview(_ checklist: CodexTaskChecklist) -> String? {
        (checklist.steps.first { $0.status == .inProgress }
            ?? checklist.steps.first { $0.status == .pending }).map(displayText)
    }

    static func progress(_ checklist: CodexTaskChecklist, language: DevIslandLanguage) -> String {
        L10n.format("%d of %d complete", language: language, checklist.completedCount, checklist.steps.count)
    }

    static func status(_ status: CodexTaskChecklist.Status, language: DevIslandLanguage) -> String {
        switch status {
        case .pending: return L10n.string("Pending", language: language)
        case .inProgress: return L10n.string("In progress", language: language)
        case .completed: return L10n.string("Completed", language: language)
        }
    }
}
