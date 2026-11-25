import SwiftUI
import IslandCore

private struct TaskChecklistHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Literal, read-only steps. Expanding never sends an action to Codex, and a
/// completed response never changes an unfinished step into a checkmark.
struct TaskChecklistView: View {
    let task: AgentTask
    let checklist: CodexTaskChecklist
    var isLive = true
    @State private var isExpanded = false
    @State private var contentHeight: CGFloat = 0
    @Environment(\.devIslandLanguage) private var language
    @Environment(\.islandExpandedTextSize) private var textSize

    init(task: AgentTask, checklist: CodexTaskChecklist, isLive: Bool = true,
         initiallyExpanded: Bool = false) {
        self.task = task
        self.checklist = checklist
        self.isLive = isLive
        // Deterministic hidden-host fixture input; production begins collapsed.
        _isExpanded = State(initialValue: initiallyExpanded && isLive)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                guard isLive else { return }
                isExpanded.toggle()
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 7) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .frame(width: 12)
                            .accessibilityHidden(true)
                        Text(L10n.string("Task checklist", language: language))
                        Spacer(minLength: 6)
                        Text(TaskChecklistPresentation.progress(checklist, language: language))
                            .monospacedDigit()
                            .fixedSize()
                    }
                    .font(Typo.islandMeta(textSize))
                    if !isExpanded, let preview = TaskChecklistPresentation.preview(checklist) {
                        Text(verbatim: preview)
                            .font(Typo.islandBody(textSize))
                            .lineLimit(1)
                            .padding(.leading, 19)
                    }
                }
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityValue(L10n.string(isExpanded ? "Expanded" : "Collapsed", language: language))

            if isExpanded {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(checklist.steps.indices, id: \.self) { index in
                            stepRow(checklist.steps[index], index: index)
                        }
                        if checklist.isTruncated {
                            Text(L10n.string("Checklist text shortened", language: language))
                                .font(Typo.islandMeta(textSize))
                                .foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        GeometryReader { geometry in
                            Color.clear.preference(key: TaskChecklistHeightKey.self, value: geometry.size.height)
                        }
                    }
                }
                .frame(height: min(220, max(36, contentHeight)))
                .onPreferenceChange(TaskChecklistHeightKey.self) { height in
                    if abs(contentHeight - height) > 0.5 { contentHeight = height }
                }
            }
        }
        .padding(.leading, TaskCardLeadingIdentityMetrics.width + TaskCardLeadingIdentityMetrics.gap)
        .padding(.horizontal, TaskCardMetrics.horizontalPadding)
        .padding(.bottom, 5)
        .onChange(of: checklist.turnID) { _, _ in isExpanded = false; contentHeight = 0 }
        .onChange(of: isLive) { _, live in if !live { isExpanded = false; contentHeight = 0 } }
        .onDisappear { isExpanded = false; contentHeight = 0 }
    }

    private func stepRow(_ step: CodexTaskChecklist.Step, index: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: stepSymbol(step.status))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(stepColor(step.status))
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
            Text(verbatim: TaskChecklistPresentation.displayText(step))
                .font(Typo.islandBody(textSize))
                .foregroundStyle(step.status == .inProgress ? Palette.textPrimary : Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.format("Step %d, %@, %@", language: language,
            index + 1, TaskChecklistPresentation.status(step.status, language: language),
            TaskChecklistPresentation.displayText(step)))
    }

    private func stepColor(_ status: CodexTaskChecklist.Status) -> Color {
        switch status {
        case .pending: return Palette.stateIdle
        case .inProgress: return Palette.stateRunning
        case .completed: return Palette.stateCompleted
        }
    }

    /// Reminders' vocabulary: an empty circle to do, a filled dot in hand,
    /// a checkmark done.
    private func stepSymbol(_ status: CodexTaskChecklist.Status) -> String {
        switch status {
        case .pending: return "circle"
        case .inProgress: return "smallcircle.filled.circle"
        case .completed: return "checkmark.circle.fill"
        }
    }
}
