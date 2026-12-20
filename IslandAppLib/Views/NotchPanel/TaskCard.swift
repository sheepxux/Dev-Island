import SwiftUI
import IslandCore

/// One task row in the panel, laid out as Vibe Island's session card.
///
/// Agent tile with status badge, then three lines: "project ⎇ branch ·
/// title" in bold; "You: …", the first line of the latest prompt; and the
/// step in flight or the turn's phase. At the right, level with the first
/// line: the icon of the terminal or app the session runs in
/// (`SessionHostApp`; the Agent's name as a label only where the row has no
/// mark of the Agent) and a short time capsule ("<1m"),
/// which gives way to a green dot on a finished turn the user has not
/// opened and, under the pointer, to a button that puts the session away
/// (`HiddenSessions`), as Vibe Island's cards have one; a row that cannot
/// be put away shows a chevron there.
/// A session at rest whose result has been seen takes one line instead
/// (`restsOnOneLine`): a grey dot, the first line in grey, the label and the
/// time; measured off Vibe Island 1.0.56 on 2026-11-25, as are the row's
/// insets and heights.
/// Rows stay transparent until hovered so the panel reads as one calm
/// surface instead of a stack of animated cards.
struct TaskCard: View {
    let task: AgentTask
    var isHighlighted: Bool = false
    /// Deterministic override for previews/tests. Production leaves this nil
    /// so each live row owns its one-second clock without invalidating the
    /// surrounding list or sibling rows.
    var now: Date? = nil
    /// Hidden panel rows stop their local status animation completely.
    var isLive: Bool = true
    /// Set only when a visible project heading already supplies this context.
    var projectContextTitle: String? = nil
    /// For a row with no project heading above it: the title carries the
    /// project as well as the session, so two sessions stay tellable apart.
    var namesProject = false
    /// The model and effort the session runs with, when its Agent says.
    var model: AgentModelLabel? = nil
    /// How fast this turn was written, when the user asked to see it.
    var outputSpeed: AgentOutputSpeed? = nil
    /// A finished turn the user has not opened yet (`CompletionReadMarks`):
    /// a green dot where the chevron appears on hover, as Vibe Island marks
    /// it.
    var isUnread: Bool = false
    /// The session rests and has nothing new to show: one line, no tile.
    var restsOnOneLine = false
    /// Puts the session away from the island; nil for a row that cannot be
    /// (it waits on the user, or it is example content).
    var onHide: (() -> Void)? = nil
    /// Deterministic override for previews/tests: draw the row as it is
    /// under the pointer.
    var showsHoverState = false
    /// For example content, which has no checkout to ask: the branch to
    /// show. The switch that hides the branch hides this one too.
    var branchOverride: String? = nil
    let onTap: () -> Void

    @State private var pointerIsOver = false
    private var isHovering: Bool { pointerIsOver || showsHoverState }
    @State private var branchCache = ProjectBranchCache.shared
    @Environment(\.devIslandLanguage) private var language
    @Environment(\.islandExpandedTextSize) private var textSize
    /// Display › Session Cards: what the owner chose to see on a card.
    @Environment(\.islandSessionCardDetails) private var details

    /// The model and effort, as far as they are shown.
    private var modelText: String? { details.modelText(model) }

    @ViewBuilder
    var body: some View {
        if let now {
            card(at: now)
        } else if task.compactingSince != nil {
            // The seconds of "Compacting · 12s" run on any session, also
            // one that is at rest.
            TimelineView(.animation(minimumInterval: 1, paused: !isLive)) { context in
                card(at: context.date)
            }
        } else if PanelClockPresentation.taskNeedsLiveTick(task.status) {
            TimelineView(
                .animation(minimumInterval: task.source == "codex" ? 60 : 1, paused: !isLive)
            ) { context in
                card(at: context.date)
            }
        } else {
            card(at: task.updatedAt)
        }
    }

    private func card(at referenceDate: Date) -> some View {
        Button(action: onTap) {
            Group {
                if restsOnOneLine {
                    restingRow(at: referenceDate)
                } else {
                    fullRow(at: referenceDate)
                }
            }
            .background {
                RoundedRectangle(cornerRadius: NotchMetrics.panelRowRadius, style: .continuous)
                    .fill(cardBackground)
                    .animation(Motion.hoverHighlight, value: isHovering)
            }
            .overlay {
                // Under the pointer a quiet ring, as Vibe Island's cards
                // have; the row the island opened for keeps a stronger one,
                // so the two stay distinct.
                if isHighlighted || isHovering {
                    RoundedRectangle(cornerRadius: NotchMetrics.panelRowRadius, style: .continuous)
                        .strokeBorder(isHighlighted ? Palette.textTertiary : Palette.hairline, lineWidth: 0.75)
                        .allowsHitTesting(false)
                }
            }
        }
        .buttonStyle(PressableButtonStyle())
        // Outside the row's own button, so it takes its own click.
        .overlay(alignment: .topTrailing) {
            if let onHide, isHovering {
                Button(action: onHide) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Palette.textSecondary)
                        .frame(width: 28, height: 17)
                        .background(labelShape.fill(Palette.islandTile))
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle())
                .pointingHandCursor()
                .help(L10n.string("Hide this session from the island until it works again or needs you.",
                                  language: language))
                // Where the time capsule sits, level with the first line.
                .padding(.trailing, TaskCardMetrics.trailingPadding)
                .padding(.top, restsOnOneLine
                    ? (TaskCardMetrics.restingHeight - 17) / 2
                    : TaskCardMetrics.verticalPadding + 1)
                .transition(.opacity)
            }
        }
        .animation(Motion.hoverHighlight, value: isHovering)
        .onHover { pointerIsOver = $0 }
        .pointingHandCursor()
        // The first line is cut when it is long; the tooltip keeps it whole.
        .help([titleParts.session == task.title ? nil : titleParts.session,
               details.showsProjectName || titleParts.session == task.title ? task.title : nil, projectBranch,
               modelText, outputSpeed.map { IslandOutputSpeed.text($0, language: language) }, host?.name]
            .compactMap { $0 }.joined(separator: "\n"))
        .animation(Motion.colorTransition, value: isHighlighted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary(at: referenceDate))
        // Replacing the children also drops the button they made.
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onTap)
        .accessibilityActions {
            if let onHide {
                Button(L10n.string("Hide from the Island", language: language), action: onHide)
            }
        }
        .accessibilityHint(
            L10n.format(
                "Open %@",
                language: language,
                agentDisplayName
            )
        )
    }

    // MARK: - Pieces

    /// The Agent tile, then up to three lines.
    private func fullRow(at referenceDate: Date) -> some View {
        HStack(alignment: .top, spacing: TaskCardLeadingIdentityMetrics.gap) {
            AgentStatusTile(source: task.source, status: task.status, isLive: isLive,
                            isInterruption: task.isUserInterruption)
                .frame(
                    width: TaskCardLeadingIdentityMetrics.width,
                    alignment: .leading
                )

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    titleLine
                        .frame(maxWidth: .infinity, alignment: .leading)
                    trailingMarks(at: referenceDate)
                }

                if let prompt = promptLine {
                    Text(verbatim: prompt)
                        .font(Typo.islandMeta(textSize))
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                statusLine(at: referenceDate)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(Motion.colorTransition, value: liveActivity == nil)
        }
        .padding(.leading, TaskCardMetrics.horizontalPadding)
        .padding(.trailing, TaskCardMetrics.trailingPadding)
        .padding(.vertical, TaskCardMetrics.verticalPadding)
        .frame(maxWidth: .infinity, minHeight: TaskCardMetrics.minHeight, alignment: .leading)
    }

    /// One line for a session at rest: a grey dot where the tile would
    /// start, the first line in grey, the same marks at the right.
    private func restingRow(at referenceDate: Date) -> some View {
        HStack(alignment: .center, spacing: TaskCardMetrics.restingDotGap) {
            Circle()
                .fill(Palette.islandControlHover)
                .frame(width: TaskCardMetrics.restingDotSize, height: TaskCardMetrics.restingDotSize)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                titleLine
                    .frame(maxWidth: .infinity, alignment: .leading)
                trailingMarks(at: referenceDate)
            }
        }
        .padding(.leading, TaskCardMetrics.restingLeadingPadding)
        .padding(.trailing, TaskCardMetrics.trailingPadding)
        .frame(maxWidth: .infinity, minHeight: TaskCardMetrics.restingHeight, alignment: .leading)
    }

    /// "project ⎇ branch · title", bold, on one line. The branch gives way
    /// first when the row is narrow; it stays in the tooltip and VoiceOver.
    private var titleLine: some View {
        ViewThatFits(in: .horizontal) {
            titleRow(includesBranch: true)
                .fixedSize(horizontal: true, vertical: false)
            titleRow(includesBranch: false)
        }
        .font(Typo.islandRowTitle(textSize))
    }

    private func titleRow(includesBranch: Bool) -> some View {
        let parts = titleParts
        return HStack(spacing: 3) {
            if let project = parts.project {
                Text(verbatim: project)
                    .foregroundStyle(titleInk)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            if includesBranch, let branch = projectBranch {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(verbatim: branch)
                }
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
                .padding(.leading, 2)
            }
            if let session = parts.session {
                if parts.project != nil || (includesBranch && projectBranch != nil) { separator }
                Text(verbatim: session)
                    .foregroundStyle(titleInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    /// A resting row's first line is quieter than a live one's.
    private var titleInk: Color {
        restsOnOneLine ? Palette.textSecondary : Palette.textPrimary
    }

    /// The project (when no heading above names it) and the session's own
    /// title. A session without a title of its own is named by its project
    /// or a short reference alone.
    private var titleParts: (project: String?, session: String?) {
        TaskCardPresentation.titleParts(for: task, namesProject: namesProject && details.showsProjectName,
                                        projectContextTitle: projectContextTitle, language: language)
    }

    /// "You: …": what the user last asked, when the Agent reports it and it
    /// says more than the title already does.
    private var promptLine: String? {
        TaskCardPresentation.promptLine(for: task, title: titleParts.session, language: language)
    }

    /// The third line: the step in flight while the session works, else the
    /// turn's phase ("Reply finished", "Interrupted"). The model and the
    /// speed follow quietly when there is room.
    @ViewBuilder
    private func statusLine(at referenceDate: Date) -> some View {
        let extras = [modelText,
                      outputSpeed.map { IslandOutputSpeed.text($0, language: language) }].compactMap { $0 }
        if let compacting = CompactionPresentation.line(for: task, at: referenceDate, language: .sessionStatus) {
            // In place of the tool call and the phase while it lasts.
            Text(verbatim: compacting)
                .font(Typo.islandMeta(textSize))
                .monospacedDigit()
                .foregroundStyle(Palette.stateCompacting)
                .lineLimit(1)
                .transition(.opacity)
        } else if let activity = liveActivity {
            activityLine(activity)
                .transition(.opacity)
        } else if displayedPhase != nil || !extras.isEmpty {
            HStack(spacing: 5) {
                if let phase = displayedPhase {
                    // The user's own stop asks nothing of them, so it is not
                    // orange (Vibe Island's is): orange means "needs you" alone.
                    Text(phase)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                }
                ForEach(Array(extras.enumerated()), id: \.offset) { index, extra in
                    if index > 0 || displayedPhase != nil { separator }
                    Text(verbatim: extra)
                        .monospacedDigit()
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                }
            }
            .font(Typo.islandMeta(textSize))
        }
    }

    /// Where the session runs, then the time capsule; a green dot in the
    /// capsule's place on an unread finish, a chevron under the pointer.
    ///
    /// The Agent's name is not repeated beside its own mark (the owner's
    /// choice, contract v7.2.107). It is written where the row has no such
    /// mark: a row at rest has a dot for a tile, and an Agent without a
    /// logo has a monogram (Vibe Island's changelog, 1.0.56, says a custom
    /// Agent with no icon keeps its name).
    private func trailingMarks(at referenceDate: Date) -> some View {
        HStack(spacing: TaskCardMetrics.labelGap) {
            if namesAgent {
                Text(verbatim: agentDisplayName)
                    .font(Typo.islandRowLabel)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, TaskCardMetrics.labelPadding)
                    .padding(.vertical, 1.5)
                    .background(labelShape.fill(Palette.islandTile))
            }
            if let host {
                SessionHostMark(app: host)
            }

            ZStack {
                Text(verbatim: PanelClockPresentation.compactElapsed(for: task, at: referenceDate))
                    .font(Typo.islandRowLabel)
                    .monospacedDigit()
                    .foregroundStyle(Palette.textTertiary)
                    .fixedSize()
                    .padding(.horizontal, TaskCardMetrics.labelPadding)
                    .padding(.vertical, 1.5)
                    .background(labelShape.fill(Palette.islandTile))
                    .opacity(isUnread || isHovering ? 0 : 1)
                if isUnread {
                    Circle()
                        .fill(Palette.stateCompleted)
                        .frame(width: TaskCardMetrics.unreadDotSize, height: TaskCardMetrics.unreadDotSize)
                        .opacity(isHovering ? 0 : 1)
                        .transition(.opacity.combined(with: .scale(scale: 0.4)))
                }
                // The hide button takes this place under the pointer
                // (drawn over the row, where it can take its own click).
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.textTertiary)
                    .opacity(isHovering && onHide == nil ? 1 : 0)
            }
            .animation(Motion.hoverHighlight, value: isHovering)
            .animation(Motion.colorTransition, value: isUnread)
        }
        .accessibilityHidden(true)
    }

    /// Whether the row writes the Agent's name: only where nothing else
    /// on it is the Agent's mark.
    private var namesAgent: Bool {
        TaskCardPresentation.namesAgent(restsOnOneLine: restsOnOneLine,
                                        hasLogo: AgentBrand.logo(for: task.source) != nil)
    }

    /// The app the session runs in, when it is known and shown.
    private var host: SessionHostApp? {
        details.showsTerminal ? SessionHostApps.host(source: task.source, jumpContext: task.jumpContext) : nil
    }

    /// The Agent label and the time: rounded rectangles, as Vibe Island's.
    private var labelShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: TaskCardMetrics.labelRadius, style: .continuous)
    }

    /// The tool call in flight while the session works: its third line, as
    /// Vibe Island's cards carry one.
    private var liveActivity: AgentToolActivity? {
        details.showsActivity && task.status == .running ? task.currentActivity : nil
    }

    /// "Read  sidebar.tsx · 741 lines": the tool in blue, what it acts on in
    /// grey, both monospaced; the result, once there is one, quieter still.
    private func activityLine(_ activity: AgentToolActivity) -> some View {
        HStack(spacing: 5) {
            Text(verbatim: activity.tool)
                .font(Typo.islandCode(textSize))
                .foregroundStyle(Palette.islandToolName)
                .lineLimit(1)
                .layoutPriority(1)
            if let subject = activity.subject {
                Text(verbatim: subject)
                    .font(Typo.islandCode(textSize))
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let detail = activity.detail {
                Text(verbatim: "· \(ToolActivityPresentation.detail(detail, language: .sessionStatus))")
                    .font(Typo.islandMeta(textSize))
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var separator: some View {
        Text(verbatim: "·")
            .foregroundStyle(Palette.textTertiary)
            .accessibilityHidden(true)
    }

    /// The row the island opened for carries a ring as well as a tint, so
    /// it stays distinct from the row under the pointer (a tint alone was
    /// 1.06:1 against a hovered row).
    private var cardBackground: Color {
        if isHighlighted {
            return Palette.textPrimary.opacity(0.06)
        }
        return isHovering ? Palette.textPrimary.opacity(0.045) : .clear
    }

    private var agentDisplayName: String {
        if task.source == "manus" { return "Manus" }
        return LocalAgentRegistry.descriptor(for: task.source)?.displayName
            ?? task.source.replacingOccurrences(of: "-", with: " ").capitalized
    }

    private func durationString(at referenceDate: Date) -> String {
        PanelClockPresentation.taskTimingLabel(for: task, at: referenceDate, language: language)
    }

    /// Branch of the project directory a local session runs in. Remote and
    /// non-git sessions have none; the cache refreshes it off the main
    /// thread so a checkout switch shows up within half a minute.
    private var projectBranch: String? {
        details.showsBranch ? (branchOverride ?? branchCache.branch(forTaskURL: task.taskURL)) : nil
    }

    private var visibleTitle: String {
        namesProject && details.showsProjectName
            ? TaskCardPresentation.sessionContext(for: task, language: language)
            : TaskCardPresentation.title(for: task, projectContextTitle: projectContextTitle, language: language)
    }

    private func accessibilitySummary(at referenceDate: Date) -> String {
        let visibleTitle = visibleTitle
        // A title that already names the project is not followed by it again.
        let accessibleTitle = visibleTitle == task.title || namesProject || !details.showsProjectName
            ? visibleTitle
            : [visibleTitle, task.title].joined(separator: L10n.string(", ", language: language))
        let details = [isUnread ? L10n.string("Unread", language: language) : nil,
                       promptLine,
                       // The word only: the running seconds would be read out again and again.
                       task.isCompacting(at: referenceDate) ? CompactionPresentation.word(language: .sessionStatus) : nil,
                       liveActivity.map { ToolActivityPresentation.summary($0, language: .sessionStatus) },
                       modelText,
                       outputSpeed.map { IslandOutputSpeed.spokenText($0, language: language) },
                       projectBranch, displayedPhase == statusLabel ? nil : displayedPhase, host?.name]
            .compactMap { $0 }
            .map { L10n.format(", %@", language: language, $0) }
            .joined()
        return L10n.format(
            "%@, %@, %@%@, %@",
            language: language,
            agentDisplayName,
            accessibleTitle,
            statusLabel,
            details,
            durationString(at: referenceDate)
        )
    }

    private var statusLabel: String {
        if task.source == "codex",
           let response = CodexSessionMonitoringPresentation.responseStatus(task.status, phase: task.currentPhase,
                                                                            language: .sessionStatus) {
            return response
        }
        let key: String
        switch task.status {
        case .running:   key = "Running"
        case .waiting:   key = "Needs attention"
        case .completed: key = "Completed"
        case .failed:    key = "Failed"
        }
        return L10n.string(key, language: .sessionStatus)
    }

    /// What the session is doing, in the Agents' own vocabulary
    /// (`DevIslandLanguage.sessionStatus`).
    private var displayedPhase: String? {
        CodexSessionMonitoringPresentation.displayPhase(for: task, language: .sessionStatus)
    }
}

enum TaskCardPresentation {
    /// Whether a row writes its Agent's name as a label (contract
    /// v7.2.107). A full card does not: its tile is the Agent's mark. A row
    /// at rest has no tile, and an Agent that ships no logo has a monogram
    /// for one; there the name stays.
    static func namesAgent(restsOnOneLine: Bool, hasLogo: Bool) -> Bool {
        restsOnOneLine || !hasLogo
    }

    /// Whether a row takes one line: the session finished, the user has seen
    /// the result, and nothing hangs under the row (a recap, a checklist).
    /// A session that works, waits, failed or compacts keeps its three lines.
    static func restsOnOneLine(_ task: AgentTask, isUnread: Bool, carriesDetail: Bool,
                               at now: Date = .now) -> Bool {
        task.status == .completed && !isUnread && !carriesDetail && !task.isCompacting(at: now)
    }

    /// The live session's own name or first prompt line, else its title.
    static func liveTitle(for task: AgentTask) -> String {
        task.sessionTitle?.text ?? task.title
    }

    /// Project and session in one line, for a surface that names a single
    /// session without a heading above it.
    static func sessionContext(for task: AgentTask, language: DevIslandLanguage = .current) -> String {
        guard let session = task.sessionTitle?.text else { return task.title }
        let project = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !project.isEmpty else { return session }
        return L10n.format("%@ · %@", language: language, project, session)
    }

    /// The two halves of a card's first line: the project, when no heading
    /// above already names it, and the session's own title.
    static func titleParts(for task: AgentTask, namesProject: Bool, projectContextTitle: String?,
                           language: DevIslandLanguage = .current) -> (project: String?, session: String?) {
        guard let session = task.sessionTitle?.text else {
            return (nil, title(for: task, projectContextTitle: projectContextTitle, language: language))
        }
        let project = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return (namesProject && !project.isEmpty ? project : nil, session)
    }

    /// "You: fix the card": the first line of the latest prompt. None when
    /// the Agent reports no prompt, or when the title is that same line.
    static func promptLine(for task: AgentTask, title: String?,
                           language: DevIslandLanguage = .current) -> String? {
        guard let prompt = task.latestPrompt?.trimmingCharacters(in: .whitespacesAndNewlines),
              !prompt.isEmpty, prompt != title, prompt != task.title else { return nil }
        return L10n.format("You: %@", language: language, prompt)
    }

    /// A live session's name or first prompt wins. Otherwise folder-only
    /// titles are common with local hooks: when the heading already names
    /// that folder, a stable short reference makes adjacent sessions
    /// distinguishable without inventing a task name.
    static func title(for task: AgentTask, projectContextTitle: String?,
                      language: DevIslandLanguage = .current) -> String {
        if let session = task.sessionTitle?.text { return session }
        let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let context = projectContextTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !context.isEmpty, title == context else { return task.title }
        return L10n.format("Session · %@", language: language, "#" + String(task.id.suffix(8)))
    }
}

/// Leading column shared by task rows and the surfaces indented under them.
enum TaskCardLeadingIdentityMetrics {
    /// Status marks on surfaces that have no Agent tile of their own.
    static let statusSize: CGFloat = 12
    static let spacing: CGFloat = 9
    static let tileSize: CGFloat = 30
    /// Between the leading column and the text.
    static let gap: CGFloat = 11
    /// The badge's edge, ring excluded.
    static let badgeSize: CGFloat = 14
    static let badgeRing: CGFloat = 1.5
    /// How far the badge hangs past the tile's corner.
    static let badgeOverhang: CGFloat = 3
    /// The island's pixel mark in the badge: three 4 pt cells on a black
    /// plate a point larger each side.
    static let badgeMarkSize: CGFloat = 12
    static let badgePlateRadius: CGFloat = 3.5
    /// 36: with the row's inset and the gap, the text starts 69 pt from the
    /// panel's edge, where Vibe Island's does.
    static let width: CGFloat = 36
}

/// A row's leading mark: the Agent's logo on a tile, with its state in a
/// badge on the tile's corner, the way macOS badges an app icon. The tile
/// gives the logo its own ground, so the badge reads as a separate signal
/// rather than part of the mark.
struct AgentStatusTile: View {
    let source: String
    let status: TaskStatus
    var isLive: Bool = true
    /// The surface behind the tile, so the badge reads as cut out of it.
    var ringColor: Color = Palette.islandTop
    /// The user stopped this turn: a neutral stop, not a red cross.
    var isInterruption: Bool = false

    var body: some View {
        AgentLogoBadge(
            source: source,
            size: TaskCardLeadingIdentityMetrics.tileSize,
            ink: Palette.textPrimary,
            badge: Palette.islandTile
        )
        .overlay(alignment: .bottomTrailing) {
            badge.offset(
                x: TaskCardLeadingIdentityMetrics.badgeOverhang,
                y: TaskCardLeadingIdentityMetrics.badgeOverhang
            )
        }
        .accessibilityHidden(true)
    }

    /// The island's own pixel mark on the tile's corner, moving as the
    /// island's does: going round while it works, pulsing while it waits,
    /// a plus once done, a cross when it failed. The owner asked for it in
    /// place of the round badge with its dots on 2026-11-26 ("和灵动岛的图标
    /// 一样", contract v7.2.84). A stopped turn keeps its neutral stop.
    @ViewBuilder
    private var badge: some View {
        if isInterruption {
            stopBadge
        } else {
            IslandLiveMark(state: barState, isLive: isLive,
                           size: TaskCardLeadingIdentityMetrics.badgeMarkSize)
                .frame(width: TaskCardLeadingIdentityMetrics.badgeSize,
                       height: TaskCardLeadingIdentityMetrics.badgeSize)
                .background(
                    RoundedRectangle(cornerRadius: TaskCardLeadingIdentityMetrics.badgePlateRadius,
                                     style: .continuous)
                        .fill(Palette.notchBlack)
                )
                .padding(TaskCardLeadingIdentityMetrics.badgeRing)
                .background(
                    RoundedRectangle(cornerRadius: TaskCardLeadingIdentityMetrics.badgePlateRadius
                                     + TaskCardLeadingIdentityMetrics.badgeRing, style: .continuous)
                        .fill(ringColor)
                )
        }
    }

    private var barState: BarState {
        switch status {
        case .running:   return .running
        case .waiting:   return .waiting
        case .completed: return .completed
        case .failed:    return .failed
        }
    }

    private var stopBadge: some View {
        Image(systemName: symbolName)
            .font(.system(size: 7.5, weight: .black))
            .foregroundStyle(glyphColor)
            .frame(
                width: TaskCardLeadingIdentityMetrics.badgeSize,
                height: TaskCardLeadingIdentityMetrics.badgeSize
            )
            .background(Circle().fill(badgeColor))
            .padding(TaskCardLeadingIdentityMetrics.badgeRing)
            .background(Circle().fill(ringColor))
    }

    private var symbolName: String {
        if isInterruption { return "stop.fill" }
        switch status {
        case .running:   return "ellipsis"
        case .waiting:   return "exclamationmark"
        case .completed: return "checkmark"
        case .failed:    return "xmark"
        }
    }

    private var badgeColor: Color {
        if isInterruption { return Palette.islandBadgeNeutral }
        switch status {
        case .running:   return Palette.stateRunning
        case .waiting:   return Palette.stateWaiting
        case .completed: return Palette.stateCompleted
        case .failed:    return Palette.stateFailed
        }
    }

    /// Black on every state hue (7:1 or more on the running blue); light on
    /// the neutral stop.
    private var glyphColor: Color {
        isInterruption ? Palette.textPrimary : Palette.notchBlack
    }
}

/// Row geometry shared by task rows, response receipts and the panel header
/// so their leading marks sit in one column.
enum TaskCardMetrics {
    static let horizontalPadding: CGFloat = 12
    /// The time capsule ends 20.5 pt from the panel's edge.
    static let trailingPadding: CGFloat = 10.5
    /// Above the first line and below the last.
    static let verticalPadding: CGFloat = 10
    static let minHeight: CGFloat = 52
    /// A session at rest: one line.
    static let restingHeight: CGFloat = 40
    static let restingDotSize: CGFloat = 5.5
    /// The dot starts 20 pt from the panel's edge, the text 34 pt.
    static let restingLeadingPadding: CGFloat = 10
    static let restingDotGap: CGFloat = 8.5
    /// The Agent label and the time capsule.
    static let labelRadius: CGFloat = 4.5
    static let labelPadding: CGFloat = 5
    static let labelGap: CGFloat = 7
    /// The green dot on a finished turn the user has not opened.
    static let unreadDotSize: CGFloat = 7
}

/// The app a session runs in, at a card's right end: its own icon, with a
/// thin light rim. The rim follows the icon's own outline and is what makes
/// a dark icon (Terminal's is black) show on the black card; a plate behind
/// it did the same and read as a button.
struct SessionHostMark: View {
    let app: SessionHostApp

    /// The icon's canvas. macOS leaves a margin around the artwork, so the
    /// shape drawn is about 14 pt: the time capsule's height.
    static let iconSize: CGFloat = 17
    /// What the mark takes in the row: no taller than the time capsule, so
    /// the first line keeps its height.
    static let layoutSize: CGFloat = 15

    var body: some View {
        Image(nsImage: app.icon)
            .resizable()
            .interpolation(.high)
            .frame(width: Self.iconSize, height: Self.iconSize)
            .shadow(color: .white.opacity(0.8), radius: 0.4)
            .shadow(color: .white.opacity(0.3), radius: 1.2)
            .frame(width: Self.layoutSize, height: Self.layoutSize)
            .accessibilityHidden(true)
    }
}

/// A session's state as a bare SF Symbol, for nested rows too small for an
/// Agent tile.
struct TaskStatusGlyph: View {
    let status: TaskStatus
    let size: CGFloat
    let isLive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: symbolName)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(status.color)
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(
                .variableColor.iterative.dimInactiveLayers.nonReversing,
                options: .repeating,
                isActive: status == .running && isLive && !reduceMotion
            )
            .frame(width: size + 2)
    }

    private var symbolName: String {
        switch status {
        case .running:   return "ellipsis"
        case .waiting:   return "exclamationmark.circle.fill"
        case .completed: return "checkmark.circle.fill"
        case .failed:    return "xmark.circle.fill"
        }
    }
}

// PREVIEWS && DEBUG — references TaskStore.previewTasks which is
// inside a #if DEBUG extension, so release builds must strip this.
#if PREVIEWS && DEBUG
#Preview("Task cards — all states") {
    VStack(spacing: 6) {
        ForEach(TaskStore.previewTasks) { task in
            TaskCard(task: task, onTap: {})
        }
        TaskCard(task: AgentTask(
            id: "t4",
            source: "manus",
            title: "Generate quarterly revenue chart with breakdown by region",
            status: .failed,
            currentPhase: "Connection error",
            createdAt: Date(timeIntervalSinceNow: -240),
            updatedAt: Date(),
            taskURL: "https://manus.im/task/t4"
        ), onTap: {})
    }
    .padding(12)
    .frame(width: 380)
    .background(Palette.notchBlack)
}
#endif
