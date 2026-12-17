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

    /// "35.5% used" or "64.5% left", as the user chose in Usage & Limits.
    /// What is left is what the used label leaves of 100, so the two never
    /// disagree, and "0% left" is only said of a window that is used up.
    static func valueLabel(_ usedPercent: Double, mode: UsageValueMode, language: DevIslandLanguage) -> String {
        guard mode == .remaining else { return usedLabel(usedPercent, language: language) }
        // To one decimal place without the noise of binary subtraction.
        let left = (1000 - (displayedPercent(usedPercent) * 10).rounded()) / 10
        let number = left.formatted(.number.precision(.fractionLength(0...1)).locale(language.locale))
        return L10n.format("%@%% left", language: language, number)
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
                              at now: Date, mode: UsageValueMode = .used,
                              language: DevIslandLanguage) -> String {
        let label = windowLabel(window, language: language)
        if freshness(snapshot, at: now) == .future {
            return L10n.format("%@ · Time unavailable", language: language, label)
        }
        if let reset = window.resetsAt, reset <= now {
            return L10n.format("%@ · Awaiting fresh data", language: language, label)
        }
        let used = valueLabel(window.usedPercent, mode: mode, language: language)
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

extension UsageSnapshotPresentation {
    /// The Codex reading that may be shown: none while there is nothing
    /// current to read.
    static func shownCodexSnapshot(_ snapshot: AgentUsageSnapshot?, status: AgentUsageLoadStatus) -> AgentUsageSnapshot? {
        switch status {
        case .available, .loading: return snapshot
        case .idle, .unavailable, .failed: return nil
        }
    }

    static func codexEmptyLabel(_ status: AgentUsageLoadStatus, language: DevIslandLanguage) -> String {
        switch status {
        case .idle, .loading: return L10n.string("Reading local Codex usage", language: language)
        case .failed: return L10n.string("Usage data unavailable", language: language)
        case .available, .unavailable: return L10n.string("No recent Codex limit snapshot", language: language)
        }
    }

    static func statusLabel(_ snapshot: AgentUsageSnapshot?, at referenceDate: Date, refreshing: Bool,
                            language: DevIslandLanguage) -> String? {
        guard let snapshot else { return nil }
        switch freshness(snapshot, at: referenceDate) {
        case .stale: return L10n.string("Old snapshot", language: language)
        case .future: return L10n.string("Snapshot time unavailable", language: language)
        case .fresh:
            return refreshing ? L10n.string("Refreshing…", language: language) : nil
        }
    }
}

/// One provider's limits as the short strip in the panel's header, the way
/// Vibe Island's reads: "5h 5% 3h27m | 7d 43% 3d0h". The tokens are the
/// same in every interface language, as the session status words are.
enum UsageStripPresentation {
    enum Level: Equatable {
        case normal
        /// At or past the threshold the user set for usage alerts.
        case high
    }

    struct Segment: Equatable {
        /// The window: "5h", "7d".
        let label: String
        /// "5%"; none when the reading cannot be shown as current.
        let percent: String?
        let level: Level
        /// How long until the window resets: "3h27m".
        let reset: String?
    }

    static func windowLabel(durationMinutes: Int) -> String {
        if durationMinutes.isMultiple(of: 1_440) { return "\(durationMinutes / 1_440)d" }
        if durationMinutes.isMultiple(of: 60) { return "\(durationMinutes / 60)h" }
        return "\(durationMinutes)m"
    }

    /// Whole percent, rounded down: 99.6 never reads as an exhausted window.
    /// With `.remaining`, what that leaves of 100.
    static func percentLabel(_ usedPercent: Double, mode: UsageValueMode = .used) -> String {
        "\(mode.wholePercent(used: usedPercent))%"
    }

    /// "15d4h", "3h27m", "12m", "<1m": never rounded up past the reset.
    static func resetLabel(until reset: Date, at now: Date) -> String {
        // Bounded before the conversion: a corrupt reset time must not trap.
        let seconds = min(max(reset.timeIntervalSince(now), 0), 999 * 86_400)
        let minutes = Int((seconds / 60).rounded(.down))
        if minutes >= 1_440 { return "\(minutes / 1_440)d\((minutes % 1_440) / 60)h" }
        if minutes >= 60 { return "\(minutes / 60)h\(minutes % 60)m" }
        return minutes >= 1 ? "\(minutes)m" : "<1m"
    }

    /// One segment per window. A reading from the future, or one whose
    /// window has already reset, names the window and shows no number: the
    /// old percent is not current and zero would be invented.
    ///
    /// `mode` chooses the number only. The level is the used percent
    /// against the threshold either way.
    static func segments(_ snapshot: AgentUsageSnapshot, at now: Date, threshold: Int,
                         mode: UsageValueMode = .used) -> [Segment] {
        let future = UsageSnapshotPresentation.freshness(snapshot, at: now) == .future
        return snapshot.windows.map { window in
            let label = windowLabel(durationMinutes: window.durationMinutes)
            if future || (window.resetsAt.map { $0 <= now } ?? false) {
                return Segment(label: label, percent: nil, level: .normal, reset: nil)
            }
            return Segment(
                label: label,
                percent: percentLabel(window.usedPercent, mode: mode),
                level: window.usedPercent >= Double(UsagePreferences.normalizedThreshold(threshold)) ? .high : .normal,
                reset: window.resetsAt.map { resetLabel(until: $0, at: now) }
            )
        }
    }
}

/// The usage strip at the left of the panel's header on a display without
/// a notch, where Vibe Island has its own. Each provider the user turned on
/// has its logo and its windows; a click opens Usage & Limits in Settings.
/// Like the summary below, it never changes task counts or opens the island.
struct UsageHeaderStrip: View {
    /// What the header said before the strip took its place, for VoiceOver.
    var stateSummary: String
    /// Deterministic override for previews/tests. Production leaves this nil
    /// and reads the opt-in controllers.
    var providersOverride: [Provider]? = nil
    /// While the panel is on screen the time to each reset counts down, as
    /// Vibe Island's does: this strip owns a once-a-minute clock of its own
    /// (the panel itself stays clock-free). Hidden, it stops.
    var isLive: Bool = true
    var onOpenUsage: () -> Void
    @State private var usage = AgentUsageController.shared
    @State private var claude = ClaudeUsageController.shared
    @State private var antigravity = StatusLineUsageController.antigravity
    @AppStorage(UsagePreferences.alertThresholdKey) private var alertThreshold = UsagePreferences.defaultThreshold
    @AppStorage(UsageValueMode.preferenceKey) private var valueModeRaw = UsageValueMode.defaultValue.rawValue
    /// Deterministic override for previews/tests; production reads the preference.
    var valueModeOverride: UsageValueMode? = nil
    @AppStorage(UsagePreferredProvider.preferenceKey)
    private var preferredProviderRaw = UsagePreferredProvider.defaultValue.rawValue
    /// Deterministic override for previews/tests; production reads the preference.
    var preferredProviderOverride: UsagePreferredProvider? = nil
    @Environment(\.devIslandLanguage) private var language

    private var valueMode: UsageValueMode { valueModeOverride ?? UsageValueMode.stored(valueModeRaw) }
    private var preferredProvider: UsagePreferredProvider {
        preferredProviderOverride ?? UsagePreferredProvider.stored(preferredProviderRaw)
    }

    /// Whether any provider is on, read where the header decides its layout.
    @MainActor static var isEnabled: Bool {
        AgentUsageController.shared.isEnabled || ClaudeUsageController.shared.isEnabled
            || StatusLineUsageController.antigravity.isEnabled
    }

    struct Provider: Identifiable {
        /// The Agent's source id, which also names its logo.
        let id: String
        let name: String
        let snapshot: AgentUsageSnapshot?
        var referenceDate: Date
        var refreshing = false
        var emptyLabel = ""
    }

    /// The providers that are on, the preferred one first (contract
    /// v7.2.115): it leads the strip, and a strip too narrow for them all
    /// keeps it longest.
    private var providers: [Provider] {
        preferredProvider.ordered(listedProviders) { $0.id }
    }

    private var listedProviders: [Provider] {
        if let providersOverride { return providersOverride }
        var result: [Provider] = []
        if usage.isEnabled {
            result.append(.init(
                id: "codex", name: "Codex",
                snapshot: UsageSnapshotPresentation.shownCodexSnapshot(usage.snapshot, status: usage.status),
                referenceDate: usage.referenceDate, refreshing: usage.status == .loading,
                emptyLabel: UsageSnapshotPresentation.codexEmptyLabel(usage.status, language: language)))
        }
        if claude.isEnabled {
            result.append(.init(
                id: "claude-code", name: "Claude Code", snapshot: claude.snapshot,
                referenceDate: claude.referenceDate, refreshing: false,
                emptyLabel: L10n.string(ClaudeUsagePresentation.emptyTitle(state: claude.connection),
                                        language: language)))
        }
        if antigravity.isEnabled {
            result.append(.init(
                id: "antigravity", name: "Antigravity", snapshot: antigravity.snapshot,
                referenceDate: antigravity.referenceDate, refreshing: false,
                emptyLabel: L10n.string(
                    StatusLineUsagePresentation.emptyTitle(tool: .antigravity, state: antigravity.connection),
                    language: language)))
        }
        return result
    }

    var body: some View {
        if isLive {
            TimelineView(.everyMinute) { context in strip(at: context.date) }
        } else {
            strip(at: nil)
        }
    }

    /// `now` is the strip's own minute clock, or nil to use the time the
    /// controllers last refreshed (when the panel opened).
    private func strip(at now: Date?) -> some View {
        let providers = providers.map { provider in
            var timed = provider
            if let now { timed.referenceDate = Self.referenceDate(clock: now, refreshed: provider.referenceDate) }
            return timed
        }
        return Button(action: onOpenUsage) {
            // Every provider when they fit. Three with their countdowns do
            // not, so three stand without them (contract v7.2.114, the
            // owner's pick): every number stays, and the time to each reset
            // is still in the tooltip. Else the first two, else the first
            // alone. Never a strip cut off in the middle of a number.
            ViewThatFits(in: .horizontal) {
                row(providers)
                if providers.count > 2 {
                    row(providers, showsReset: false)
                    row(Array(providers.prefix(2)))
                }
                row(Array(providers.prefix(1)))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
        .help(tooltip(providers))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([stateSummary, tooltip(providers)].filter { !$0.isEmpty }.joined(separator: "\n"))
        .accessibilityHint(L10n.string("Opens Usage & Limits in Settings", language: language))
    }

    private func row(_ providers: [Provider], showsReset: Bool = true) -> some View {
        HStack(spacing: UsageHeaderStripMetrics.providerGap) {
            ForEach(providers) { provider in
                HStack(spacing: UsageHeaderStripMetrics.logoGap) {
                    AgentLogoBadge(source: provider.id, size: UsageHeaderStripMetrics.logoSize,
                                   ink: Palette.textPrimary, badge: Palette.islandTile)
                    if let snapshot = provider.snapshot {
                        windows(snapshot, at: provider.referenceDate, showsReset: showsReset)
                    } else {
                        Text(provider.emptyLabel)
                            .font(Typo.islandMeta)
                            .foregroundStyle(Palette.textSecondary)
                    }
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    private func windows(_ snapshot: AgentUsageSnapshot, at now: Date, showsReset: Bool) -> some View {
        let fresh = UsageSnapshotPresentation.freshness(snapshot, at: now) == .fresh
        let segments = UsageStripPresentation.segments(snapshot, at: now, threshold: alertThreshold,
                                                       mode: valueMode)
        return HStack(spacing: UsageHeaderStripMetrics.separatorGap) {
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                if index > 0 {
                    Rectangle()
                        .fill(Palette.hairline)
                        .frame(width: 1, height: UsageHeaderStripMetrics.separatorHeight)
                }
                segmentText(segment, fresh: fresh, showsReset: showsReset)
            }
        }
    }

    /// "5h" bold, the percent bold in its level's colour, the time to the
    /// reset quiet, unless the row has no room for it. An old reading is all
    /// quiet.
    private func segmentText(_ segment: UsageStripPresentation.Segment, fresh: Bool,
                             showsReset: Bool) -> some View {
        let quiet = Palette.textTertiary
        return HStack(spacing: UsageHeaderStripMetrics.tokenGap) {
            Text(verbatim: segment.label)
                .font(Typo.islandUsageStrong)
                .foregroundStyle(fresh ? Palette.textPrimary : quiet)
            if let percent = segment.percent {
                Text(verbatim: percent)
                    .font(Typo.islandUsageStrong)
                    .foregroundStyle(fresh ? Self.color(for: segment.level) : quiet)
            } else {
                Text(verbatim: "–").font(Typo.islandUsage).foregroundStyle(quiet)
            }
            if showsReset, let reset = segment.reset {
                Text(verbatim: reset).font(Typo.islandUsage).foregroundStyle(quiet)
            }
        }
    }

    /// The minute clock never runs the strip behind the controllers' own
    /// refresh, so a reading just taken is not shown as from a minute ago.
    static func referenceDate(clock: Date, refreshed: Date) -> Date { max(clock, refreshed) }

    /// Green below the user's alert threshold, red from it on. Not orange,
    /// as Vibe Island has in between: on the island orange means "needs you".
    static func color(for level: UsageStripPresentation.Level) -> Color {
        level == .high ? Palette.stateFailed : Palette.stateCompleted
    }

    private func tooltip(_ providers: [Provider]) -> String {
        providers.map { provider -> String in
            guard let snapshot = provider.snapshot else { return "\(provider.name): \(provider.emptyLabel)" }
            let status = UsageSnapshotPresentation.statusLabel(snapshot, at: provider.referenceDate,
                                                               refreshing: provider.refreshing, language: language)
            let lines = snapshot.windows.map {
                UsageSnapshotPresentation.windowSummary($0, snapshot: snapshot, at: provider.referenceDate,
                                                        mode: valueMode, language: language)
            }
            return ([status.map { "\(provider.name) · \($0)" } ?? provider.name] + lines).joined(separator: "\n")
        }
        .joined(separator: "\n")
    }
}

/// Measured off Vibe Island's header strip on 2026-11-25: a 12 pt logo, SF
/// Mono 11, a thin rule between windows.
enum UsageHeaderStripMetrics {
    static let logoSize: CGFloat = 12
    static let logoGap: CGFloat = 5
    /// Between "5h", "5%" and "3h27m": tighter than a space of the font.
    static let tokenGap: CGFloat = 4.4
    static let separatorGap: CGFloat = 4
    static let separatorHeight: CGFloat = 11
    static let providerGap: CGFloat = 14
}

/// A non-attention summary: it never changes task counts or opens the island.
/// Every window observes the same opt-in, in-memory controllers. Each provider
/// the user turned on has its own lines.
struct UsageSummaryView: View {
    var onOpenUsage: () -> Void
    @State private var usage = AgentUsageController.shared
    @State private var claude = ClaudeUsageController.shared
    @State private var antigravity = StatusLineUsageController.antigravity
    @AppStorage(UsageValueMode.preferenceKey) private var valueModeRaw = UsageValueMode.defaultValue.rawValue
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        if usage.isEnabled || claude.isEnabled || antigravity.isEnabled {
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
                    if antigravity.isEnabled {
                        providerSummary(name: "Antigravity", snapshot: antigravity.snapshot,
                                        at: antigravity.referenceDate, refreshing: false,
                                        emptyLabel: antigravityEmptyLabel,
                                        showsChevron: !usage.isEnabled && !claude.isEnabled)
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
        UsageSnapshotPresentation.shownCodexSnapshot(usage.snapshot, status: usage.status)
    }

    private func statusLabel(_ snapshot: AgentUsageSnapshot?, at referenceDate: Date, refreshing: Bool) -> String? {
        UsageSnapshotPresentation.statusLabel(snapshot, at: referenceDate, refreshing: refreshing, language: language)
    }

    private var codexEmptyLabel: String {
        UsageSnapshotPresentation.codexEmptyLabel(usage.status, language: language)
    }

    private var claudeEmptyLabel: String {
        L10n.string(ClaudeUsagePresentation.emptyTitle(state: claude.connection), language: language)
    }

    private var antigravityEmptyLabel: String {
        L10n.string(StatusLineUsagePresentation.emptyTitle(tool: .antigravity, state: antigravity.connection),
                    language: language)
    }

    @ViewBuilder
    private func windowLabels(_ snapshot: AgentUsageSnapshot, at referenceDate: Date) -> some View {
        ForEach(snapshot.windows) { window in
            Text(UsageSnapshotPresentation.windowSummary(window, snapshot: snapshot,
                at: referenceDate, mode: UsageValueMode.stored(valueModeRaw), language: language))
                .font(Typo.islandMeta)
                .foregroundStyle(UsageSnapshotPresentation.freshness(snapshot, at: referenceDate) == .fresh
                    ? Palette.textSecondary : Palette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
