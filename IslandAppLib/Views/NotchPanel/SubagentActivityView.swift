import SwiftUI
import IslandCore

/// A compact read-only disclosure. It does not send decisions or pretend an
/// application deep link can select a transient subagent conversation.
struct SubagentActivityView: View {
    let children: [TaskFamilyPresentation.Child]
    var isLive = true
    @State private var isExpanded = false
    @Environment(\.devIslandLanguage) private var language
    @Environment(\.islandExpandedTextSize) private var textSize

    init(children: [TaskFamilyPresentation.Child], isLive: Bool = true, initiallyExpanded: Bool = false) {
        self.children = children
        self.isLive = isLive
        _isExpanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { isExpanded.toggle() } label: {
                HStack(spacing: 7) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 12)
                        .accessibilityHidden(true)
                    Text(L10n.format("%lld subagents", language: language, Int64(children.count)))
                    Spacer(minLength: 4)
                    let running = children.filter { $0.task.status == .running }.count
                    if running > 0 {
                        Text(L10n.format("%lld running", language: language, Int64(running)))
                            .monospacedDigit()
                    }
                }
                .font(Typo.islandMeta(textSize))
                .foregroundStyle(Palette.textSecondary)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityValue(L10n.string(isExpanded ? "Expanded" : "Collapsed", language: language))
            if isExpanded {
                ForEach(children) { child in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        TaskStatusGlyph(status: child.task.status, size: 10, isLive: isLive)
                            .accessibilityHidden(true)
                        Text(TaskFamilyPresentation.title(for: child.task, language: language))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Text(TaskFamilyPresentation.status(for: child.task, language: language))
                            .foregroundStyle(Palette.textTertiary)
                            .fixedSize()
                    }
                    .font(Typo.islandMeta(textSize))
                    .foregroundStyle(Palette.textSecondary)
                    .padding(.leading, 15 + CGFloat(min(child.depth - 1, 3)) * 10)
                    .padding(.trailing, 10)
                    .padding(.vertical, 3)
                    .frame(minHeight: 26)
                    .help(TaskFamilyPresentation.title(for: child.task, language: language))
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(.leading, TaskCardLeadingIdentityMetrics.width + TaskCardLeadingIdentityMetrics.gap)
        .padding(.horizontal, TaskCardMetrics.horizontalPadding)
        .padding(.bottom, 5)
    }

}
