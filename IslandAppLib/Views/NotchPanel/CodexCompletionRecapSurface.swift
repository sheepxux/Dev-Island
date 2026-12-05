import SwiftUI
import IslandCore

struct CodexCompletionRecapVisibilityKey: PreferenceKey {
    static var defaultValue: [CodexCompletionRecapIdentity: CGRect] = [:]
    static func reduce(value: inout [CodexCompletionRecapIdentity: CGRect],
                       nextValue: () -> [CodexCompletionRecapIdentity: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

private struct CodexRecapContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Optional, temporary reading surface. Expanding is always a user action;
/// neither mounting this view nor rendering its Markdown opens a URL.
struct CodexCompletionRecapSurface: View {
    let task: AgentTask
    let recap: CodexCompletionRecap
    var isLive = true
    var viewport: AnyHashable? = nil
    let onOpen: () -> Void
    /// Synthetic hidden-host input only. Production uses the current clock
    /// and begins collapsed with no pre-rendered document.
    var referenceDate: Date? = nil
    @State private var rendering = CodexCompletionRecapRenderingState()
    @State private var expiryClock = Date.now
    @State private var contentHeight: CGFloat = 0
    @Environment(\.devIslandLanguage) private var language
    @Environment(\.islandExpandedTextSize) private var textSize
    @Environment(\.islandCompletionCardHeight) private var heightSetting
    @Environment(\.islandPanelListMaxHeight) private var listMaxHeight

    init(task: AgentTask, recap: CodexCompletionRecap, isLive: Bool = true,
         viewport: AnyHashable? = nil, onOpen: @escaping () -> Void,
         referenceDate: Date? = nil, initialDocument: PlanMarkdownDocument? = nil) {
        self.task = task
        self.recap = recap
        self.isLive = isLive
        self.viewport = viewport
        self.onOpen = onOpen
        self.referenceDate = referenceDate
        if let initialDocument, let identity = CodexCompletionRecapPresentation.identity(
            task: task, recap: recap, now: referenceDate ?? .now) {
            var initial = CodexCompletionRecapRenderingState()
            initial.toggle(identity)
            if let operation = initial.begin(identity) {
                initial.accept(initialDocument, identity: identity, operationID: operation)
            }
            _rendering = State(initialValue: initial)
        }
    }

    private var identity: CodexCompletionRecapIdentity? {
        CodexCompletionRecapPresentation.identity(task: task, recap: recap,
            now: referenceDate ?? max(expiryClock, .now))
    }

    private var isExpanded: Bool { identity != nil && rendering.identity == identity && rendering.isExpanded }
    private var renderIdentity: CodexCompletionRecapIdentity? { isLive && isExpanded ? identity : nil }

    var body: some View {
        Group {
            if let identity {
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        guard isLive, self.identity == identity else { return }
                        rendering.toggle(identity)
                        contentHeight = 0
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 7) {
                                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 9, weight: .semibold))
                                    .frame(width: 12)
                                    .accessibilityHidden(true)
                                Text(L10n.string("Final reply", language: language))
                                Spacer(minLength: 4)
                            }
                            if !isExpanded {
                                Text(verbatim: CodexCompletionRecapPresentation.preview(recap))
                                    .font(Typo.islandBody(textSize))
                                    .foregroundStyle(Palette.textSecondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .padding(.leading, 19)
                            }
                        }
                        .font(Typo.islandMeta(textSize))
                        .foregroundStyle(Palette.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, isExpanded ? 0 : 6)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityValue(L10n.string(isExpanded ? "Expanded" : "Collapsed", language: language))

                    if isExpanded {
                        ScrollView(.vertical, showsIndicators: true) {
                            VStack(alignment: .leading, spacing: 10) {
                                if let document = rendering.document {
                                    if document.isComplete {
                                        PlanMarkdownView(document: document, showsCodeScrollIndicators: true)
                                    }
                                    if recap.isTruncated || !document.isComplete {
                                        Text(L10n.string("Preview shortened. Open Codex for the full reply.", language: language))
                                            .font(Typo.islandMeta(textSize))
                                            .foregroundStyle(Palette.textSecondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .textSelection(.enabled)
                                    }
                                } else {
                                    Text(L10n.string("Preparing reply…", language: language))
                                        .font(Typo.islandMeta(textSize))
                                        .foregroundStyle(Palette.textSecondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background {
                                GeometryReader { geometry in
                                    Color.clear.preference(key: CodexRecapContentHeightKey.self,
                                                           value: geometry.size.height)
                                }
                            }
                        }
                        .frame(height: IslandCompletionCardHeight.readerHeight(
                            content: contentHeight, setting: heightSetting, listHeight: listMaxHeight))
                        .onPreferenceChange(CodexRecapContentHeightKey.self) { height in
                            if abs(contentHeight - height) > 0.5 { contentHeight = height }
                        }
                        .environment(\.openURL, OpenURLAction { _ in .discarded })

                        Button {
                            guard isLive, self.identity == identity else { return }
                            onOpen()
                        } label: {
                            HStack {
                                Text(L10n.string("Open full reply in Codex", language: language))
                                Spacer(minLength: 4)
                                Image(systemName: "arrow.up.right").accessibilityHidden(true)
                            }
                            .font(Typo.islandMeta(textSize))
                            .foregroundStyle(Palette.textPrimary)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableButtonStyle())
                    }
                }
                .padding(.leading, TaskCardLeadingIdentityMetrics.width + TaskCardLeadingIdentityMetrics.gap)
                .padding(.horizontal, TaskCardMetrics.horizontalPadding)
                .padding(.bottom, 5)
                .background {
                    if isLive, isExpanded, let viewport {
                        GeometryReader { geometry in
                            Color.clear.preference(key: CodexCompletionRecapVisibilityKey.self,
                                value: [identity: geometry.frame(in: .named(viewport))])
                        }
                    }
                }
            }
        }
        .onChange(of: identity, initial: true) { _, value in
            // A hidden-host fixture may start with this exact document. Its
            // first geometry preference can arrive before initial onChange;
            // zeroing an already-reconciled height then loses that measurement
            // because unchanged content need not emit another preference.
            guard rendering.identity != value else { return }
            rendering.reconcile(value)
            contentHeight = 0
        }
        .onChange(of: isLive) { _, live in
            if !live { rendering.invalidate(); contentHeight = 0 }
        }
        .onDisappear { rendering.invalidate() }
        .task(id: renderIdentity) {
            guard let identity = renderIdentity, let operation = rendering.begin(identity) else { return }
            let document = await CodexCompletionRecapPresentation.render(recap.markdown)
            guard !Task.isCancelled, isLive, self.identity == identity else { return }
            rendering.accept(document, identity: identity, operationID: operation)
        }
        .task(id: isLive ? identity : nil) {
            guard isLive, referenceDate == nil, identity != nil else { return }
            let delay = max(0, recap.expiresAt.timeIntervalSinceNow)
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard !Task.isCancelled else { return }
            expiryClock = .now
            rendering.invalidate()
        }
    }
}
