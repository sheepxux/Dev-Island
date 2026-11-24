import SwiftUI
import IslandCore

/// Shared formatting for the settings detail and the compact island summary.
/// It does not scan files, schedule work or infer a quota reset.
enum UsageSnapshotPresentation {
    enum Freshness: Equatable { case fresh, stale, future }

    static func freshness(_ snapshot: AgentUsageSnapshot, at now: Date) -> Freshness {
        if snapshot.observedAt > now { return .future }
        return snapshot.isStale(at: now) ? .stale : .fresh
    }

    /// Displaying 99.6 as 100 would imply exhaustion before the actual limit.
    static func displayedPercent(_ usedPercent: Double) -> Double {
        guard usedPercent < 100 else { return 100 }
        return min(99.9, (usedPercent * 10).rounded(.down) / 10)
    }

    static func usedLabel(_ usedPercent: Double, language: DevIslandLanguage) -> String {
        let number = displayedPercent(usedPercent)
            .formatted(.number.precision(.fractionLength(0...1)).locale(language.locale))
        return L10n.format("%@%% used", language: language, number)
    }

    static func windowLabel(_ window: AgentUsageWindow, language: DevIslandLanguage) -> String {
        switch window.durationMinutes {
        case 300: return L10n.string("5-hour window", language: language)
        case 10_080: return L10n.string("Weekly window", language: language)
        default:
            if window.durationMinutes.isMultiple(of: 1_440) {
                return L10n.format("%lld-day window", language: language, Int64(window.durationMinutes / 1_440))
            }
            if window.durationMinutes.isMultiple(of: 60) {
                return L10n.format("%lld-hour window", language: language, Int64(window.durationMinutes / 60))
            }
            return L10n.format("%lld-minute window", language: language, Int64(window.durationMinutes))
        }
    }

    static func windowSummary(_ window: AgentUsageWindow, snapshot: AgentUsageSnapshot,
                              at now: Date, language: DevIslandLanguage) -> String {
        let label = windowLabel(window, language: language)
        if freshness(snapshot, at: now) == .future {
            return L10n.format("%@ · Time unavailable", language: language, label)
        }
        if let reset = window.resetsAt, reset <= now {
            return L10n.format("%@ · Awaiting fresh data", language: language, label)
        }
        let used = usedLabel(window.usedPercent, language: language)
        // When the window resets, as Vibe Island's panel says it: the reset
        // time is the provider's own, never inferred.
        if let reset = window.resetsAt {
            return L10n.format("%@ · %@ · %@", language: language, label, used,
                               resetsInLabel(until: reset, at: now, language: language))
        }
        return L10n.format("%@ · %@", language: language, label, used)
    }

    /// "resets in 3d 4h", "resets in 2h 10m", "resets in 12m": coarse
    /// enough to take in at a glance, and never rounded up past the reset.
    static func resetsInLabel(until reset: Date, at now: Date, language: DevIslandLanguage) -> String {
        // Bounded before the conversion: a corrupt reset time must not trap.
        let seconds = min(max(reset.timeIntervalSince(now), 0), 999 * 86_400)
        let minutes = Int((seconds / 60).rounded(.down))
        let span: String
        if minutes >= 1_440 {
            let days = minutes / 1_440, hours = (minutes % 1_440) / 60
            span = hours == 0
                ? L10n.format("%lldd", language: language, Int64(days))
                : L10n.format("%lldd %lldh", language: language, Int64(days), Int64(hours))
        } else if minutes >= 60 {
            let hours = minutes / 60, rest = minutes % 60
            span = rest == 0
                ? L10n.format("%lldh", language: language, Int64(hours))
                : L10n.format("%lldh %lldm", language: language, Int64(hours), Int64(rest))
        } else if minutes >= 1 {
            span = L10n.format("%lldm", language: language, Int64(minutes))
        } else {
            span = L10n.string("under a minute", language: language)
        }
        return L10n.format("resets in %@", language: language, span)
    }
}

/// A non-attention summary: it never changes task counts or opens the island.
/// Every window observes the same opt-in, in-memory controllers. Each provider
/// the user turned on has its own lines.
struct UsageSummaryView: View {
    var onOpenUsage: () -> Void
    @State private var usage = AgentUsageController.shared
    @State private var claude = ClaudeUsageController.shared
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        if usage.isEnabled || claude.isEnabled {
            Button(action: onOpenUsage) {
                VStack(alignment: .leading, spacing: 8) {
                    if usage.isEnabled {
                        providerSummary(name: "Codex", snapshot: codexSnapshot, at: usage.referenceDate,
                                        refreshing: usage.status == .loading, emptyLabel: codexEmptyLabel,
                                        showsChevron: true)
                    }
                    if claude.isEnabled {
                        providerSummary(name: "Claude Code", snapshot: claude.snapshot, at: claude.referenceDate,
                                        refreshing: false, emptyLabel: claudeEmptyLabel,
                                        showsChevron: !usage.isEnabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Palette.textPrimary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, 4)
            .help(L10n.string("Open Usage & Limits", language: language))
            .accessibilityElement(children: .combine)
            .accessibilityHint(L10n.string("Opens Usage & Limits in Settings", language: language))
        }
    }

    private func providerSummary(name: String, snapshot: AgentUsageSnapshot?, at referenceDate: Date,
                                 refreshing: Bool, emptyLabel: String, showsChevron: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(name)
                    .font(Typo.islandMeta.weight(.medium))
                    .foregroundStyle(Palette.textPrimary)
                if let statusLabel = statusLabel(snapshot, at: referenceDate, refreshing: refreshing) {
                    Text(statusLabel)
                        .font(Typo.islandMeta)
                        .foregroundStyle(Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(Typo.islandMeta)
                        .foregroundStyle(Palette.textTertiary)
                        .accessibilityHidden(true)
                }
            }
            if let snapshot {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        windowLabels(snapshot, at: referenceDate)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        windowLabels(snapshot, at: referenceDate)
                    }
                }
            } else {
                Text(emptyLabel)
                    .font(Typo.islandMeta)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var codexSnapshot: AgentUsageSnapshot? {
        switch usage.status {
        case .available, .loading: return usage.snapshot
        case .idle, .unavailable, .failed: return nil
        }
    }

    private func statusLabel(_ snapshot: AgentUsageSnapshot?, at referenceDate: Date, refreshing: Bool) -> String? {
        guard let snapshot else { return nil }
        switch UsageSnapshotPresentation.freshness(snapshot, at: referenceDate) {
        case .stale: return L10n.string("Old snapshot", language: language)
        case .future: return L10n.string("Snapshot time unavailable", language: language)
        case .fresh:
            return refreshing ? L10n.string("Refreshing…", language: language) : nil
        }
    }

    private var codexEmptyLabel: String {
        switch usage.status {
        case .idle, .loading: return L10n.string("Reading local Codex usage", language: language)
        case .failed: return L10n.string("Usage data unavailable", language: language)
        case .available, .unavailable: return L10n.string("No recent Codex limit snapshot", language: language)
        }
    }

    private var claudeEmptyLabel: String {
        L10n.string(ClaudeUsagePresentation.emptyTitle(state: claude.connection), language: language)
    }

    @ViewBuilder
    private func windowLabels(_ snapshot: AgentUsageSnapshot, at referenceDate: Date) -> some View {
        ForEach(snapshot.windows) { window in
            Text(UsageSnapshotPresentation.windowSummary(window, snapshot: snapshot,
                at: referenceDate, language: language))
                .font(Typo.islandMeta)
                .foregroundStyle(UsageSnapshotPresentation.freshness(snapshot, at: referenceDate) == .fresh
                    ? Palette.textSecondary : Palette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
