import Foundation
import IslandCore

/// The words in Settings around exact tab jump in Terminal and Ghostty: what
/// macOS has decided for each terminal, and whether the user needs to go to
/// System Settings to change it.
enum TerminalAutomationPresentation {
    struct Entry: Equatable {
        let bundleIdentifier: String
        let permission: TerminalAutomation.Permission
    }

    static func name(of bundleIdentifier: String) -> String {
        switch bundleIdentifier {
        case TerminalAutomation.terminalBundleIdentifier: return "Terminal"
        case TerminalAutomation.ghosttyBundleIdentifier: return "Ghostty"
        default: return bundleIdentifier
        }
    }

    static func status(_ permission: TerminalAutomation.Permission, language: DevIslandLanguage) -> String {
        switch permission {
        case .granted: return L10n.string("Access allowed", language: language)
        case .denied: return L10n.string("Access not allowed", language: language)
        case .undetermined: return L10n.string("Not asked yet", language: language)
        case .notRunning: return L10n.string("Not running", language: language)
        case .unknown: return L10n.string("Could not check", language: language)
        }
    }

    /// "Terminal: Access allowed · Ghostty: Not running"
    static func summary(_ entries: [Entry], language: DevIslandLanguage) -> String {
        entries.map { entry in
            L10n.format("%@: %@", language: language, name(of: entry.bundleIdentifier),
                        status(entry.permission, language: language))
        }.joined(separator: " · ")
    }

    /// A refusal can only be changed in System Settings; macOS does not ask
    /// a second time.
    static func needsSystemSettings(_ entries: [Entry]) -> Bool {
        entries.contains { $0.permission == .denied }
    }

    /// What macOS currently says for each supported terminal. Never prompts,
    /// and while the feature is off macOS is not asked at all.
    @MainActor
    static func currentEntries(
        isEnabled: Bool,
        permission: @MainActor (String) async -> TerminalAutomation.Permission
            = { await TerminalAutomation.permission(forBundleIdentifier: $0) }
    ) async -> [Entry] {
        guard isEnabled else { return [] }
        var entries: [Entry] = []
        for bundleIdentifier in TerminalAutomation.supportedBundleIdentifiers {
            entries.append(Entry(bundleIdentifier: bundleIdentifier, permission: await permission(bundleIdentifier)))
        }
        return entries
    }
}
