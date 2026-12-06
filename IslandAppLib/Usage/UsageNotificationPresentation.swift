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

    static func providerName(_ provider: AgentUsageSnapshot.Provider) -> String {
        switch provider {
        case .codex: return "Codex"
        case .claudeCode: return "Claude Code"
        case .antigravity: return "Antigravity"
        }
    }

    static func title(for alert: UsageAlertPolicy.Alert, language: DevIslandLanguage) -> String {
        switch (alert.provider, alert.kind) {
        case (.codex, .approachingLimit): return L10n.string("Codex usage is nearing its limit", language: language)
        case (.codex, .exhausted): return L10n.string("Codex usage limit reached", language: language)
        case (.codex, .resetConfirmed): return L10n.string("New Codex quota window detected", language: language)
        case (.claudeCode, .approachingLimit):
            return L10n.string("Claude Code usage is nearing its limit", language: language)
        case (.claudeCode, .exhausted): return L10n.string("Claude Code usage limit reached", language: language)
        case (.claudeCode, .resetConfirmed):
            return L10n.string("New Claude Code usage window detected", language: language)
        case (.antigravity, .approachingLimit):
            return L10n.string("Antigravity usage is nearing its limit", language: language)
        case (.antigravity, .exhausted): return L10n.string("Antigravity usage limit reached", language: language)
        case (.antigravity, .resetConfirmed):
            return L10n.string("New Antigravity usage window detected", language: language)
        }
    }

    static func body(for alert: UsageAlertPolicy.Alert, language: DevIslandLanguage) -> String {
        L10n.format("%@ · %@. Open Usage & Limits for details.", language: language,
            UsageSnapshotPresentation.windowLabel(alert.window, language: language),
            UsageSnapshotPresentation.usedLabel(alert.window.usedPercent, language: language))
    }
}
