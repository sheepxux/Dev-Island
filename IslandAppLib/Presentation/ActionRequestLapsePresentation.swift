import Foundation
import IslandCore

/// Requests that left together for the same reason read as one receipt
/// ("2 requests timed out"), as Vibe Island merges sessions cut off at once.
struct ActionRequestLapseGroup: Identifiable, Equatable {
    let lapses: [AgentActionRequestLapse]

    var id: UUID { lapses[0].id }
    var reason: AgentActionRequestLapse.Reason { lapses[0].reason }
    /// The most recent session the receipt names: where "Go to session" goes.
    var taskIdentity: TaskIdentity { lapses[lapses.count - 1].taskIdentity }
    var sources: [String] {
        lapses.reduce(into: [String]()) { if !$0.contains($1.request.source) { $0.append($1.request.source) } }
    }
}

/// What a request that left without the user's answer says (contract
/// v7.2.86). The words say only that the island no longer holds it and
/// where it can still be answered; never that it was allowed or denied.
enum ActionRequestLapsePresentation {
    /// Requests that left within this many seconds of each other, for the
    /// same reason, share one receipt.
    static let mergeWindow: TimeInterval = 2

    static func groups(_ lapses: [AgentActionRequestLapse]) -> [ActionRequestLapseGroup] {
        var groups: [[AgentActionRequestLapse]] = []
        for lapse in lapses.sorted(by: { $0.endedAt < $1.endedAt }) {
            if let last = groups.last?.last, last.reason == lapse.reason,
               lapse.endedAt.timeIntervalSince(last.endedAt) <= mergeWindow {
                groups[groups.count - 1].append(lapse)
            } else {
                groups.append([lapse])
            }
        }
        return groups.map(ActionRequestLapseGroup.init)
    }

    static func title(_ group: ActionRequestLapseGroup, language: DevIslandLanguage) -> String {
        let count = group.lapses.count
        switch group.reason {
        case .timedOut:
            return count == 1 ? L10n.string("Request timed out", language: language)
                : L10n.format("%lld requests timed out", language: language, Int64(count))
        case .turnStopped, .turnFailed, .sessionEnded:
            return count == 1 ? L10n.string("Request closed", language: language)
                : L10n.format("%lld requests closed", language: language, Int64(count))
        }
    }

    static func detail(_ group: ActionRequestLapseGroup, language: DevIslandLanguage) -> String {
        let sources = group.sources
        let agent = sources.count == 1 ? agentDisplayName(for: sources[0]) : nil
        let plural = group.lapses.count > 1
        switch group.reason {
        case .timedOut:
            guard let agent else { return L10n.string("Answer them in their sessions", language: language) }
            return L10n.format(plural ? "Answer them in %@" : "Answer it in %@", language: language, agent)
        case .turnStopped:
            guard let agent else { return L10n.string("The sessions stopped before you answered", language: language) }
            return L10n.format("%@ stopped before you answered", language: language, agent)
        case .turnFailed:
            guard let agent else { return L10n.string("The sessions hit errors before you answered", language: language) }
            return L10n.format("%@ hit an error before you answered", language: language, agent)
        case .sessionEnded:
            return L10n.string(plural ? "The sessions ended before you answered"
                                      : "The session ended before you answered", language: language)
        }
    }

    /// The command the request was about ("Bash: npm test"), with obvious
    /// secrets masked, as the compact island shows it. Only for a single
    /// permission request; a merged receipt names none.
    static func requestLine(_ group: ActionRequestLapseGroup) -> String? {
        guard group.lapses.count == 1 else { return nil }
        return IslandAttentionItem.action(group.lapses[0].request).compactLine
    }

    static func accessibilityLabel(_ group: ActionRequestLapseGroup, language: DevIslandLanguage) -> String {
        [title(group, language: language), detail(group, language: language), requestLine(group)]
            .compactMap { $0 }.joined(separator: ". ")
    }

    private static func agentDisplayName(for source: String) -> String {
        LocalAgentRegistry.descriptor(for: source)?.displayName
            ?? source.replacingOccurrences(of: "-", with: " ").capitalized
    }
}
