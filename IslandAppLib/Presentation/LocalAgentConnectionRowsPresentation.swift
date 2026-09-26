import Foundation
import IslandCore

/// Settings › Agent groups every local Agent by what the user has to do about
/// it, not by vendor: connected rows need nothing, rows that need attention
/// carry the page's one primary action, everything else offers "Connect".
enum LocalAgentConnectionGroup: Hashable, CaseIterable {
    case needsAttention
    case connected
    case notConnected

    func title(language: DevIslandLanguage) -> String {
        switch self {
        case .connected:      return L10n.string("Your Agents", language: language)
        case .needsAttention: return L10n.string("Needs action", language: language)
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
}

enum LocalAgentRowPresentation {
    /// `nil` while the first diagnostics pass is still running, so rows can
    /// stay in registry order instead of jumping between groups.
    static func group(for state: LocalAgentHookConnectionState?) -> LocalAgentConnectionGroup? {
        switch state {
        case .connected?:      return .connected
        case .configured?:     return .needsAttention
        case .updateRequired?: return .needsAttention
        case .disconnected?:   return .notConnected
        case nil:              return nil
        }
    }

    static func action(
        for state: LocalAgentHookConnectionState?,
        descriptor: LocalAgentDescriptor,
        hermesPluginEnabled: Bool? = nil
    ) -> LocalAgentRowAction {
        switch state {
        case .connected?:      return .expand
        case .configured?:
            if descriptor.source == "codex" { return .authorize }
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
        states: [String: LocalAgentHookConnectionState]
    ) -> [(group: LocalAgentConnectionGroup?, descriptors: [LocalAgentDescriptor])] {
        guard descriptors.allSatisfy({ states[$0.source] != nil }) else {
            return descriptors.isEmpty ? [] : [(nil, descriptors)]
        }
        return LocalAgentConnectionGroup.allCases.compactMap { group in
            let members = descriptors.filter { self.group(for: states[$0.source]) == group }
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
        hasReceivedActivity: Bool = false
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
                key = "Restart Gateway to finish connecting"
            default:
                key = "Approval access needs authorization"
            }
        case .connected?:
            key = hasReceivedActivity || descriptor.source == "hermes" || descriptor.source == "openclaw"
                ? "Activity received" : "Waiting for activity"
        }
        return L10n.string(key, language: language)
    }

    static func activationGuidance(
        for descriptor: LocalAgentDescriptor,
        state: LocalAgentHookConnectionState?,
        language: DevIslandLanguage,
        hermesPluginEnabled: Bool = false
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
            return L10n.string(
                "Restart the OpenClaw Gateway to load this connection, then start a session. This preview only reports activity.",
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
        language: DevIslandLanguage
    ) -> String {
        guard descriptors.allSatisfy({ states[$0.source] != nil }) else {
            return L10n.string("Checking local Agents…", language: language)
        }
        // These are configuration counts, not a claim of stable support.
        // Preview remains visible on each row, including configured Agents.
        let allStates = descriptors.compactMap { states[$0.source] }
        return summary(
            connected: allStates.filter { $0 == .connected }.count,
            needsAttention: allStates.filter { $0 == .configured || $0 == .updateRequired }.count,
            notConnected: allStates.filter { $0 == .disconnected }.count,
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
