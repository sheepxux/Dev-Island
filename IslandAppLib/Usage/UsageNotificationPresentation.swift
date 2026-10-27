import Foundation
import IslandCore

/// Only bounded numeric provider data enters a quota banner. No task metadata
/// or account identity is available here, and a later cycle is not a promise
/// that a particular account has recovered.
enum UsageNotificationPresentation {
    static func isCurrent(_ alert: UsageAlertPolicy.Alert, at now: Date) -> Bool {
        let age = now.timeIntervalSince(alert.observedAt)
        guard now.timeIntervalSince1970.isFinite, age.isFinite, age >= 0,
              age <= UsageAlertPolicy.maximumSnapshotAge,
              let reset = alert.window.resetsAt, reset.timeIntervalSince1970.isFinite else { return false }
        return reset > now
    }

    static func title(for alert: UsageAlertPolicy.Alert, language: DevIslandLanguage) -> String {
        switch alert.kind {
        case .approachingLimit: return L10n.string("Codex usage is nearing its limit", language: language)
        case .exhausted: return L10n.string("Codex usage limit reached", language: language)
        case .resetConfirmed: return L10n.string("New Codex quota window detected", language: language)
        }
    }

    static func body(for alert: UsageAlertPolicy.Alert, language: DevIslandLanguage) -> String {
        L10n.format("%@ · %@. Open Usage & Limits for details.", language: language,
            UsageSnapshotPresentation.windowLabel(alert.window, language: language),
            UsageSnapshotPresentation.usedLabel(alert.window.usedPercent, language: language))
    }
}
