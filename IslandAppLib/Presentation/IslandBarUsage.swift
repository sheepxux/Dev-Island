import Foundation
import IslandCore

/// Display › "Show Usage on the Collapsed Island" (contract v7.2.104): one
/// usage window at the leading end of the collapsed island, in place of
/// the light and the status line.
///
/// What it looks like follows the owner's capture of Vibe Island 1.0.57
/// with its own switch on, in the clean layout: the provider's mark, the
/// window in grey, the percent in bold white, the count of sessions at the
/// other end. Off by default, as it is there.
///
/// Vibe Island's changelog (1.0.57) says it keeps the limit of the
/// service in use and adjusts when usage gets tight, and no more than
/// that. So the provider is the one the island is reporting on; which of
/// its windows is shown, what "tight" means, the red percent and the way
/// usage stands aside for a request are Dev Island's own.
///
/// Nothing new is read: the island draws what the two opt-in usage
/// controllers already hold, and shows nothing while neither is on.
struct IslandBarUsage: Equatable {
    /// The Agent's source id, which also names its logo.
    var source: String
    /// The provider, for VoiceOver.
    var name: String
    /// The window: "5h", "7d".
    var label: String
    /// "14%".
    var percent: String
    var level: UsageStripPresentation.Level
    /// False for a reading older than the usage strip treats as current:
    /// it stays, drawn quiet, so the island does not change shape every
    /// time an Agent has been still for a while.
    var isFresh: Bool
    /// True when the percent is what is left of the window, not what is
    /// used. The island draws the same either way; VoiceOver says which.
    var showsRemaining = false

    static let preferenceKey = "island.appearance.barUsage"
    static let defaultValue = false

    /// One provider's reading, as the usage controllers hold it.
    struct Reading {
        var source: String
        var name: String
        var snapshot: AgentUsageSnapshot?
        var referenceDate: Date
    }

    /// What the collapsed island says about usage, if anything: one
    /// window, the one nearest its limit among
    ///
    /// 1. the windows at or past the user's alert threshold, whichever
    ///    provider they belong to: a limit about to be hit is worth more
    ///    than the Agent in front;
    /// 2. else the windows of the provider the user prefers
    ///    (`preferredSource`, contract v7.2.115), when its usage is on;
    /// 3. else the windows of the Agent the island is reporting on
    ///    (`activeSource`), when that provider's usage is on;
    /// 4. else every window there is.
    ///
    /// A window whose reading cannot be shown as a number (it has reset
    /// since, or the reading is from the future) is left out; with none
    /// left the island is what it was.
    ///
    /// A request that waits for the user comes first: while the island is
    /// waiting, or names the waiting Agent beside a notch, there is none.
    ///
    /// `mode` chooses the number shown, used or left (contract v7.2.112).
    /// Which window is picked does not depend on it.
    static func shown(isOn: Bool, state: BarState, showsIdentity: Bool = false,
                      readings: [Reading], threshold: Int, activeSource: String? = nil,
                      preferredSource: String? = nil,
                      mode: UsageValueMode = .used) -> IslandBarUsage? {
        guard isOn, state != .waiting, !showsIdentity else { return nil }
        var candidates: [(usage: IslandBarUsage, used: Double)] = []
        for reading in readings {
            guard let snapshot = reading.snapshot else { continue }
            let fresh = UsageSnapshotPresentation.freshness(snapshot, at: reading.referenceDate) == .fresh
            let segments = UsageStripPresentation.segments(snapshot, at: reading.referenceDate, threshold: threshold,
                                                           mode: mode)
            for (window, segment) in zip(snapshot.windows, segments) {
                guard let percent = segment.percent else { continue }
                candidates.append((IslandBarUsage(source: reading.source, name: reading.name, label: segment.label,
                                                  percent: percent, level: segment.level, isFresh: fresh,
                                                  showsRemaining: mode == .remaining),
                                   window.usedPercent))
            }
        }
        let tight = candidates.filter { $0.usage.level == .high }
        let preferred = candidates.filter { $0.usage.source == preferredSource }
        let active = candidates.filter { $0.usage.source == activeSource }
        let pool = [tight, preferred, active].first { !$0.isEmpty } ?? candidates
        // Strictly greater: of two equally full windows the first listed
        // stays, so the island does not flicker between them.
        return pool.reduce(nil as (usage: IslandBarUsage, used: Double)?) { best, next in
            if let best, next.used <= best.used { return best }
            return next
        }?.usage
    }

    /// The readings of the providers the user turned on, in the order the
    /// panel's usage strip lists them.
    @MainActor
    static func readings(codex: AgentUsageController = .shared,
                         claude: ClaudeUsageController = .shared,
                         antigravity: StatusLineUsageController = .antigravity) -> [Reading] {
        var result: [Reading] = []
        if codex.isEnabled {
            result.append(Reading(
                source: "codex", name: "Codex",
                snapshot: UsageSnapshotPresentation.shownCodexSnapshot(codex.snapshot, status: codex.status),
                referenceDate: codex.referenceDate))
        }
        if claude.isEnabled {
            result.append(Reading(source: "claude-code", name: "Claude Code", snapshot: claude.snapshot,
                                  referenceDate: claude.referenceDate))
        }
        if antigravity.isEnabled {
            result.append(Reading(source: "antigravity", name: "Antigravity", snapshot: antigravity.snapshot,
                                  referenceDate: antigravity.referenceDate))
        }
        return result
    }

    /// "Claude Code 7d 14%", for VoiceOver; "Claude Code 7d 86% left" when
    /// the number is what is left. The tokens are the same in every
    /// interface language, as they are on the island.
    var accessibilityLabel: String {
        showsRemaining ? "\(name) \(label) \(percent) left" : "\(name) \(label) \(percent)"
    }
}
