import AppKit
import SwiftUI
import IslandCore

/// Collapsed bar, laid out as Vibe Island's compact island.
///
/// Leading: the light animation (the pixel sprite, in the state's hue:
/// running blue whatever the tool) while sessions run, finish or fail, with
/// the state's pixel glyph
/// beside it (a blinking cursor once done, a pulsing "!" after a failure, a
/// bobbing "?" while something waits); the Agent's icon and name in its
/// place only while a session waits for the user. Trailing: how many
/// sessions there are, after an orange bell while anything waits. No logo
/// otherwise, and no words: the panel says the rest. The edge glow that
/// goes with each state is drawn by the surface (`IslandMorphSurface.edgeGlow`).
///
/// Two shapes by `NotchMetrics.Layout`:
/// - **Notched display**: the two slots sit in the ears either side of the
///   hardware notch, so nothing renders behind the camera.
/// - **No-notch display** (Mac mini, external displays): one capsule with
///   the two slots at its ends.
struct NotchBarView: View {
    let state: BarState
    let summary: TaskStatusSummary
    /// For VoiceOver only; the bar shows no words but the Agent's name.
    var title: String = "No sessions"
    /// Shared pending-item count, including questions and approvals from all Agents.
    var attentionCount: Int = 0
    /// Agent the bar is reporting on: the first pending request's, else the
    /// primary session's.
    var source: String? = nil
    let layout: NotchMetrics.Layout
    /// Whether the slots are shown. Previews can still toggle it directly.
    var showsContent: Bool = true
    /// When `false` the view renders content only — no background shape.
    /// Use this when the parent (`IslandRootView`) draws a single morphing
    /// shape that spans both bar and panel modes.
    var drawsBackdrop: Bool = true
    /// Width the bar spans, when the island is wider than the layout's
    /// compact width (an Agent's name in the leading slot).
    var bandWidth: CGFloat? = nil
    /// The sprite's wave while sessions work: thought, or a tool call. The
    /// hue is the state's.
    var liveTint: IslandLiveTint = .thinking
    /// The session the island names is compacting its context.
    var liveIsCompacting = false
    /// Whether the sprite may loop; off while the silhouette morphs.
    var liveIsAnimated: Bool = true
    /// What the live session is doing, for VoiceOver.
    var liveAccessibilityLabel: String? = nil
    /// A short status ("Compacting", "Working") centred in the capsule of a
    /// display without a notch, as Vibe Island shows there. Beside a notch
    /// the camera takes the middle, so it is never shown.
    var centerStatus: String? = nil
    /// A result nobody has looked at yet: a dot before the count once that
    /// result no longer leads the island.
    var resultMark: ResultMark? = nil
    /// One usage window in the leading slot, in place of the light and the
    /// centred status (Display › Show Usage on the Collapsed Island). The
    /// island decides when: never while something waits.
    var usage: IslandBarUsage? = nil
    @Environment(\.devIslandLanguage) private var language

    /// Gap between the Agent's icon and its name.
    static let identitySpacing: CGFloat = 6

    var body: some View {
        if drawsBackdrop {
            ZStack {
                backdrop
                    .animation(Motion.colorTransition, value: state)
                content
                    .opacity(showsContent ? 1 : 0)
            }
            .frame(width: bandWidth ?? layout.totalWidth, height: layout.barHeight)
        } else {
            content
                .opacity(showsContent ? 1 : 0)
                .frame(width: bandWidth ?? layout.totalWidth, height: layout.barHeight)
        }
    }

    // MARK: - Backdrop (shape + color)

    @ViewBuilder
    private var backdrop: some View {
        if layout.hasNotch {
            NotchBarShape(
                notchWidth: layout.notchWidth,
                notchHeight: layout.notchHeight
            )
            .fill(Palette.notchBlack)
        } else {
            UnevenRoundedRectangle(
                cornerRadii: RectangleCornerRadii(
                    topLeading: 0,
                    bottomLeading: NotchMetrics.syntheticCornerRadius,
                    bottomTrailing: NotchMetrics.syntheticCornerRadius,
                    topTrailing: 0
                ),
                style: .continuous
            )
            .fill(Palette.notchBlack)
            .overlay {
                NotchShoulders(radius: NotchMetrics.syntheticShoulderRadius).fill(Palette.notchBlack)
            }
        }
    }

    // MARK: - Content

    /// The Agent's icon and name stand in for the light only while it waits
    /// for the user, and only beside a hardware notch, where the camera
    /// leaves no room for words. On a display without a notch Vibe Island
    /// keeps the light, orange with its "?", and centres what waits (the
    /// command to approve), so Dev Island does the same there.
    static func showsAgentIdentity(state: BarState, attentionCount: Int, source: String?,
                                   hasNotch: Bool) -> Bool {
        hasNotch && source != nil && (state == .waiting || attentionCount > 0)
    }

    private var showsIdentity: Bool {
        Self.showsAgentIdentity(state: state, attentionCount: attentionCount, source: source,
                                hasNotch: layout.hasNotch)
    }

    /// The Agent that waits has the leading slot before usage does.
    private var shownUsage: IslandBarUsage? { showsIdentity ? nil : usage }

    /// The centre stays empty beside the Agent's name and while idle.
    private var shownCenterStatus: String? {
        guard !layout.hasNotch, !showsIdentity, shownUsage == nil, state != .idle else { return nil }
        return centerStatus.flatMap { $0.isEmpty ? nil : $0 }
    }

    @ViewBuilder
    private var content: some View {
        Group {
            if layout.hasNotch {
                let width = bandWidth ?? layout.totalWidth
                let wingWidth = max(0, (width - layout.notchWidth) / 2)
                HStack(spacing: 0) {
                    leadingSlot
                        .frame(width: wingWidth, height: layout.menuBarHeight)
                    Color.clear
                        .frame(width: layout.notchWidth, height: layout.menuBarHeight)
                    trailingSlot
                        .frame(width: wingWidth, height: layout.menuBarHeight)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                HStack(spacing: 0) {
                    leadingSlot
                    Spacer(minLength: IslandBarMetrics.slotGap)
                    trailingSlot
                }
                .overlay {
                    if let status = shownCenterStatus {
                        Text(verbatim: status)
                            .font(Typo.compactLabel)
                            .foregroundStyle(Palette.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: IslandBarMetrics.maxCenterWidth(for: layout))
                            .contentTransition(.opacity)
                            .animation(Motion.colorTransition, value: status)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: min(28, layout.barHeight), alignment: .center)
                .frame(maxHeight: .infinity, alignment: .center)
                .padding(.horizontal, NotchMetrics.capsuleInset)
            }
        }
        .animation(Motion.colorTransition, value: showsIdentity)
        .animation(Motion.colorTransition, value: source)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    @ViewBuilder
    private var leadingSlot: some View {
        ZStack {
            if showsIdentity, let source {
                BarAgentIdentity(source: source)
                    .transition(.opacity)
            } else if let shownUsage {
                BarUsageToken(usage: shownUsage)
                    .transition(.opacity)
            } else if state != .idle {
                HStack(spacing: IslandBarMetrics.glyphSpacing) {
                    IslandLiveMark(state: state, tint: liveTint, isLive: liveIsAnimated,
                                   size: IslandBarMetrics.markSize, isCompacting: liveIsCompacting)
                    if let glyph = IslandStateGlyphKind.glyph(for: state) {
                        IslandStateGlyph(kind: glyph, color: state.color,
                                         isAnimated: liveIsAnimated)
                            .id(glyph)
                            .transition(.opacity)
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(Motion.colorTransition, value: state)
        .animation(Motion.colorTransition, value: shownUsage)
    }

    @ViewBuilder
    private var trailingSlot: some View {
        if summary.total > 0 {
            HStack(spacing: waitingCapsuleCount == nil ? BarAttentionBell.spacing : BarAttentionCapsule.spacing) {
                if let waitingCapsuleCount {
                    BarAttentionCapsule(count: waitingCapsuleCount)
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                } else if Self.showsBell(state: state) {
                    BarAttentionBell()
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                } else if let mark = shownResultMark {
                    BarResultDot(mark: mark)
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
                // `verbatim`: see the panel header's counts.
                Text(verbatim: "\(summary.total)")
                    .font(Typo.compactCount)
                    .monospacedDigit()
                    .foregroundStyle(Palette.textPrimary)
                    .contentTransition(.numericText(value: Double(summary.total)))
                    .animation(Motion.symbolSwap, value: summary.total)
                    .fixedSize()
                if let countLabel {
                    Text(verbatim: countLabel)
                        .font(Typo.compactCountLabel)
                        .foregroundStyle(Palette.textPrimary.opacity(0.55))
                        .fixedSize()
                        .transition(.opacity)
                }
            }
            .animation(Motion.colorTransition, value: countLabel)
            .animation(Motion.colorTransition, value: Self.showsBell(state: state))
            .animation(Motion.colorTransition, value: shownResultMark)
        }
    }

    /// The dot is for a result that no longer leads: while the island
    /// itself is in that result's state the light already says it, and
    /// while something waits the bell has the place.
    ///
    /// With usage in the leading slot there is no light to say it, so the
    /// dot stands for the result even while that result leads.
    static func shownResultMark(_ mark: ResultMark?, state: BarState, usageLeads: Bool = false) -> ResultMark? {
        guard let mark, state != .waiting, usageLeads || state != mark.state else { return nil }
        return mark
    }

    private var shownResultMark: ResultMark? {
        Self.shownResultMark(resultMark, state: state, usageLeads: shownUsage != nil)
    }

    /// The bell before the count says something waits on the user; the bar
    /// is in the waiting state whenever a request is pending.
    static func showsBell(state: BarState) -> Bool { state == .waiting }

    /// The detailed layout has room to say how many wait: the bell stands
    /// in a capsule with that number, before the count of all sessions, as
    /// Vibe Island's detailed island shows. The number is the pending
    /// requests', or the waiting sessions' when none is listed; never 0
    /// while the bell is up.
    static func waitingCapsuleCount(state: BarState, attentionCount: Int, waitingSessions: Int,
                                    layout: NotchMetrics.Layout) -> Int? {
        guard layout.showsDetail, showsBell(state: state) else { return nil }
        return max(attentionCount > 0 ? attentionCount : waitingSessions, 1)
    }

    /// The detailed layout says what the count counts, in small grey
    /// letters after it ("4 sessions"), as Vibe Island's detailed island
    /// does. While something waits the capsule has that room, and the word
    /// is left out, as it is there.
    static func countLabel(total: Int, state: BarState, layout: NotchMetrics.Layout,
                           language: DevIslandLanguage) -> String? {
        guard layout.showsDetail, total > 0, !showsBell(state: state) else { return nil }
        return L10n.string(total == 1 ? "session" : "sessions", language: language)
    }

    private var countLabel: String? {
        Self.countLabel(total: summary.total, state: state, layout: layout, language: language)
    }

    private var waitingCapsuleCount: Int? {
        Self.waitingCapsuleCount(state: state, attentionCount: attentionCount,
                                 waitingSessions: summary.waiting, layout: layout)
    }

    private var accessibilitySummary: String {
        var parts: [String] = []
        if let liveAccessibilityLabel { parts.append(liveAccessibilityLabel) } else if state != .idle { parts.append(title) }
        if let shownUsage { parts.append(shownUsage.accessibilityLabel) }
        if attentionCount > 0 {
            parts.append(L10n.format("%lld pending items", language: language, Int64(attentionCount)))
        } else {
            parts.append(summary.accessibilityLabel(language: language))
        }
        if let mark = shownResultMark {
            parts.append(L10n.string(mark == .failed ? "A session failed" : "Unread", language: language))
        }
        return parts.joined(separator: L10n.string(", ", language: language))
    }
}

/// The Agent waiting on the user: its icon, as an app icon, and its name.
struct BarAgentIdentity: View {
    let source: String

    var body: some View {
        HStack(spacing: NotchBarView.identitySpacing) {
            AgentLogoBadge(source: source, size: IslandBarMetrics.iconSize,
                           ink: Palette.notchBlack, badge: Palette.textPrimary)
            Text(verbatim: IslandBarMetrics.agentName(source))
                .font(Typo.compactLabel)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
                .fixedSize()
        }
        .id(source)
        .accessibilityHidden(true)
    }
}

/// Sizes of the compact island's two slots, measured with the AppKit twins
/// of their fonts: the island's width must be known to the silhouette and
/// the click-through region before SwiftUI lays the slots out.
enum IslandBarMetrics {
    /// The light animation in the leading slot: 10 pt, the height of Vibe
    /// Island's sprites on the same display (2026-11-23). It was 15.
    static let markSize: CGFloat = 10
    /// The waiting Agent's icon, in step with the 11 pt name beside it.
    static let iconSize: CGFloat = 14
    /// Least room between the two slots in the capsule.
    static let slotGap: CGFloat = 12
    /// Room between a slot and the notch or the ear's outer edge.
    static let earInset: CGFloat = 10
    /// Gap between the light and the state's glyph beside it.
    static let glyphSpacing: CGFloat = 4
    /// Sub-point differences between AppKit and SwiftUI text measurement
    /// must never clip a name.
    static let measurementSlack: CGFloat = 4

    static func agentName(_ source: String) -> String {
        if source == "manus" { return "Manus" }
        return LocalAgentRegistry.descriptor(for: source)?.displayName
            ?? source.replacingOccurrences(of: "-", with: " ").capitalized
    }

    static func leadingWidth(showsIdentity: Bool, source: String?, state: BarState,
                             usage: IslandBarUsage? = nil) -> CGFloat {
        if showsIdentity, let source {
            return ceil(iconSize + NotchBarView.identitySpacing
                + width(of: agentName(source), font: Typo.compactLabelNSFont)) + measurementSlack
        }
        if let usage { return ceil(BarUsageToken.width(usage)) + measurementSlack }
        guard state != .idle else { return 0 }
        guard IslandStateGlyphKind.glyph(for: state) != nil else { return markSize }
        return markSize + glyphSpacing + IslandStateGlyph.width(forHeight: markSize)
    }

    static func trailingWidth(total: Int, showsBell: Bool = false, showsResultDot: Bool = false,
                              waitingCapsuleCount: Int? = nil, countLabel: String? = nil) -> CGFloat {
        guard total > 0 else { return 0 }
        let bell: CGFloat
        if showsBell, let waitingCapsuleCount {
            bell = BarAttentionCapsule.width(count: waitingCapsuleCount) + BarAttentionCapsule.spacing
        } else {
            bell = showsBell ? BarAttentionBell.diameter + BarAttentionBell.spacing : 0
        }
        let dot = !showsBell && showsResultDot ? BarResultDot.diameter + BarAttentionBell.spacing : 0
        let label = countLabel.map { BarAttentionBell.spacing + width(of: $0, font: Typo.compactCountLabelNSFont) } ?? 0
        return ceil(bell + dot + width(of: "\(total)", font: Typo.compactCountNSFont) + label) + measurementSlack
    }

    /// The centre's widest, as Vibe Island's simple layout keeps a fixed
    /// width: a long tool call truncates rather than stretching the island.
    ///
    /// 86 pt is what a 194 pt island has left for the centre when the
    /// bell and a one-digit count sit at its trailing end: about twelve
    /// characters and an ellipsis at 11 pt, as Vibe Island shows.
    static let maxCenterWidth: CGFloat = 86
    /// The detailed layout's: 168 pt, the widest centre line measured on
    /// Vibe Island's 328 pt island (79.5 to 247.5 pt from its left edge).
    static let detailedMaxCenterWidth: CGFloat = 168

    static func maxCenterWidth(for layout: NotchMetrics.Layout) -> CGFloat {
        layout.showsDetail ? detailedMaxCenterWidth : maxCenterWidth
    }

    /// The centre's width: the text's own, up to `maxCenterWidth`. A tool
    /// call changes with every call, so it takes the whole of it, and the
    /// island keeps one width while the session works instead of breathing
    /// with each call.
    static func centerWidth(_ status: String?, reservesToolCallWidth: Bool = false,
                            maximum: CGFloat = maxCenterWidth) -> CGFloat {
        guard let status, !status.isEmpty else { return 0 }
        if reservesToolCallWidth { return maximum }
        return min(ceil(width(of: status, font: Typo.compactLabelNSFont)) + measurementSlack, maximum)
    }

    static func countWidth(_ count: Int) -> CGFloat {
        width(of: "\(count)", font: Typo.compactCountNSFont)
    }

    /// The compact island around its slots: never narrower than the
    /// layout's own compact width, never wider than the panel. A centred
    /// status (displays without a notch only) keeps equal room either side
    /// so it stays centred.
    static func width(leading: CGFloat, center: CGFloat = 0, trailing: CGFloat,
                      for layout: NotchMetrics.Layout,
                      panelSize: IslandPanelSize = .standard) -> CGFloat {
        let maximum = panelSize.panelWidth(for: layout) + layout.widthBoost
        if layout.hasNotch {
            let wing = max(leading, trailing) + 2 * earInset
            let minimumWing = (layout.totalWidth - layout.notchWidth) / 2
            return min(layout.notchWidth + 2 * max(wing, minimumWing), maximum)
        }
        let needed = center > 0
            ? center + 2 * (max(leading, trailing) + slotGap) + 2 * NotchMetrics.capsuleInset
            : leading + trailing + slotGap + 2 * NotchMetrics.capsuleInset
        return min(max(needed, layout.totalWidth), maximum)
    }

    private static func width(of text: String, font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }
}

// MARK: - Previews

#if PREVIEWS
private struct BarPreviewSample {
    let label: String
    let state: BarState
    let count: Int
}

private let barPreviewCases: [BarPreviewSample] = [
    .init(label: "Idle",      state: .idle,      count: 0),
    .init(label: "Running",   state: .running,   count: 1),
    .init(label: "Waiting",   state: .waiting,   count: 2),
    .init(label: "Completed", state: .completed, count: 3),
    .init(label: "Failed",    state: .failed,    count: 1),
]

private let notchedLayout = NotchMetrics.Layout(
    hasNotch: true,
    barHeight: 32,
    notchHeight: 32,
    menuBarHeight: 32,
    notchWidth: NotchMetrics.defaultNotchWidth,
    topMargin: 0
)

private let plainLayout = NotchMetrics.Layout(
    hasNotch: false,
    barHeight: 24,                    // idle within a 28pt menu bar
    notchHeight: 0,
    menuBarHeight: 28,
    notchWidth: NotchMetrics.defaultNotchWidth,
    topMargin: 0
)

#Preview("Bar — notched, five states") {
    VStack(spacing: 18) {
        ForEach(barPreviewCases, id: \.label) { sample in
            VStack(spacing: 6) {
                NotchBarView(
                    state: sample.state,
                    summary: .init(running: sample.state == .running ? sample.count : 0,
                                   waiting: sample.state == .waiting ? sample.count : 0,
                                   failed: sample.state == .failed ? sample.count : 0,
                                   completed: sample.state == .completed ? sample.count : 0),
                    source: "codex",
                    layout: notchedLayout
                )
                Text(sample.label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
    .padding(32)
    .background(Color.gray.opacity(0.25))
}

#Preview("Bar — capsule (no notch)") {
    VStack(spacing: 14) {
        ForEach(barPreviewCases, id: \.label) { sample in
            VStack(spacing: 6) {
                NotchBarView(
                    state: sample.state,
                    summary: .init(running: sample.state == .running ? sample.count : 0,
                                   waiting: sample.state == .waiting ? sample.count : 0,
                                   failed: sample.state == .failed ? sample.count : 0,
                                   completed: sample.state == .completed ? sample.count : 0),
                    source: "codex",
                    layout: plainLayout
                )
                Text(sample.label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
    .padding(32)
    .background(Color.gray.opacity(0.25))
}
#endif
