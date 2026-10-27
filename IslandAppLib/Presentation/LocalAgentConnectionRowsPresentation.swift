import Foundation
import IslandCore

/// Settings › Agent groups every local Agent by what the user has to do about
/// it, not by vendor: connected rows need nothing, rows that need attention
/// carry the page's one primary action, everything else offers "Connect".
enum LocalAgentConnectionGroup: Hashable, CaseIterable {
    case needsAttention
    case connected
    case detected
    case notConnected

    func title(language: DevIslandLanguage) -> String {
        switch self {
        case .connected:      return L10n.string("Your Agents", language: language)
        case .needsAttention: return L10n.string("Needs action", language: language)
        case .detected:       return L10n.string("Found on this Mac", language: language)
        case .notConnected:   return L10n.string("Add an Agent", language: language)
        }
    }
}

/// The trailing control a row shows. Exactly one per row; connected rows
/// expand instead of exposing a destructive button.
enum LocalAgentRowAction: Equatable {
    case expand
    case authorize
    case update
    case connect
    case activate
    case restartGateway
}

enum LocalAgentRowPresentation {
    /// `nil` while the first diagnostics pass is still running, so rows can
    /// stay in registry order instead of jumping between groups.
    static func group(
        for state: LocalAgentHookConnectionState?,
        isDetected: Bool = false,
        awaitingActivity: Bool = false,
        desktopQuestionsReady: Bool = false
    ) -> LocalAgentConnectionGroup? {
        if desktopQuestionsReady, state != .updateRequired { return .connected }
        switch state {
        case .connected?:      return .connected
        case .configured?:     return awaitingActivity ? .connected : .needsAttention
        case .updateRequired?: return .needsAttention
        case .disconnected?:   return isDetected ? .detected : .notConnected
        case nil:              return nil
        }
    }

    /// Presentation-only readiness: being added is not proof of activity.
    /// Unknown restart results and recovery hints still need the user's attention.
    static func awaitsActivityWithoutAction(
        source: String,
        installationState: LocalAgentInstallationState,
        feedback: LocalAgentConnectionFeedback = .init(),
        openClawRestartResult: OpenClawGatewayRestartResult? = nil
    ) -> Bool {
        guard installationState == .current, feedback.error == nil,
              !feedback.hermesMayNeedRestart, !feedback.showsGatewayRestartReminder else { return false }
        switch source {
        case "hermes": return true
        case "openclaw": return openClawRestartResult.map(OpenClawRestartPresentation.requestWasAccepted) == true
        default: return false
        }
    }

    static func action(
        for state: LocalAgentHookConnectionState?,
        descriptor: LocalAgentDescriptor,
        hermesPluginEnabled: Bool? = nil,
        openClawRestartPending: Bool = false,
        desktopQuestionsReady: Bool = false
    ) -> LocalAgentRowAction {
        if descriptor.source == "codex", desktopQuestionsReady, state != .updateRequired { return .expand }
        switch state {
        case .connected?:      return .expand
        case .configured?:
            if descriptor.source == "codex" { return .authorize }
            if descriptor.source == "openclaw" { return openClawRestartPending ? .expand : .restartGateway }
            if descriptor.source == "hermes", hermesPluginEnabled == false { return .activate }
            return .expand
        case .updateRequired?: return .update
        case .disconnected?, nil: return .connect
        }
    }

    /// Rows inside one group keep the registry order; groups keep the order
    /// the user should read them in.
    static func grouped(
        _ descriptors: [LocalAgentDescriptor],
        states: [String: LocalAgentHookConnectionState],
        detectedSources: Set<String> = [],
        awaitingActivitySources: Set<String> = [],
        desktopQuestionsReady: Bool = false
    ) -> [(group: LocalAgentConnectionGroup?, descriptors: [LocalAgentDescriptor])] {
        guard descriptors.allSatisfy({ states[$0.source] != nil }) else {
            return descriptors.isEmpty ? [] : [(nil, descriptors)]
        }
        return LocalAgentConnectionGroup.allCases.compactMap { group in
            let members = descriptors.filter {
                self.group(for: states[$0.source], isDetected: detectedSources.contains($0.source),
                           awaitingActivity: awaitingActivitySources.contains($0.source),
                           desktopQuestionsReady: $0.source == "codex" && desktopQuestionsReady) == group
            }
            return members.isEmpty ? nil : (group, members)
        }
    }

    /// One human sentence per state. Vendor mechanics (Hooks, trust hashes)
    /// stay out of the sentence; the expanded row explains them on request.
    static func statusLine(
        state: LocalAgentHookConnectionState?,
        descriptor: LocalAgentDescriptor,
        language: DevIslandLanguage,
        hermesPluginEnabled: Bool? = nil,
        hasReceivedActivity: Bool = false,
        hasReceivedCurrentOpenClawPluginActivity: Bool = false
    ) -> String {
        let key: String
        switch state {
        case nil:
            key = "Checking…"
        case .disconnected?:
            key = descriptor.source == "hermes"
                ? "Connect to enable the Hermes plugin."
                : "Connect to receive task activity"
        case .updateRequired?:
            key = "Connection needs an update"
        case .configured?:
            switch descriptor.source {
            case "hermes":
                key = hermesPluginEnabled == true
                    ? "Waiting for activity"
                    : "Connect to enable the Hermes plugin."
            case "openclaw":
                key = hasReceivedActivity
                    ? "Activity received. The updated plugin has not been confirmed."
                    : "Current plugin activity has not been confirmed."
            default:
                key = "Approval access needs authorization"
            }
        case .connected?:
            if descriptor.source == "openclaw" {
                key = hasReceivedCurrentOpenClawPluginActivity
                    ? "Activity received from the current plugin"
                    : "Waiting for activity from the updated plugin"
            } else {
                key = hasReceivedActivity || descriptor.source == "hermes"
                    ? "Activity received" : "Waiting for activity"
            }
        }
        return L10n.string(key, language: language)
    }

    static func activationGuidance(
        for descriptor: LocalAgentDescriptor,
        state: LocalAgentHookConnectionState?,
        language: DevIslandLanguage,
        hermesPluginEnabled: Bool = false,
        openClawRestartResult: OpenClawGatewayRestartResult? = nil
    ) -> String? {
        guard state == .configured else { return nil }
        switch descriptor.source {
        case "hermes":
            return L10n.string(
                hermesPluginEnabled
                    ? "The plugin is enabled for the default profile. Start a Hermes session to verify activity. If an existing Desktop session does not report, quit and reopen Hermes Desktop."
                    : "Activate the bundled plugin for the default Hermes profile. This runs Hermes’ enable command and may load the plugin into a running Desktop or Gateway. The plugin runs inside Hermes and sends only session identifiers, working directory and activity metadata to Dev Island on this Mac. Approvals stay in Hermes.",
                language: language
            )
        case "openclaw":
            guard openClawRestartResult.map(OpenClawRestartPresentation.requestWasAccepted) != true else { return nil }
            return L10n.string(
                "Activity from the current plugin has not been confirmed. Use OpenClaw normally to verify it. If activity does not appear, finish your work, then safely restart the Gateway. In-island approvals are optional below.",
                language: language
            )
        default:
            return nil
        }
    }

    /// Header line: only the counts that are non-zero, in reading order.
    static func summary(
        connected: Int,
        needsAttention: Int,
        notConnected: Int,
        language: DevIslandLanguage
    ) -> String {
        var parts: [String] = []
        if connected > 0 {
            parts.append(L10n.format("%lld set up", language: language, Int64(connected)))
        }
        if needsAttention > 0 {
            parts.append(L10n.format("%lld need action", language: language, Int64(needsAttention)))
        }
        if notConnected > 0 {
            parts.append(L10n.format("%lld not connected", language: language, Int64(notConnected)))
        }
        if parts.isEmpty {
            return L10n.string("Checking local Agents…", language: language)
        }
        return parts.joined(separator: " · ")
    }

    static func summary(
        descriptors: [LocalAgentDescriptor],
        states: [String: LocalAgentHookConnectionState],
        language: DevIslandLanguage,
        awaitingActivitySources: Set<String> = [],
        desktopQuestionsReady: Bool = false
    ) -> String {
        guard descriptors.allSatisfy({ states[$0.source] != nil }) else {
            return L10n.string("Checking local Agents…", language: language)
        }
        // These are configuration counts, not a claim of stable support.
        // Preview remains visible on each row, including configured Agents.
        let groups = descriptors.compactMap {
            group(for: states[$0.source], awaitingActivity: awaitingActivitySources.contains($0.source),
                  desktopQuestionsReady: $0.source == "codex" && desktopQuestionsReady)
        }
        return summary(
            connected: groups.filter { $0 == .connected }.count,
            needsAttention: groups.filter { $0 == .needsAttention }.count,
            notConnected: groups.filter { $0 == .notConnected }.count,
            language: language
        )
    }

    static func summary(
        _ snapshot: LocalAgentHookHealthSnapshot,
        language: DevIslandLanguage
    ) -> String {
        summary(
            connected: snapshot.connectedCount,
            needsAttention: snapshot.configuredCount + snapshot.updateRequiredCount,
            notConnected: snapshot.disconnectedCount,
            language: language
        )
    }
}

/// Keep the core daily tools in sight without burying an active or explicitly
/// opened integration. Other configured tools remain available in one drawer.
enum LocalAgentDirectoryPresentation {
    static let coreSources = ["claude-code", "codex", "hermes", "openclaw"]

    static func ordered(_ descriptors: [LocalAgentDescriptor]) -> [LocalAgentDescriptor] {
        coreSources.compactMap { source in descriptors.first { $0.source == source } }
            + descriptors.filter { !coreSources.contains($0.source) }
    }

    static func connectedSections(
        _ descriptors: [LocalAgentDescriptor], activeSources: Set<String>, expandedSource: String?
    ) -> (primary: [LocalAgentDescriptor], other: [LocalAgentDescriptor]) {
        let ordered = ordered(descriptors)
        let primary = ordered.filter {
            coreSources.contains($0.source) || activeSources.contains($0.source) || $0.source == expandedSource
        }
        guard !primary.isEmpty else { return (ordered, []) }
        let primarySources = Set(primary.map(\.source))
        return (primary, ordered.filter { !primarySources.contains($0.source) })
    }
}

enum CodexDesktopQuestionConnectionPresentation {
    static func offersNativeFallback(_ state: CodexDesktopQuestionConnectionState) -> Bool {
        switch state {
        case .notRunning, .unsupportedVersion, .unavailable: return true
        default: return false
        }
    }

    static func statusKey(_ state: CodexDesktopQuestionConnectionState) -> String {
        switch state {
        case .stopped: return "Turn on task activity to show Desktop questions."
        case .notRunning: return "Open Codex Desktop to receive questions."
        case .connecting: return "Connecting to Codex Desktop…"
        case .connected: return "Ready for questions from Codex Desktop."
        case .reconnecting: return "Reconnecting to Codex Desktop…"
        case .unsupportedVersion: return "This version's questions need Codex. Task activity can still sync."
        case .unavailable: return "Could not connect to Codex Desktop. You can still answer there."
        }
    }
}
