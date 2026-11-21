import AppKit
import SwiftUI
import IslandCore

/// A read-only view over persisted snapshots. It intentionally consumes
/// `storedTaskHistory`, never `tasks`, so opening the sheet cannot change the
/// island's attention queue or emit a notification.
struct TaskHistoryView: View {
    let store: TaskStore
    private let automaticallyRefresh: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.devIslandLanguage) private var language
    @State private var query = ""
    @State private var filter: TaskHistoryFilter = .all
    @State private var navigation = NativeAppHandoffState()
    @Bindable private var coordinator = IslandCoordinator.shared

    init(store: TaskStore, automaticallyRefresh: Bool = true) {
        self.store = store
        self.automaticallyRefresh = automaticallyRefresh
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            controls
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .controlBackgroundColor))
            Divider()
            footer
        }
        .frame(minWidth: 640, idealWidth: 680, minHeight: 500, idealHeight: 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .task {
            guard automaticallyRefresh else { return }
            await store.refreshStoredTaskHistory()
        }
        .onDisappear { invalidateNavigation() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L10n.string("Session History", language: language))
                .font(Typo.title)
            Text(L10n.string(
                "A private, read-only record stored on this Mac.",
                language: language
            ))
                .font(Typo.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 12)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var controls: some View {
        HStack(spacing: 12) {
            HistorySearchField(
                text: Binding(get: { query }, set: {
                    invalidateNavigation()
                    query = $0
                }),
                prompt: L10n.string("Search title or agent", language: language)
            )
            .frame(maxWidth: .infinity)

            Picker(L10n.string("Status", language: language), selection: Binding(get: { filter }, set: {
                invalidateNavigation()
                filter = $0
            })) {
                ForEach(TaskHistoryFilter.allCases) { value in
                    Text(value.label(language: language)).tag(value)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var content: some View {
        switch store.storedTaskHistoryStatus {
        case .loading:
            VStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(L10n.string("Loading local history…", language: language))
                    .font(Typo.callout)
                    .foregroundStyle(.secondary)
            }

        case .unavailable:
            ContentUnavailableView {
                Label(L10n.string("History is unavailable", language: language), systemImage: "exclamationmark.triangle")
            } description: {
                Text(L10n.string(
                    "Your live sessions are unaffected. Retry after the local database becomes available.",
                    language: language
                ))
            } actions: {
                Button(L10n.string("Retry", language: language)) {
                    Task { await store.refreshStoredTaskHistory() }
                }
            }

        case .available:
            if visibleTasks.isEmpty {
                ContentUnavailableView {
                    Label(emptyTitle, systemImage: store.storedTaskHistory.isEmpty ? "clock.arrow.circlepath" : "magnifyingglass")
                } description: {
                    Text(emptyDetail)
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(daySections, id: \.title) { section in
                            Section {
                                ForEach(Array(section.tasks.enumerated()), id: \.element.identity) { index, task in
                                    TaskHistoryRow(
                                        task: task,
                                        isLive: liveIdentities.contains(task.identity),
                                        onOpen: { openTask(task) }
                                    )
                                    if index < section.tasks.count - 1 {
                                        Divider().padding(.leading, 56)
                                    }
                                }
                            } header: {
                                HistoryDayHeader(title: section.title, count: section.tasks.count)
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text(historyCountCopy)
                .font(Typo.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                Task { await store.refreshStoredTaskHistory() }
            } label: {
                Label(L10n.string("Refresh", language: language), systemImage: "arrow.clockwise")
            }
            .disabled(store.storedTaskHistoryStatus == .loading)
            .accessibilityHint(
                L10n.string(
                    "Reloads private session history from this Mac",
                    language: language
                )
            )

            Button(L10n.string("Done", language: language)) {
                invalidateNavigation()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            .buttonStyle(.borderedProminent)
            .accessibilityLabel(L10n.string("Close session history", language: language))
        }
        .controlSize(.regular)
        .padding(.horizontal, 20)
        .frame(height: 52)
    }

    private var visibleTasks: [AgentTask] {
        TaskHistoryPresentation.filtered(
            store.storedTaskHistory,
            query: query,
            filter: filter
        )
    }

    private var daySections: [TaskHistoryPresentation.DaySection] {
        TaskHistoryPresentation.daySections(visibleTasks, relativeTo: .now, language: language)
    }

    private func openTask(_ task: AgentTask) {
        invalidateNavigation()
        CompletionReadMarks.shared.markRead(task.identity)
        guard let request = navigation.begin() else { return }
        let operation = Task { @MainActor in
            defer { coordinator.clearNavigationCancellation(owner: request.id) }
            guard navigation.isCurrent(request), !Task.isCancelled else {
                _ = navigation.finish(request)
                return
            }
            _ = await store.navigateToTaskAwaitingHandoff(task)
            _ = navigation.finish(request)
        }
        navigation.attach(operation, to: request)
        coordinator.setNavigationCancellation(owner: request.id) { operation.cancel() }
    }

    private func invalidateNavigation() {
        if let request = navigation.invalidatePresentation() {
            coordinator.clearNavigationCancellation(owner: request.id)
        }
    }

    private var liveIdentities: Set<TaskIdentity> {
        Set(store.tasks.compactMap { task in
            task.status == .running || task.status == .waiting ? task.identity : nil
        })
    }

    private var historyCountCopy: String {
        let total = store.storedTaskHistoryTotalCount
        let loaded = store.storedTaskHistory.count
        if total > loaded {
            return L10n.format(
                "Showing the %lld most recent of %lld",
                language: language,
                Int64(loaded),
                Int64(total)
            )
        }
        return L10n.format(
            total == 1 ? "%lld stored session" : "%lld stored sessions",
            language: language,
            Int64(total)
        )
    }

    private var emptyTitle: String {
        L10n.string(
            store.storedTaskHistory.isEmpty ? "No stored sessions yet" : "No matching sessions",
            language: language
        )
    }

    private var emptyDetail: String {
        L10n.string(
            store.storedTaskHistory.isEmpty
            ? "Completed and in-progress Agent snapshots will appear here without changing the live island."
            : "Try another search or status filter.",
            language: language
        )
    }
}

/// The system search field: its magnifier, clear button and Esc behavior
/// come from AppKit.
private struct HistorySearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.delegate = context.coordinator
        field.sendsSearchStringImmediately = true
        field.placeholderString = prompt
        field.stringValue = text
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        if field.stringValue != text { field.stringValue = text }
        field.placeholderString = prompt
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}

private struct HistoryDayHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(Typo.calloutStrong)
                .foregroundStyle(.secondary)
            Text(verbatim: "\(count)")
                .font(Typo.caption)
                .monospacedDigit()
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 5)
        .background(Color(nsColor: .controlBackgroundColor))
        .accessibilityAddTraits(.isHeader)
    }
}

private struct TaskHistoryRow: View {
    let task: AgentTask
    let isLive: Bool
    let onOpen: () -> Void

    @Environment(\.devIslandLanguage) private var language
    @State private var isHovering = false

    /// The whole row opens the session. VoiceOver hears the title as the
    /// label and source, status and age as the value, the same facts the
    /// row shows.
    var body: some View {
        Button(action: onOpen) { rowContent }
            .buttonStyle(HistoryRowButtonStyle(isHovering: isHovering))
            .onHover { isHovering = $0 }
            .accessibilityLabel(titleText)
            .accessibilityValue(accessibilityDetails)
            .accessibilityHint(
                L10n.string(
                    "Returns to the Agent or its host app",
                    language: language
                )
            )
    }

    private var titleText: String {
        task.title.isEmpty
            ? L10n.string("Untitled session", language: language)
            : task.title
    }

    private var statusText: String {
        TaskHistoryPresentation.statusLabel(for: task, isLive: isLive, language: language)
    }

    private var ageText: String {
        TaskHistoryPresentation.relativeAgeLabel(for: task.updatedAt, relativeTo: .now, language: language)
    }

    private var accessibilityDetails: String {
        [
            TaskHistoryPresentation.sourceName(task.source),
            statusText,
            ageText,
        ].joined(separator: L10n.string(", ", language: language))
    }

    private var rowContent: some View {
        HStack(spacing: 12) {
            AgentLogoBadge(
                source: task.source,
                size: 26,
                ink: Palette.Window.ink,
                badge: Palette.Window.canvasDeep
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(titleText)
                    .font(Typo.body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(verbatim: "\(TaskHistoryPresentation.sourceName(task.source)) · \(ageText)")
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 16)

            HistoryStatusLabel(status: task.status, isLive: isLive, text: statusText)

            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
                .opacity(isHovering ? 1 : 0)
                .frame(width: 10)
                .accessibilityHidden(true)
        }
        .padding(.leading, 18)
        .padding(.trailing, 16)
        .frame(minHeight: 46)
        .contentShape(Rectangle())
    }
}

/// The status column. Hue is kept for the states that ask something of the
/// user or report an outcome; a session that is live right now carries the
/// brand's phosphor dot.
private struct HistoryStatusLabel: View {
    let status: TaskStatus
    let isLive: Bool
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            if isLive {
                Circle()
                    .fill(Palette.Brand.phosphor)
                    .overlay { Circle().strokeBorder(Palette.Brand.ink.opacity(0.35), lineWidth: 0.5) }
                    .frame(width: 7, height: 7)
            } else {
                Image(systemName: TaskHistoryPresentation.statusSymbol(for: status))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(status.windowColor)
            }
            Text(text)
                .font(Typo.caption)
                .foregroundStyle(isLive ? .primary : .secondary)
                .lineLimit(1)
        }
        .accessibilityHidden(true)
    }
}

/// Hover and press washes for whole-row History buttons.
private struct HistoryRowButtonStyle: ButtonStyle {
    let isHovering: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Rectangle().fill(
                    configuration.isPressed
                        ? Palette.Window.pressed
                        : (isHovering ? Palette.Window.hover : .clear)
                )
            }
            .animation(
                Motion.respectingReducedMotion(reduceMotion, preferred: Motion.hoverHighlight),
                value: isHovering
            )
            .animation(Motion.press, value: configuration.isPressed)
    }
}
