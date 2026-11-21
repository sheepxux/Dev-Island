import SwiftUI
import IslandCore

/// One task row in the panel.
///
/// Layout: Agent tile with status badge • session title +
/// agent·phase·duration • chevron on hover (a green dot in its place on a
/// finished turn the user has not opened).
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
    let onTap: () -> Void

    @State private var isHovering = false
    @State private var branchCache = ProjectBranchCache.shared
    @Environment(\.devIslandLanguage) private var language
    @Environment(\.islandExpandedTextSize) private var textSize

    @ViewBuilder
    var body: some View {
        if let now {
            card(at: now)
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
            HStack(spacing: 11) {
                AgentStatusTile(source: task.source, status: task.status, isLive: isLive,
                                isInterruption: task.isUserInterruption)
                    .frame(
                        width: TaskCardLeadingIdentityMetrics.width,
                        alignment: .leading
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(visibleTitle)
                        .font(Typo.islandTitle(textSize))
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)

                    metadata(at: referenceDate)

                    if let activity = liveActivity {
                        activityLine(activity)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(Motion.colorTransition, value: liveActivity == nil)

                ZStack {
                    if isUnread {
                        Circle()
                            .fill(Palette.stateCompleted)
                            .frame(width: TaskCardMetrics.unreadDotSize, height: TaskCardMetrics.unreadDotSize)
                            .opacity(isHovering ? 0 : 1)
                            .transition(.opacity.combined(with: .scale(scale: 0.4)))
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.textTertiary)
                        .opacity(isHovering ? 1 : 0)
                }
                .animation(Motion.hoverHighlight, value: isHovering)
                .animation(Motion.colorTransition, value: isUnread)
                .accessibilityHidden(true)
            }
            .padding(.horizontal, TaskCardMetrics.horizontalPadding)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: TaskCardMetrics.minHeight, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: NotchMetrics.panelRowRadius, style: .continuous)
                    .fill(cardBackground)
                    .animation(Motion.hoverHighlight, value: isHovering)
            }
            .overlay {
                if isHighlighted {
                    RoundedRectangle(cornerRadius: NotchMetrics.panelRowRadius, style: .continuous)
                        .strokeBorder(Palette.hairline, lineWidth: 0.75)
                        .allowsHitTesting(false)
                }
            }
        }
        .buttonStyle(PressableButtonStyle())
        .onHover { isHovering = $0 }
        .pointingHandCursor()
        .help([task.title, projectBranch, model?.displayText,
               outputSpeed.map { IslandOutputSpeed.text($0, language: language) }]
            .compactMap { $0 }.joined(separator: "\n"))
        .animation(Motion.colorTransition, value: isHighlighted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary(at: referenceDate))
        .accessibilityHint(
            L10n.format(
                "Open %@",
                language: language,
                agentDisplayName
            )
        )
    }

    // MARK: - Pieces

    /// Preserve the phase and clock before a branch name can squeeze them
    /// away. The full branch remains in the tooltip and VoiceOver summary.
    private func metadata(at referenceDate: Date) -> some View {
        // The model gives way first, then the branch, then the Agent's name.
        // A speed the user asked to see stays longest; the model and branch
        // are still in the tooltip.
        ViewThatFits(in: .horizontal) {
            if outputSpeed != nil {
                metadataLine(at: referenceDate, includesBranch: true, includesModel: true, includesSpeed: true)
                    .fixedSize(horizontal: true, vertical: false)
                metadataLine(at: referenceDate, includesBranch: true, includesSpeed: true)
                    .fixedSize(horizontal: true, vertical: false)
                metadataLine(at: referenceDate, includesBranch: false, includesSpeed: true)
                    .fixedSize(horizontal: true, vertical: false)
            }
            if model != nil {
                metadataLine(at: referenceDate, includesBranch: true, includesModel: true)
                    .fixedSize(horizontal: true, vertical: false)
            }
            metadataLine(at: referenceDate, includesBranch: true)
                .fixedSize(horizontal: true, vertical: false)
            metadataLine(at: referenceDate, includesBranch: false)
                .fixedSize(horizontal: true, vertical: false)
            HStack(spacing: 5) {
                Text(displayedPhase ?? agentDisplayName)
                    .foregroundStyle(displayedPhase != nil && task.isUserInterruption
                                     ? Palette.stateWaiting : Palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                timing(at: referenceDate)
            }
        }
        .font(Typo.islandMeta(textSize))
        .foregroundStyle(Palette.textSecondary)
    }

    private func metadataLine(at referenceDate: Date, includesBranch: Bool,
                              includesModel: Bool = false, includesSpeed: Bool = false) -> some View {
        HStack(spacing: 5) {
            Text(agentDisplayName)
            separator
            if includesModel, let model {
                Text(verbatim: model.displayText)
                    .foregroundStyle(Palette.textTertiary)
                separator
            }
            if includesSpeed, let outputSpeed {
                Text(verbatim: IslandOutputSpeed.text(outputSpeed, language: language))
                    .monospacedDigit()
                    .foregroundStyle(Palette.textTertiary)
                separator
            }
            if includesBranch, let branch = projectBranch {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 10, weight: .medium))
                        .accessibilityHidden(true)
                    Text(branch)
                }
                separator
            }
            if let phase = displayedPhase {
                // The user's own stop, in orange as Vibe Island words it.
                Text(phase)
                    .foregroundStyle(task.isUserInterruption ? Palette.stateWaiting : Palette.textSecondary)
                separator
            }
            timing(at: referenceDate)
        }
    }

    /// The tool call in flight while the session works: its third line, as
    /// Vibe Island's cards carry one.
    private var liveActivity: AgentToolActivity? {
        task.status == .running ? task.currentActivity : nil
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
                Text(verbatim: "· \(ToolActivityPresentation.detail(detail, language: language))")
                    .font(Typo.islandMeta(textSize))
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func timing(at referenceDate: Date) -> some View {
        Text(durationString(at: referenceDate))
            .font(Typo.islandMeta)
            .monospacedDigit()
            .fixedSize()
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
        branchCache.branch(forTaskURL: task.taskURL)
    }

    private var visibleTitle: String {
        namesProject
            ? TaskCardPresentation.sessionContext(for: task, language: language)
            : TaskCardPresentation.title(for: task, projectContextTitle: projectContextTitle, language: language)
    }

    private func accessibilitySummary(at referenceDate: Date) -> String {
        let visibleTitle = visibleTitle
        // A title that already names the project is not followed by it again.
        let accessibleTitle = visibleTitle == task.title || namesProject ? visibleTitle
            : [visibleTitle, task.title].joined(separator: L10n.string(", ", language: language))
        let details = [isUnread ? L10n.string("Unread", language: language) : nil,
                       liveActivity.map { ToolActivityPresentation.summary($0, language: language) },
                       model?.displayText,
                       outputSpeed.map { IslandOutputSpeed.spokenText($0, language: language) },
                       projectBranch, displayedPhase == statusLabel ? nil : displayedPhase]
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
           let response = CodexSessionMonitoringPresentation.responseStatus(task.status, phase: task.currentPhase, language: language) {
            return response
        }
        let key: String
        switch task.status {
        case .running:   key = "Running"
        case .waiting:   key = "Needs attention"
        case .completed: key = "Completed"
        case .failed:    key = "Failed"
        }
        return L10n.string(key, language: language)
    }

    private var displayedPhase: String? {
        CodexSessionMonitoringPresentation.displayPhase(for: task, language: language)
    }
}

enum TaskCardPresentation {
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
    /// The badge's edge, ring excluded.
    static let badgeSize: CGFloat = 14
    static let badgeRing: CGFloat = 1.5
    /// How far the badge hangs past the tile's corner.
    static let badgeOverhang: CGFloat = 3
    static let width = tileSize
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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    private var badge: some View {
        Image(systemName: symbolName)
            .font(.system(size: 7.5, weight: .black))
            .foregroundStyle(glyphColor)
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(
                .variableColor.iterative.dimInactiveLayers.nonReversing,
                options: .repeating,
                isActive: status == .running && isLive && !reduceMotion
            )
            .frame(
                width: TaskCardLeadingIdentityMetrics.badgeSize,
                height: TaskCardLeadingIdentityMetrics.badgeSize
            )
            .background(Circle().fill(badgeColor))
            .padding(TaskCardLeadingIdentityMetrics.badgeRing)
            .background(Circle().fill(ringColor))
            .animation(Motion.colorTransition, value: status)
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
        case .running:   return Palette.islandBadgeNeutral
        case .waiting:   return Palette.stateWaiting
        case .completed: return Palette.stateCompleted
        case .failed:    return Palette.stateFailed
        }
    }

    private var glyphColor: Color {
        status == .running || isInterruption ? Palette.textPrimary : Palette.notchBlack
    }
}

/// Row geometry shared by task rows, response receipts and the panel header
/// so their leading marks sit in one column.
enum TaskCardMetrics {
    static let horizontalPadding: CGFloat = 12
    static let minHeight: CGFloat = 52
    /// The green dot on a finished turn the user has not opened.
    static let unreadDotSize: CGFloat = 7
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
            .foregroundStyle(status == .running ? Palette.textSecondary : status.color)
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
