import AppKit
import SwiftUI
import XCTest
@testable import IslandAppLib
import IslandCore

/// Opt-in visual evidence for the fixed-size Welcome Tour.
///
/// Normal test runs stay side-effect free. Set
/// `DEV_ISLAND_VISUAL_SNAPSHOT_DIR` to an existing or creatable directory
/// when a design pass needs exact before/after PNGs, including on a locked
/// QA machine where interactive window capture is unavailable.
@MainActor
final class VisualSnapshotTests: XCTestCase {
    func testCapturePreviewConnectorSetup() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()
        let descriptors = try ["hermes", "openclaw"].map {
            try XCTUnwrap(LocalAgentRegistry.descriptor(for: $0))
        }
        for (language, filename) in [
            (DevIslandLanguage.english, "80-preview-connector-setup-en.png"),
            (.simplifiedChinese, "81-preview-connector-setup-zh-hans.png"),
        ] {
            let rows = VStack(spacing: 18) {
                ForEach(descriptors, id: \.source) { descriptor in
                    SettingsView.previewConnectionRow(descriptor: descriptor, state: .configured)
                        .windowSurface(radius: Palette.Window.Radius.group, tone: .raised)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(WindowCanvas())
            .preferredColorScheme(.light)
            try render(
                rows,
                language: language,
                size: NSSize(width: 620, height: 580),
                to: outputDirectory.appendingPathComponent(filename)
            )
        }
    }

    func testCaptureAgentBrandBadges() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let gallery = HStack(spacing: 14) {
            ForEach(LocalAgentRegistry.all, id: \.source) { descriptor in
                VStack(spacing: 8) {
                    AgentLogoBadge(
                        source: descriptor.source,
                        size: 36,
                        ink: Palette.textPrimary.opacity(0.9),
                        badge: Color.white.opacity(0.055)
                    )
                    Text(descriptor.displayName)
                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Palette.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .frame(height: 23, alignment: .top)
                }
                .frame(width: 78)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.islandWell)
        .preferredColorScheme(.dark)

        try render(
            gallery,
            size: NSSize(width: CGFloat(LocalAgentRegistry.all.count) * 92 + 34, height: 122),
            to: outputDirectory.appendingPathComponent("61-agent-brand-badges.png")
        )
    }

    func testCaptureTaskCardLeadingIdentity() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let now = Date(timeIntervalSince1970: 1_788_060_000)
        let statuses: [TaskStatus] = [.running, .waiting, .completed, .failed]
        let rows = VStack(spacing: 4) {
            ForEach(Array(LocalAgentRegistry.all.enumerated()), id: \.element.source) {
                index, descriptor in
                TaskCard(
                    task: AgentTask(
                        id: "brand-row-\(descriptor.source)",
                        source: descriptor.source,
                        title: "\(descriptor.displayName) session",
                        status: statuses[index % statuses.count],
                        currentPhase: "Checking visual identity",
                        createdAt: now.addingTimeInterval(-180),
                        updatedAt: now.addingTimeInterval(-30),
                        taskURL: "file:///tmp/brand-row"
                    ),
                    now: now,
                    isLive: false,
                    onTap: {}
                )
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.notchBlack)
        .preferredColorScheme(.dark)

        try render(
            rows,
            size: NSSize(width: 430, height: CGFloat(LocalAgentRegistry.all.count) * (TaskCardMetrics.minHeight + 4) + 20),
            to: outputDirectory.appendingPathComponent(
                "62-task-card-leading-identity.png"
            )
        )
    }

    func testCaptureTaskCardModelAndOutputSpeed() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let now = Date(timeIntervalSince1970: 1_788_060_000)
        let task = AgentTask(id: "speed-row", source: "codex", title: "Tidy the release notes",
            status: .running, currentPhase: "Running tests", createdAt: now.addingTimeInterval(-180),
            updatedAt: now.addingTimeInterval(-30), taskURL: "")
        let model = AgentModelLabel(model: "gpt-6.2-astra", effort: "ultra")
        func rows(width: CGFloat) -> some View {
            VStack(spacing: 4) {
                TaskCard(task: task, now: now, isLive: false, model: model,
                         outputSpeed: AgentOutputSpeed(outputTokens: 2_436, seconds: 101), onTap: {})
                TaskCard(task: task, now: now, isLive: false, model: model,
                         outputSpeed: AgentOutputSpeed(outputTokens: 74, seconds: 10), onTap: {})
                TaskCard(task: task, now: now, isLive: false, model: model, onTap: {})
            }
            .frame(width: width)
        }
        let content = VStack(alignment: .leading, spacing: 12) {
            rows(width: 600)
            rows(width: 406)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.notchBlack)
        .preferredColorScheme(.dark)

        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            try render(content, language: language, size: NSSize(width: 624, height: 6 * (TaskCardMetrics.minHeight + 4) + 48),
                to: outputDirectory.appendingPathComponent("63-task-card-model-speed-\(language.rawValue).png"))
        }
    }

    func testCaptureTaskCardRestStates() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let now = Date(timeIntervalSince1970: 1_788_060_000)
        func task(_ id: String, _ title: String, _ status: TaskStatus, _ phase: String?) -> AgentTask {
            AgentTask(id: id, source: "codex", title: title, status: status, currentPhase: phase,
                      createdAt: now.addingTimeInterval(-600), updatedAt: now.addingTimeInterval(-40), taskURL: "")
        }
        let finished = task("done", "Tidy the release notes", .completed, CodexSessionPhase.responseFinished)
        let stopped = task("stopped", "Rename the build flags", .failed, CodexSessionPhase.interrupted)
        let broken = task("broken", "Migrate the cache", .failed, CodexSessionPhase.responseFailed)
        let content = VStack(spacing: 4) {
            TaskCard(task: finished, now: now, isLive: false, isUnread: true, onTap: {})
            TaskCard(task: finished, now: now, isLive: false, onTap: {})
            TaskCard(task: stopped, now: now, isLive: false, onTap: {})
            TaskCard(task: broken, now: now, isLive: false, onTap: {})
        }
        .frame(width: 420)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.notchBlack)
        .preferredColorScheme(.dark)

        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            try render(content, language: language, size: NSSize(width: 444, height: 4 * (TaskCardMetrics.minHeight + 4) + 24),
                to: outputDirectory.appendingPathComponent("66-task-card-rest-\(language.rawValue).png"))
        }
    }

    func testCaptureTaskCardLiveLine() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let now = Date(timeIntervalSince1970: 1_788_060_000)
        func task(_ id: String, _ source: String, _ title: String, _ activity: AgentToolActivity?) -> AgentTask {
            var task = AgentTask(id: id, source: source, title: title, status: .running, currentPhase: nil,
                                 createdAt: now.addingTimeInterval(-300), updatedAt: now, taskURL: "")
            task.currentActivity = activity
            return task
        }
        let rows = [
            task("read", "claude-code", "Tidy the release notes",
                 AgentToolActivity(tool: "Read", subject: "IslandAppLib/Views/NotchPanel/TaskCard.swift",
                                   detail: "741 lines", stage: .finished)),
            task("bash", "codex", "Rename the build flags",
                 AgentToolActivity(tool: "Bash", subject: "swift test --filter AttentionFocusTests", stage: .started)),
            task("mcp", "claude-code", "Check the panel on screen",
                 AgentToolActivity(tool: "computer-use: computer_batch", subject: "screenshot", stage: .started)),
            task("thinking", "codex", "Plan the next stage", nil),
        ]
        let content = VStack(spacing: 4) {
            ForEach(rows, id: \.id) { row in
                TaskCard(task: row, now: now, isLive: false, onTap: {})
            }
        }
        .frame(width: 420)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.notchBlack)
        .preferredColorScheme(.dark)

        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            try render(content, language: language, size: NSSize(width: 444, height: 4 * (TaskCardMetrics.minHeight + 22) + 24),
                to: outputDirectory.appendingPathComponent("68-task-card-live-line-\(language.rawValue).png"))
        }
    }

    /// The session card as Vibe Island lays it out: "project · title" in
    /// bold, "You: …" under it, the step or the phase on the third line,
    /// and the Agent's label with the time capsule at the right.
    func testCaptureTaskCardVibeLayout() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let now = Date(timeIntervalSince1970: 1_788_060_000)
        func task(_ id: String, _ source: String, status: TaskStatus = .running, phase: String? = nil,
                  title: String?, prompt: String?, activity: AgentToolActivity? = nil,
                  age: TimeInterval = 40) -> AgentTask {
            var task = AgentTask(id: id, source: source, title: "Dev-Island", status: status, currentPhase: phase,
                                 createdAt: now.addingTimeInterval(-age), updatedAt: now, taskURL: "")
            task.sessionTitle = title.flatMap { AgentSessionTitle(prompt: $0) }
            task.latestPrompt = prompt
            task.currentActivity = activity
            return task
        }
        let rows: [(AgentTask, Bool)] = [
            (task("a", "codex", title: "Fix the session card", prompt: "Now move the time capsule to the right",
                  activity: AgentToolActivity(tool: "Bash", subject: "swift test --filter TaskCardPresentationTests",
                                              stage: .started)), false),
            (task("b", "claude-code", title: "Tidy the release notes", prompt: "Shorten the second paragraph",
                  activity: AgentToolActivity(tool: "Edit", subject: "CHANGELOG.md", detail: "+3 −1", stage: .finished),
                  age: 5 * 60), false),
            (task("c", "codex", status: .completed, phase: CodexSessionPhase.responseFinished,
                  title: "Rename the build flags", prompt: "Use the new names everywhere", age: 3 * 3_600), true),
            (task("d", "claude-code", title: nil, prompt: nil, age: 2 * 86_400), false),
        ]
        let content = VStack(spacing: 4) {
            ForEach(rows, id: \.0.id) { row in
                TaskCard(task: row.0, now: now, isLive: false, namesProject: true, isUnread: row.1, onTap: {})
            }
        }
        .frame(width: 420)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.notchBlack)
        .preferredColorScheme(.dark)

        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            try render(content, language: language, size: NSSize(width: 444, height: 4 * (TaskCardMetrics.minHeight + 26) + 24),
                to: outputDirectory.appendingPathComponent("70-task-card-vibe-layout-\(language.rawValue).png"))
        }
    }

    /// Codex's steps as its session log names them: each kind of step on a
    /// running card's live line, a failed command's result in the island's
    /// language.
    func testCaptureCodexLiveSteps() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let now = Date(timeIntervalSince1970: 1_788_060_000)
        func task(_ id: String, _ title: String, _ activity: AgentToolActivity?) -> AgentTask {
            var task = AgentTask(id: id, source: "codex", title: title, status: .running, currentPhase: nil,
                                 createdAt: now.addingTimeInterval(-300), updatedAt: now, taskURL: "")
            task.currentActivity = activity
            return task
        }
        let rows = [
            task("read", "Tidy the release notes",
                 AgentToolActivity(tool: "Read", subject: "TaskCard.swift", stage: .finished)),
            task("search", "Find the live line",
                 AgentToolActivity(tool: "Search", subject: "currentActivity", stage: .finished)),
            task("edit", "Rename the build flags",
                 AgentToolActivity(tool: "Edit", subject: "Package.swift", detail: "+2 −1", stage: .finished)),
            task("bash", "Run the card tests",
                 AgentToolActivity(tool: "Bash", subject: "swift test --filter TaskCardTests",
                                   detail: "failed", stage: .finished)),
            task("mcp", "Check the panel on screen",
                 AgentToolActivity(tool: "computer-use: computer_batch", stage: .finished)),
        ]
        let content = VStack(spacing: 4) {
            ForEach(rows, id: \.id) { row in
                TaskCard(task: row, now: now, isLive: false, onTap: {})
            }
        }
        .frame(width: 420)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.notchBlack)
        .preferredColorScheme(.dark)

        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            try render(content, language: language, size: NSSize(width: 444, height: 5 * (TaskCardMetrics.minHeight + 22) + 24),
                to: outputDirectory.appendingPathComponent("69-codex-live-steps-\(language.rawValue).png"))
        }
    }

    func testCaptureCompactIslandVibeLayout() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let plain = NotchMetrics.Layout(hasNotch: false, barHeight: 24, notchHeight: 0, menuBarHeight: 24,
                                        notchWidth: NotchMetrics.defaultNotchWidth, topMargin: 0)
        let notched = NotchMetrics.Layout(hasNotch: true, barHeight: 32, notchHeight: 32, menuBarHeight: 32,
                                          notchWidth: NotchMetrics.defaultNotchWidth, topMargin: 0)
        struct Case { let name: String; let state: BarState; let summary: TaskStatusSummary; let attention: Int; let glow: IslandEdgeGlow?; var status = "Compacting"; var source: String? = "codex"; var toolCall = false; var mark: ResultMark? = nil }
        let cases = [
            Case(name: "running", state: .running, summary: .init(running: 9), attention: 0, glow: nil),
            // Beside a notch the Agent's icon and name; without one, the
            // light with its "?" and the command to approve in the centre.
            Case(name: "waiting", state: .waiting, summary: .init(running: 8, waiting: 1), attention: 1,
                 glow: .init(color: Palette.stateWaiting, strength: 1), status: "Bash: npm run build", toolCall: true),
            Case(name: "tool-call", state: .running, summary: .init(running: 3), attention: 0, glow: nil,
                 status: "Bash npm run build -- --verbose", toolCall: true),
            Case(name: "waiting-unnamed", state: .waiting, summary: .init(running: 8, waiting: 1), attention: 1,
                 glow: .init(color: Palette.stateWaiting, strength: 1), status: "Bash: echo h", source: nil),
            Case(name: "completed-flash", state: .completed, summary: .init(running: 8, completed: 1), attention: 0,
                 glow: .init(color: Palette.stateCompleted, strength: 1), status: "Done"),
            Case(name: "completed-rest", state: .completed, summary: .init(completed: 2), attention: 0,
                 glow: nil, status: "Done"),
            Case(name: "failed-flash", state: .failed, summary: .init(running: 8, failed: 1), attention: 0,
                 glow: .init(color: Palette.stateFailed, strength: 1), status: "Failed"),
            // A minute on, the failure no longer leads: live work is back,
            // and a red dot before the count keeps the failure in sight.
            Case(name: "failed-yielded", state: .running, summary: .init(running: 8, failed: 1), attention: 0,
                 glow: nil, status: "Bash swift test", toolCall: true, mark: .failed),
            Case(name: "unread-finish", state: .running, summary: .init(running: 2, completed: 1), attention: 0,
                 glow: nil, status: "Working", mark: .completed),
        ]
        for layout in [plain, notched] {
            let rows = VStack(alignment: .center, spacing: 26) {
                ForEach(cases, id: \.name) { item in
                    let source = item.source
                    let identity = NotchBarView.showsAgentIdentity(state: item.state, attentionCount: item.attention,
                                                                   source: source, hasNotch: layout.hasNotch)
                    let status: String? = identity || layout.hasNotch ? nil : item.status
                    let width = IslandBarMetrics.width(
                        leading: IslandBarMetrics.leadingWidth(showsIdentity: identity, source: source, state: item.state),
                        center: IslandBarMetrics.centerWidth(status, reservesToolCallWidth: item.toolCall),
                        trailing: IslandBarMetrics.trailingWidth(total: item.summary.total,
                            showsBell: NotchBarView.showsBell(state: item.state),
                            showsResultDot: NotchBarView.shownResultMark(item.mark, state: item.state) != nil),
                        for: layout)
                    let radius = layout.hasNotch ? NotchMetrics.cornerRadius : NotchMetrics.syntheticCornerRadius
                    let outline = IslandOutline(width: width, height: layout.barHeight, cornerRadius: radius)
                    IslandMorphSurface(surface: outline, compact: outline, progress: 0, showsBar: true, edgeGlow: item.glow) {
                        Color.clear
                    } bar: {
                        NotchBarView(state: item.state, summary: item.summary, attentionCount: item.attention,
                                     source: source, layout: layout, drawsBackdrop: false, bandWidth: width,
                                     liveIsAnimated: false, centerStatus: status, resultMark: item.mark)
                    }
                    .frame(width: 520, height: layout.barHeight, alignment: .top)
                }
            }
            .padding(.vertical, 20)
            .frame(width: 520, height: CGFloat(cases.count) * (layout.barHeight + 26) + 40, alignment: .top)
            .background(LinearGradient(colors: [Color(red: 0.82, green: 0.86, blue: 0.80), Color(red: 0.62, green: 0.74, blue: 0.86)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
            .preferredColorScheme(.dark)
            try render(rows, size: NSSize(width: 520, height: CGFloat(cases.count) * (layout.barHeight + 26) + 40),
                       to: outputDirectory.appendingPathComponent("64-compact-vibe-\(layout.hasNotch ? "notched" : "plain").png"))
        }
    }

    func testCaptureWelcomeTour() throws {
        guard let outputPath = ProcessInfo.processInfo.environment[
            "DEV_ISLAND_VISUAL_SNAPSHOT_DIR"
        ], !outputPath.isEmpty else {
            return
        }

        configureApplicationIconForPackageTests()

        let outputDirectory = URL(fileURLWithPath: outputPath, isDirectory: true)
        try FileManager.default.createDirectory(
            at: outputDirectory,
            withIntermediateDirectories: true
        )
        let hookSnapshot = LocalAgentHookDiagnostics.snapshot()

        for (index, step) in OnboardingView.Step.allCases.enumerated() {
            let view = OnboardingView(
                step: step,
                onFinish: { _ in },
                initialHookSnapshot: hookSnapshot,
                liveSignalStore: TaskStore.presentationFixture()
            )

            let destination = outputDirectory.appendingPathComponent(
                String(format: "%02d-welcome-step.png", index + 1)
            )
            try render(
                view,
                size: NSSize(
                    width: OnboardingMetrics.width,
                    height: OnboardingMetrics.height
                ),
                to: destination
            )
        }

        // The tour's example request, rendered by the real panel the way the
        // island shows it (the tour never draws a lookalike).
        let demo = WelcomeDemoContent.demo(beat: .askingPermission, language: .english)
        let demoLayout = NotchMetrics.Layout(
            hasNotch: false,
            barHeight: 28,
            notchHeight: 0,
            menuBarHeight: 28,
            notchWidth: NotchMetrics.defaultNotchWidth,
            topMargin: 0
        )
        let demoPanel = NotchPanelView(
            tasks: TaskPresentationPolicy.ordered(demo.tasks),
            manusConnectionStatus: .disconnected,
            localAgentStatus: .listening,
            apiKeyStatus: .notConfigured,
            layout: demoLayout,
            highlightedTask: IslandTutorialDemo.primaryIdentity,
            pendingActionRequests: demo.requests,
            onTaskTap: { _ in },
            onSettingsTap: {},
            onConnectTap: {},
            isLive: false
        )
        .padding(22)
        .background(Color(white: 0.16))
        .preferredColorScheme(.dark)
        try render(
            demoPanel,
            size: NSSize(width: 520, height: 420),
            to: outputDirectory.appendingPathComponent("05-welcome-example-request.png")
        )
    }

    func testCaptureSimplifiedChineseCoreExperience() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let hookSnapshot = LocalAgentHookDiagnostics.snapshot()
        for (index, step) in OnboardingView.Step.allCases.enumerated() {
            let view = OnboardingView(
                step: step,
                onFinish: { _ in },
                initialHookSnapshot: hookSnapshot,
                liveSignalStore: TaskStore.presentationFixture()
            )
            try render(
                view,
                language: .simplifiedChinese,
                size: NSSize(
                    width: OnboardingMetrics.width,
                    height: OnboardingMetrics.height
                ),
                to: outputDirectory.appendingPathComponent(
                    String(format: "40-zh-hans-welcome-step-%02d.png", index + 1)
                )
            )
        }

        let layout = NotchMetrics.Layout(
            hasNotch: false,
            barHeight: 28,
            notchHeight: 0,
            menuBarHeight: 28,
            notchWidth: NotchMetrics.defaultNotchWidth,
            topMargin: 0
        )
        let compact = NotchBarView(
            state: .waiting,
            summary: .init(running: 19, waiting: 1),
            title: "需要批准部署权限",
            layout: layout
        )
        .padding(.horizontal, 30)
        .padding(.vertical, 22)
        .background(Color(white: 0.16))
        .preferredColorScheme(.dark)
        try render(
            compact,
            language: .simplifiedChinese,
            size: NSSize(width: 276, height: 72),
            to: outputDirectory.appendingPathComponent("43-zh-hans-island-waiting-20.png")
        )

        let settings = SettingsView(
            previewStore: TaskStore.presentationFixture()
        )
        try render(
            settings,
            language: .simplifiedChinese,
            size: NSSize(width: 720, height: 520),
            to: outputDirectory.appendingPathComponent("44-zh-hans-settings-agents.png")
        )

        let generalSettings = SettingsView(
            previewStore: TaskStore.presentationFixture(),
            initialPane: .general
        )
        try render(
            generalSettings,
            language: .simplifiedChinese,
            size: NSSize(width: 720, height: 520),
            to: outputDirectory.appendingPathComponent("45-zh-hans-settings-general.png")
        )

        let now = Date.now
        let runningHistory = AgentTask(
            id: "zh-running-history",
            source: "codex",
            title: "优化会话历史的视觉层级",
            status: .running,
            currentPhase: "正在检查状态语义",
            createdAt: now.addingTimeInterval(-190),
            updatedAt: now.addingTimeInterval(-12),
            taskURL: "file:///tmp/zh-running-history"
        )
        let history = [
            runningHistory,
            AgentTask(
                id: "zh-waiting-history",
                source: "claude-code",
                title: "批准生产签名命令",
                status: .waiting,
                currentPhase: "正在等待批准",
                createdAt: now.addingTimeInterval(-420),
                updatedAt: now.addingTimeInterval(-65),
                taskURL: "file:///tmp/zh-waiting-history"
            ),
            AgentTask(
                id: "zh-completed-history",
                source: "gemini-cli",
                title: "验证发布资源",
                status: .completed,
                currentPhase: "已完成",
                createdAt: now.addingTimeInterval(-980),
                updatedAt: now.addingTimeInterval(-310),
                taskURL: "file:///tmp/zh-completed-history"
            ),
            AgentTask(
                id: "zh-failed-history",
                source: "qwen-code",
                title: "运行连接器兼容性检查",
                status: .failed,
                currentPhase: "命令失败",
                createdAt: now.addingTimeInterval(-1_500),
                updatedAt: now.addingTimeInterval(-820),
                taskURL: "file:///tmp/zh-failed-history"
            ),
        ]
        let historyStore = TaskStore.presentationFixture(
            tasks: [runningHistory],
            storedTaskHistory: history
        )
        try render(
            TaskHistoryView(store: historyStore, automaticallyRefresh: false),
            language: .simplifiedChinese,
            size: NSSize(width: 680, height: 560),
            to: outputDirectory.appendingPathComponent("46-zh-hans-session-history.png")
        )

        let approvalTask = AgentTask(
            id: "zh-permission-session",
            source: "codex",
            title: "准备签名发布版本",
            status: .waiting,
            currentPhase: "正在等待批准",
            createdAt: now.addingTimeInterval(-38),
            updatedAt: now,
            taskURL: "file:///tmp/zh-permission-session"
        )
        let approvalRequest = AgentActionRequest(
            source: "codex",
            sessionId: approvalTask.id,
            kind: .permission,
            title: "允许执行签名验证命令？",
            message: "Codex 希望验证已签名的 App 包。",
            detail: "codesign --verify --deep --strict 'Dev Island.app'",
            createdAt: now,
            timeout: 90
        )
        try render(
            actionPanel(task: approvalTask, request: approvalRequest),
            language: .simplifiedChinese,
            size: NSSize(width: 464, height: 330),
            to: outputDirectory.appendingPathComponent("47-zh-hans-approval-surface.png")
        )

        let questionTask = AgentTask(
            id: "zh-question-session",
            source: "claude-code",
            title: "确定审批交互方式",
            status: .waiting,
            currentPhase: "正在等待输入",
            createdAt: now.addingTimeInterval(-41),
            updatedAt: now,
            taskURL: "file:///tmp/zh-question-session"
        )
        let questionRequest = AgentActionRequest(
            source: "claude-code",
            sessionId: questionTask.id,
            kind: .question,
            title: "Claude Code 需要输入",
            message: "回答问题后继续。",
            questions: [
                AgentQuestion(
                    question: "由哪个界面处理审批？",
                    header: "交互界面",
                    options: [
                        AgentQuestionOption(
                            label: "Dev Island",
                            description: "留在紧凑的灵动岛工作流中"
                        ),
                        AgentQuestionOption(
                            label: "终端",
                            description: "每次提问都返回 Claude Code"
                        ),
                    ]
                ),
            ],
            createdAt: now,
            timeout: 90
        )
        try render(
            actionPanel(task: questionTask, request: questionRequest),
            language: .simplifiedChinese,
            size: NSSize(width: 464, height: 390),
            to: outputDirectory.appendingPathComponent("48-zh-hans-question-surface.png")
        )

        let remainingSettingsPanes: [(SettingsPane, String)] = [
            (.notifications, "49-zh-hans-settings-notifications.png"),
            (.usage, "50-zh-hans-settings-usage.png"),
            (.updates, "51-zh-hans-settings-updates.png"),
            (.support, "52-zh-hans-settings-support.png"),
        ]
        for (pane, filename) in remainingSettingsPanes {
            try render(
                SettingsView(
                    previewStore: TaskStore.presentationFixture(),
                    initialPane: pane
                ),
                language: .simplifiedChinese,
                size: NSSize(width: 720, height: 520),
                to: outputDirectory.appendingPathComponent(filename)
            )
        }

        let emptyPanel = NotchPanelView(
            tasks: [],
            manusConnectionStatus: .connected,
            localAgentStatus: .listening,
            apiKeyStatus: .valid,
            layout: layout,
            highlightedTask: nil,
            onTaskTap: { _ in },
            onSettingsTap: {},
            onConnectTap: {},
            isLive: false
        )
        .padding(22)
        .background(Color(white: 0.16))
        .preferredColorScheme(.dark)
        try render(
            emptyPanel,
            language: .simplifiedChinese,
            size: NSSize(width: 464, height: 250),
            to: outputDirectory.appendingPathComponent("53-zh-hans-empty-panel.png")
        )
    }

    func testCaptureCompactIslandStates() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let layout = NotchMetrics.Layout(
            hasNotch: false,
            barHeight: 28,
            notchHeight: 0,
            menuBarHeight: 28,
            notchWidth: NotchMetrics.defaultNotchWidth,
            topMargin: 0
        )
        let notchedLayout = NotchMetrics.Layout(
            hasNotch: true,
            barHeight: 32,
            notchHeight: 32,
            menuBarHeight: 32,
            notchWidth: NotchMetrics.defaultNotchWidth,
            topMargin: 0
        )
        let cases: [(String, BarState, TaskStatusSummary, String, String?)] = [
            ("idle", .idle, .init(), "No sessions", nil),
            ("running", .running, .init(running: 3), "Running tests", "codex"),
            ("waiting", .waiting, .init(running: 2, waiting: 1), "Approval required", "claude-code"),
            ("completed", .completed, .init(running: 2, completed: 1), "Build complete", "codex"),
            ("failed", .failed, .init(running: 2, failed: 1), "Command failed", "gemini-cli"),
            ("waiting-12", .waiting, .init(running: 8, waiting: 12), "Approval required", "cursor"),
        ]

        for (index, item) in cases.enumerated() {
            let view = NotchBarView(
                state: item.1,
                summary: item.2,
                title: item.3,
                source: item.4,
                layout: layout
            )
            .padding(.horizontal, 30)
            .padding(.vertical, 22)
            .background(Color(white: 0.16))
            .preferredColorScheme(.dark)

            try render(
                view,
                size: NSSize(width: 276, height: 72),
                to: outputDirectory.appendingPathComponent(
                    String(format: "%02d-island-%@.png", index + 10, item.0)
                )
            )

            let notchedWidth = notchedLayout.collapsedWidth(showsSession: item.1 != .idle)
            let notched = NotchBarView(
                state: item.1,
                summary: item.2,
                title: item.3,
                source: item.4,
                layout: notchedLayout
            )
            .frame(width: notchedWidth, height: notchedLayout.barHeight)
            .clipped()
            .frame(width: notchedLayout.totalWidth + 60, height: 64, alignment: .top)
            .background(Color(white: 0.16))
            .preferredColorScheme(.dark)

            try render(
                notched,
                size: NSSize(width: notchedLayout.totalWidth + 60, height: 64),
                to: outputDirectory.appendingPathComponent(
                    String(format: "%02d-island-notched-%@.png", index + 10, item.0)
                )
            )
        }
    }

    func testCapturePriorityPanel() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let now = Date.now
        let tasks = [
            AgentTask(
                id: "approval",
                source: "claude-code",
                title: "Review deployment permissions",
                status: .waiting,
                currentPhase: "Waiting for approval",
                createdAt: now.addingTimeInterval(-82),
                updatedAt: now,
                taskURL: "file:///tmp/approval"
            ),
            AgentTask(
                id: "result",
                source: "codex",
                title: "Refine Welcome Tour",
                status: .completed,
                currentPhase: "Changes ready",
                createdAt: now.addingTimeInterval(-245),
                updatedAt: now,
                taskURL: "file:///tmp/result"
            ),
            AgentTask(
                id: "running",
                source: "gemini-cli",
                title: "Validate release assets",
                status: .running,
                currentPhase: "Running tests",
                createdAt: now.addingTimeInterval(-114),
                updatedAt: now,
                taskURL: "file:///tmp/running"
            ),
        ]
        let layout = NotchMetrics.Layout(
            hasNotch: false,
            barHeight: 28,
            notchHeight: 0,
            menuBarHeight: 28,
            notchWidth: NotchMetrics.defaultNotchWidth,
            topMargin: 0
        )

        let view = NotchPanelView(
            tasks: TaskPresentationPolicy.ordered(tasks),
            manusConnectionStatus: .connected,
            localAgentStatus: .listening,
            apiKeyStatus: .valid,
            layout: layout,
            highlightedTask: tasks[0].identity,
            onTaskTap: { _ in },
            onSettingsTap: {},
            onConnectTap: {},
            isLive: false
        )
        .padding(22)
        .background(Color(white: 0.16))
        .preferredColorScheme(.dark)

        try render(
            view,
            size: NSSize(width: 464, height: 286),
            to: outputDirectory.appendingPathComponent("20-priority-panel.png")
        )
    }

    func testCaptureTwentySessionStressPanel() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let now = Date.now
        let sources = [
            "claude-code", "codex", "gemini-cli", "qwen-code",
            "copilot-cli", "kimi-code", "cursor",
        ]
        let phases = [
            "Waiting for approval", "Waiting for input", "Review requested",
            "Permission required", "Needs a decision", "Command failed",
            "Tests failed", "Build needs review", "Completed", "Changes ready",
            "Validation complete", "Review complete", "Running tests",
            "Indexing project", "Writing changes", "Calling tool",
            "Reviewing output", "Preparing build", "Checking assets",
            "Updating documentation",
        ]
        let tasks = (0..<20).map { index -> AgentTask in
            let status: TaskStatus
            switch index {
            case 0..<5: status = .waiting
            case 5..<8: status = .failed
            case 8..<12: status = .completed
            default: status = .running
            }
            return AgentTask(
                id: "stress-session-\(index)",
                source: sources[index % sources.count],
                title: "Session \(index + 1) · \(phases[index])",
                status: status,
                currentPhase: phases[index],
                createdAt: now.addingTimeInterval(TimeInterval(index - 240)),
                updatedAt: now.addingTimeInterval(TimeInterval(-index)),
                taskURL: "file:///tmp/stress-session-\(index)"
            )
        }
        let orderedTasks = TaskPresentationPolicy.ordered(tasks, now: now)
        let layout = NotchMetrics.Layout(
            hasNotch: false,
            barHeight: 28,
            notchHeight: 0,
            menuBarHeight: 28,
            notchWidth: NotchMetrics.defaultNotchWidth,
            topMargin: 0
        )
        let view = NotchPanelView(
            tasks: orderedTasks,
            manusConnectionStatus: .connected,
            localAgentStatus: .listening,
            apiKeyStatus: .valid,
            layout: layout,
            highlightedTask: orderedTasks.first?.identity,
            onTaskTap: { _ in },
            onSettingsTap: {},
            onConnectTap: {},
            isLive: false
        )
        .padding(22)
        .background(Color(white: 0.16))
        .preferredColorScheme(.dark)

        try render(
            view,
            size: NSSize(width: 464, height: 420),
            to: outputDirectory.appendingPathComponent(
                "24-twenty-session-stress.png"
            )
        )
    }

    func testCaptureSettingsAgents() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let view = SettingsView(
            previewStore: TaskStore.presentationFixture()
        )

        try render(
            view,
            size: NSSize(width: 720, height: 520),
            to: outputDirectory.appendingPathComponent("30-settings-agents.png")
        )
    }

    /// The grouped Agent page with every state present, in both languages,
    /// so the grouped treatment can be reviewed without a live Mac.
    func testCaptureSettingsAgentsGrouped() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let states: [String: LocalAgentHookConnectionState] = [
            "claude-code": .connected,
            "codex": .connected,
            "gemini-cli": .connected,
            "qwen-code": .connected,
            "copilot-cli": .disconnected,
            "kimi-code": .disconnected,
            "opencode": .disconnected,
            "cursor": .updateRequired,
        ]
        for (language, filename) in [
            (DevIslandLanguage.english, "31-settings-agents-grouped.png"),
            (.simplifiedChinese, "46-zh-hans-settings-agents-grouped.png"),
        ] {
            try render(
                SettingsView(
                    previewStore: TaskStore.presentationFixture(),
                    previewConnectionStates: states
                ),
                language: language,
                size: NSSize(width: 800, height: 640),
                to: outputDirectory.appendingPathComponent(filename)
            )
        }
    }

    func testCaptureEnglishSettingsControlRhythm() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let panes: [(SettingsPane, String)] = [
            (.general, "33-settings-general.png"),
            (.notifications, "34-settings-notifications.png"),
            (.usage, "35-settings-usage.png"),
            (.updates, "36-settings-updates.png"),
        ]

        for (pane, filename) in panes {
            let view = SettingsView(
                previewStore: TaskStore.presentationFixture(),
                initialPane: pane
            )
            try render(
                view,
                size: NSSize(width: 720, height: 520),
                to: outputDirectory.appendingPathComponent(filename)
            )
        }
    }

    func testCaptureBundledLegalDocuments() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        try render(
            SettingsView(
                previewStore: TaskStore.presentationFixture(),
                initialPane: .support
            ),
            size: NSSize(width: 720, height: 520),
            to: outputDirectory.appendingPathComponent("56-settings-support-en.png")
        )

        try render(
            SettingsView(
                previewStore: TaskStore.presentationFixture(),
                initialPane: .support
            ),
            language: .simplifiedChinese,
            size: NSSize(width: 720, height: 520),
            to: outputDirectory.appendingPathComponent("57-settings-support-zh-hans.png")
        )

        let english = LegalDocumentPresentation(
            kind: .privacy,
            title: "Dev Island Privacy Notice",
            lastUpdated: "Last updated: August 29, 2026",
            blocks: [
                .callout("Engineering-verified draft for owner and legal review. This copy is bundled with the app and available offline."),
                .heading(level: 2, text: "1. Data processed on your Mac"),
                .paragraph("Dev Island is local-first. It processes bounded Agent and session state needed to present work and requests that need your attention."),
                .bullet("Local hooks deliver events only to the loopback listener on this Mac."),
                .bullet("Prompts, credentials, raw errors, and file-system paths are excluded from support diagnostics."),
                .heading(level: 2, text: "2. Your choices"),
                .paragraph("You choose which connectors, notifications, updates, and local history features to enable."),
            ]
        )
        try render(
            LegalDocumentSheet(
                kind: .privacy,
                previewPresentation: english,
                previewAppVersion: "0.3.0"
            ),
            size: NSSize(width: 640, height: 540),
            to: outputDirectory.appendingPathComponent("54-legal-privacy-en.png")
        )

        let chinese = LegalDocumentPresentation(
            kind: .terms,
            title: "Dev Island 使用条款",
            lastUpdated: "最后更新：2026 年 8 月 26 日",
            blocks: [
                .callout("这是供产品负责人和法律专业人士审阅的工程草案。当前副本随 App 离线提供。"),
                .heading(level: 2, text: "1. 当前 Beta"),
                .paragraph("当前版本尚未启用应用内购买、订阅、生产激活或付费服务。"),
                .heading(level: 2, text: "2. Agent 操作与审批"),
                .paragraph("Agent 可能犯错。影响不清晰时应回到来源会话核对，再决定是否允许操作。"),
                .bullet("不得把非官方构建冒充官方签名版本。"),
                .bullet("第三方 Agent 的条款与账号规则由对应服务商负责。"),
            ]
        )
        try render(
            LegalDocumentSheet(
                kind: .terms,
                previewPresentation: chinese,
                previewAppVersion: "0.3.0"
            ),
            language: .simplifiedChinese,
            size: NSSize(width: 640, height: 540),
            to: outputDirectory.appendingPathComponent("55-legal-terms-zh-hans.png")
        )
    }

    func testCaptureSettingsLiveReadinessAttention() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let readiness = LocalLiveReadinessSnapshot(
            listener: .listening,
            agents: [
                .init(
                    source: "claude-code",
                    cli: .verified,
                    hook: .updateRequired,
                    activation: .notRequired
                ),
                .init(
                    source: "codex",
                    cli: .verified,
                    hook: .updateRequired,
                    activation: .reviewRequired
                ),
            ]
        )
        let view = SettingsView(
            previewStore: TaskStore.presentationFixture(),
            initialLiveReadinessSnapshot: readiness
        )

        try render(
            view,
            size: NSSize(width: 720, height: 520),
            to: outputDirectory.appendingPathComponent(
                "31-settings-live-readiness-attention.png"
            )
        )
    }

    func testCaptureSettingsLiveReadinessCheckFailed() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let readiness = LocalLiveReadinessSnapshot(
            listener: .listening,
            agents: [
                .init(
                    source: "claude-code",
                    cli: .checkFailed,
                    hook: .connected,
                    activation: .notRequired
                ),
                .init(
                    source: "codex",
                    cli: .verified,
                    hook: .connected,
                    activation: .verified
                ),
            ]
        )
        let view = SettingsView(
            previewStore: TaskStore.presentationFixture(),
            initialLiveReadinessSnapshot: readiness
        )

        try render(
            view,
            size: NSSize(width: 720, height: 520),
            to: outputDirectory.appendingPathComponent(
                "01-settings-readiness-check-failed-en.png"
            )
        )
        try render(
            view,
            language: .simplifiedChinese,
            size: NSSize(width: 720, height: 520),
            to: outputDirectory.appendingPathComponent(
                "02-settings-readiness-check-failed-zh-hans.png"
            )
        )
    }

    func testCaptureSessionHistory() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let now = Date.now
        let running = AgentTask(
            id: "running-history",
            source: "codex",
            title: "Refine the session history visual language",
            status: .running,
            currentPhase: "Reviewing status semantics",
            createdAt: now.addingTimeInterval(-190),
            updatedAt: now.addingTimeInterval(-12),
            taskURL: "file:///tmp/running-history"
        )
        let history = [
            running,
            AgentTask(
                id: "waiting-history",
                source: "claude-code",
                title: "Approve the production signing command",
                status: .waiting,
                currentPhase: "Waiting for approval",
                createdAt: now.addingTimeInterval(-420),
                updatedAt: now.addingTimeInterval(-65),
                taskURL: "file:///tmp/waiting-history"
            ),
            AgentTask(
                id: "completed-history",
                source: "gemini-cli",
                title: "Validate release assets",
                status: .completed,
                currentPhase: "Completed",
                createdAt: now.addingTimeInterval(-980),
                updatedAt: now.addingTimeInterval(-310),
                taskURL: "file:///tmp/completed-history"
            ),
            AgentTask(
                id: "failed-history",
                source: "qwen-code",
                title: "Run connector compatibility checks",
                status: .failed,
                currentPhase: "Command failed",
                createdAt: now.addingTimeInterval(-1_500),
                updatedAt: now.addingTimeInterval(-820),
                taskURL: "file:///tmp/failed-history"
            ),
        ]
        let store = TaskStore.presentationFixture(
            tasks: [running],
            storedTaskHistory: history
        )
        let view = TaskHistoryView(
            store: store,
            automaticallyRefresh: false
        )

        try render(
            view,
            size: NSSize(width: 680, height: 560),
            to: outputDirectory.appendingPathComponent("31-session-history.png")
        )
    }

    func testCaptureLaunchHealthNotice() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }

        let view = LaunchHealthNotice(consecutiveStartupInterruptions: 2)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.islandWell)
            .preferredColorScheme(.dark)

        try render(
            view,
            size: NSSize(width: 560, height: 160),
            to: outputDirectory.appendingPathComponent("32-launch-health-notice.png")
        )
    }

    /// The panel header beside a hardware notch, at the notch widths MacBooks
    /// ship with, in both languages: the header must choose a variant that
    /// fits rather than truncate the state word.
    func testCaptureNotchedPanelHeaders() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let now = Date.now
        let tasks = [
            AgentTask(
                id: "waiting",
                source: "claude-code",
                title: "Review deployment permissions",
                status: .waiting,
                currentPhase: "Waiting for approval",
                createdAt: now.addingTimeInterval(-82),
                updatedAt: now,
                taskURL: "file:///tmp/waiting"
            ),
            AgentTask(
                id: "running",
                source: "codex",
                title: "Refine the release notes",
                status: .running,
                currentPhase: "Editing files",
                createdAt: now.addingTimeInterval(-300),
                updatedAt: now,
                taskURL: "file:///tmp/running"
            ),
        ]
        for (language, languageName) in [
            (DevIslandLanguage.english, "en"),
            (.simplifiedChinese, "zh-hans"),
        ] {
            for notchWidth in [185, 200, 220] {
                let layout = NotchMetrics.Layout(
                    hasNotch: true,
                    barHeight: 37,
                    notchHeight: 32,
                    menuBarHeight: 37,
                    notchWidth: CGFloat(notchWidth),
                    topMargin: 0
                )
                let view = NotchPanelView(
                    tasks: TaskPresentationPolicy.ordered(tasks),
                    manusConnectionStatus: .connected,
                    localAgentStatus: .listening,
                    apiKeyStatus: .valid,
                    layout: layout,
                    highlightedTask: nil,
                    onTaskTap: { _ in },
                    onSettingsTap: {},
                    onConnectTap: {},
                    isLive: false
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(Color(white: 0.16))
                .preferredColorScheme(.dark)

                try render(
                    view,
                    language: language,
                    size: NSSize(width: 460, height: 190),
                    to: outputDirectory.appendingPathComponent(
                        "71-notched-header-\(languageName)-\(notchWidth).png"
                    )
                )
            }
        }
    }

    /// Frames for the README's six-second demo: running → needs you →
    /// expanded with the request. Real views on the window ground; the GIF
    /// is assembled from these outside the test.
    func testCaptureReadmeDemoFrames() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let now = Date.now
        let layout = NotchMetrics.Layout(
            hasNotch: false,
            barHeight: 30,
            notchHeight: 0,
            menuBarHeight: 30,
            notchWidth: NotchMetrics.defaultNotchWidth,
            topMargin: 0
        )
        let canvasSize = NSSize(width: 800, height: 450)

        func compact(_ state: BarState, _ title: String, _ summary: TaskStatusSummary) -> some View {
            ZStack(alignment: .top) {
                Palette.Window.canvas
                NotchBarView(state: state, summary: summary, title: title, layout: layout)
                    .compositingGroup()
                    .shadow(color: Color(white: 0, opacity: 0.14), radius: 18, y: 10)
            }
        }

        try render(
            compact(.running, "Refactor the session store", .init(running: 3)),
            size: canvasSize,
            to: outputDirectory.appendingPathComponent("72-demo-frame-1.png")
        )
        try render(
            compact(.waiting, "Approval required", .init(running: 2, waiting: 1)),
            size: canvasSize,
            to: outputDirectory.appendingPathComponent("72-demo-frame-2.png")
        )

        let tasks = [
            AgentTask(
                id: "permission-session",
                source: "codex",
                title: "Prepare signed release",
                status: .waiting,
                currentPhase: "Waiting for approval",
                createdAt: now.addingTimeInterval(-38),
                updatedAt: now,
                taskURL: "file:///tmp/permission-session"
            ),
            AgentTask(
                id: "store-refactor",
                source: "claude-code",
                title: "Refactor the session store",
                status: .running,
                currentPhase: "Editing files",
                createdAt: now.addingTimeInterval(-312),
                updatedAt: now,
                taskURL: "file:///tmp/store-refactor"
            ),
            AgentTask(
                id: "welcome-polish",
                source: "cursor",
                title: "Polish the welcome flow",
                status: .completed,
                currentPhase: "Changes ready",
                createdAt: now.addingTimeInterval(-640),
                updatedAt: now,
                taskURL: "file:///tmp/welcome-polish"
            ),
        ]
        let request = AgentActionRequest(
            source: "codex",
            sessionId: "permission-session",
            kind: .permission,
            title: "Allow shell command?",
            message: "Codex wants to verify the signed app bundle.",
            detail: "codesign --verify --deep --strict 'Dev Island.app'",
            createdAt: now,
            timeout: 90
        )
        let expanded = ZStack(alignment: .top) {
            Palette.Window.canvas
            NotchPanelView(
                tasks: TaskPresentationPolicy.ordered(tasks),
                manusConnectionStatus: .connected,
                localAgentStatus: .listening,
                apiKeyStatus: .valid,
                layout: layout,
                highlightedTask: nil,
                pendingActionRequests: [request],
                onTaskTap: { _ in },
                onSettingsTap: {},
                onConnectTap: {},
                isLive: false
            )
            .compositingGroup()
            .shadow(color: Color(white: 0, opacity: 0.18), radius: 32, y: 20)
        }
        try render(
            expanded,
            size: canvasSize,
            to: outputDirectory.appendingPathComponent("72-demo-frame-3.png")
        )
    }

    /// README hero: the real expanded island hanging from a notch on the cream
    /// window ground, one approval card above two ordinary sessions. Rendered
    /// from production views so the page shows the product, not an
    /// illustration of it.
    func testCaptureReadmeHero() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let now = Date.now
        let tasks = [
            AgentTask(
                id: "permission-session",
                source: "codex",
                title: "Prepare signed release",
                status: .waiting,
                currentPhase: "Waiting for approval",
                createdAt: now.addingTimeInterval(-38),
                updatedAt: now,
                taskURL: "file:///tmp/permission-session"
            ),
            AgentTask(
                id: "store-refactor",
                source: "claude-code",
                title: "Refactor the session store",
                status: .running,
                currentPhase: "Editing files",
                createdAt: now.addingTimeInterval(-312),
                updatedAt: now,
                taskURL: "file:///tmp/store-refactor"
            ),
            AgentTask(
                id: "welcome-polish",
                source: "cursor",
                title: "Polish the welcome flow",
                status: .completed,
                currentPhase: "Changes ready",
                createdAt: now.addingTimeInterval(-640),
                updatedAt: now,
                taskURL: "file:///tmp/welcome-polish"
            ),
        ]
        let request = AgentActionRequest(
            source: "codex",
            sessionId: "permission-session",
            kind: .permission,
            title: "Allow shell command?",
            message: "Codex wants to verify the signed app bundle.",
            detail: "codesign --verify --deep --strict 'Dev Island.app'",
            createdAt: now,
            timeout: 90
        )
        let layout = NotchMetrics.Layout(
            hasNotch: true,
            barHeight: 37,
            notchHeight: 32,
            menuBarHeight: 37,
            notchWidth: 190,
            topMargin: 0
        )

        let panel = NotchPanelView(
            tasks: TaskPresentationPolicy.ordered(tasks),
            manusConnectionStatus: .connected,
            localAgentStatus: .listening,
            apiKeyStatus: .valid,
            layout: layout,
            highlightedTask: nil,
            pendingActionRequests: [request],
            onTaskTap: { _ in },
            onSettingsTap: {},
            onConnectTap: {},
            isLive: false
        )

        let view = ZStack(alignment: .top) {
            Palette.Window.canvas
            panel
                .compositingGroup()
                .shadow(color: Color(white: 0, opacity: 0.10), radius: 2, y: 1)
                .shadow(color: Color(white: 0, opacity: 0.18), radius: 32, y: 20)
        }

        try render(
            view,
            size: NSSize(width: 800, height: 450),
            to: outputDirectory.appendingPathComponent("70-readme-hero.png")
        )
    }

    func testCaptureApprovalFocus() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let now = Date.now
        func task(_ id: String, _ source: String, _ title: String, _ status: TaskStatus, _ phase: String?) -> AgentTask {
            AgentTask(id: id, source: source, title: title, status: status, currentPhase: phase,
                      createdAt: now.addingTimeInterval(-120), updatedAt: now, taskURL: "file:///tmp/\(id)")
        }
        let asking = task("asking", "codex", "Prepare signed release", .waiting, "Waiting for approval")
        let second = task("second", "claude-code", "Rename the build flags", .waiting, "Waiting for approval")
        let tasks = [asking, second,
                     task("running", "gemini-cli", "Validate release assets", .running, "Running tests"),
                     task("done", "codex", "Tidy the release notes", .completed, CodexSessionPhase.responseFinished)]
        let requests = [
            AgentActionRequest(source: "codex", sessionId: asking.id, kind: .permission,
                               title: "Allow shell command?", message: "Codex wants to verify the signed app bundle.",
                               detail: "codesign --verify --deep --strict 'Dev Island.app'",
                               createdAt: now.addingTimeInterval(-5), timeout: 90),
            AgentActionRequest(source: "claude-code", sessionId: second.id, kind: .permission,
                               title: "Allow file edit?", message: "Claude Code wants to edit Package.swift.",
                               detail: "Package.swift", createdAt: now, timeout: 90),
        ]
        let layout = NotchMetrics.Layout(hasNotch: false, barHeight: 28, notchHeight: 0, menuBarHeight: 28,
                                         notchWidth: NotchMetrics.defaultNotchWidth, topMargin: 0)
        for focused in [true, false] {
            let view = NotchPanelView(
                tasks: TaskPresentationPolicy.ordered(tasks, pendingActionRequests: requests, now: now),
                manusConnectionStatus: .connected,
                localAgentStatus: .listening,
                apiKeyStatus: .valid,
                layout: layout,
                highlightedTask: asking.identity,
                pendingActionRequests: requests,
                onTaskTap: { _ in },
                onSettingsTap: {},
                onConnectTap: {},
                focusesAttention: focused,
                isLive: false
            )
            .padding(22)
            .frame(width: 464, height: 560, alignment: .top)
            .background(Color(white: 0.16))
            .preferredColorScheme(.dark)

            for language in [DevIslandLanguage.english, .simplifiedChinese] {
                try render(view, language: language, size: NSSize(width: 464, height: 560),
                    to: outputDirectory.appendingPathComponent(
                        "67-approval-\(focused ? "focused" : "all")-\(language.rawValue).png"))
            }
        }
    }

    func testCaptureDecisionShortcutHints() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        func pill(_ title: String, _ key: String, primary: Bool, hovered: Bool) -> some View {
            ActionDecisionLabel(title: title, shortcut: key, isPrimary: primary)
                .environment(\.islandPillFillsWidth, true)
                .environment(\.islandPillHovered, hovered)
                .font(Typo.islandControl)
                .foregroundStyle(primary ? Palette.islandTop : Palette.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, IslandPillMetrics.horizontalPadding)
                .frame(maxWidth: .infinity)
                .frame(height: IslandPillMetrics.height)
                .background(Capsule(style: .continuous).fill(primary
                    ? (hovered ? Palette.islandActionHover : Palette.textPrimary)
                    : (hovered ? Palette.islandControlHover : Palette.islandTile)))
        }
        let content = VStack(spacing: 12) {
            ForEach([false, true], id: \.self) { hovered in
                HStack(spacing: IslandPillMetrics.pairSpacing) {
                    pill("Deny", "⌘D", primary: false, hovered: hovered)
                    pill("Allow once", "⌘↩", primary: true, hovered: hovered)
                }
            }
        }
        .padding(16)
        .frame(width: 420)
        .background(Palette.islandRaised)
        .preferredColorScheme(.dark)
        try render(content, size: NSSize(width: 420, height: 120),
                   to: outputDirectory.appendingPathComponent("69-decision-shortcut-hints.png"))
    }

    func testCaptureApprovalSurface() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let now = Date.now
        let task = AgentTask(
            id: "permission-session",
            source: "codex",
            title: "Prepare signed release",
            status: .waiting,
            currentPhase: "Waiting for approval",
            createdAt: now.addingTimeInterval(-38),
            updatedAt: now,
            taskURL: "file:///tmp/permission-session"
        )
        let request = AgentActionRequest(
            source: "codex",
            sessionId: task.id,
            kind: .permission,
            title: "Allow shell command?",
            message: "Codex wants to verify the signed app bundle.",
            detail: "codesign --verify --deep --strict 'Dev Island.app'",
            createdAt: now,
            timeout: 90
        )
        let layout = NotchMetrics.Layout(
            hasNotch: false,
            barHeight: 28,
            notchHeight: 0,
            menuBarHeight: 28,
            notchWidth: NotchMetrics.defaultNotchWidth,
            topMargin: 0
        )

        let view = NotchPanelView(
            tasks: [task],
            manusConnectionStatus: .connected,
            localAgentStatus: .listening,
            apiKeyStatus: .valid,
            layout: layout,
            highlightedTask: task.identity,
            pendingActionRequests: [request],
            onTaskTap: { _ in },
            onSettingsTap: {},
            onConnectTap: {},
            initialPlanDocuments: request.planReview.map {
                [request.id: PlanMarkdownDocument.render($0.markdown)]
            } ?? [:],
            isLive: false
        )
        .padding(22)
        .background(Color(white: 0.16))
        .preferredColorScheme(.dark)

        try render(
            view,
            size: NSSize(width: 464, height: 330),
            to: outputDirectory.appendingPathComponent("21-approval-surface.png")
        )
    }

    func testCaptureQuestionSurface() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let now = Date.now
        let task = AgentTask(
            id: "question-session",
            source: "claude-code",
            title: "Refine the attention flow",
            status: .waiting,
            currentPhase: "Waiting for input",
            createdAt: now.addingTimeInterval(-41),
            updatedAt: now,
            taskURL: "file:///tmp/question-session"
        )
        let request = AgentActionRequest(
            source: "claude-code",
            sessionId: task.id,
            kind: .question,
            title: "Claude Code needs input",
            message: "Answer two questions to continue.",
            questions: [
                AgentQuestion(
                    question: "Which surface should own approvals?",
                    header: "Surface",
                    options: [
                        AgentQuestionOption(
                            label: "Dev Island",
                            description: "Stay in the compact island workflow"
                        ),
                        AgentQuestionOption(
                            label: "Terminal",
                            description: "Return to Claude Code for every prompt"
                        ),
                    ]
                ),
                AgentQuestion(
                    question: "Which verification should run?",
                    header: "Checks",
                    options: [
                        AgentQuestionOption(label: "Unit tests"),
                        AgentQuestionOption(label: "Visual review"),
                    ],
                    allowsMultipleSelection: true
                ),
            ],
            createdAt: now,
            timeout: 90
        )

        try render(
            actionPanel(task: task, request: request),
            size: NSSize(width: 464, height: 420),
            to: outputDirectory.appendingPathComponent("22-question-surface.png")
        )
    }

    func testCaptureQuestionSelectionMarks() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }

        let gallery = VStack(alignment: .leading, spacing: 14) {
            questionSelectionRow(
                title: "Single selection",
                allowsMultipleSelection: false
            )
            questionSelectionRow(
                title: "Multiple selection",
                allowsMultipleSelection: true
            )
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.notchBlack)
        .preferredColorScheme(.dark)

        try render(
            gallery,
            size: NSSize(width: 320, height: 136),
            to: outputDirectory.appendingPathComponent(
                "25-question-selection-marks.png"
            )
        )
    }

    func testCapturePlanReviewSurface() throws {
        guard let outputDirectory = try snapshotDirectory() else { return }
        configureApplicationIconForPackageTests()

        let now = Date.now
        let task = AgentTask(
            id: "plan-session",
            source: "claude-code",
            title: "Review implementation plan",
            status: .waiting,
            currentPhase: "Waiting for plan review",
            createdAt: now.addingTimeInterval(-54),
            updatedAt: now,
            taskURL: "file:///tmp/plan-session"
        )
        let markdown = """
        ## Refine the attention flow

        1. Keep approval requests ahead of completed and running sessions.
        2. Preserve stable ordering inside the same priority tier.
        3. Verify keyboard focus, VoiceOver order, and Reduce Motion.
        """
        let input = try JSONSerialization.data(
            withJSONObject: ["plan": markdown, "futureField": 7],
            options: [.sortedKeys]
        )
        let review = try XCTUnwrap(AgentPlanReview(
            markdown: markdown,
            originalInputJSON: input
        ))
        let request = AgentActionRequest(
            source: "claude-code",
            sessionId: task.id,
            kind: .planReview,
            title: "Review Claude Code plan",
            message: "Claude Code is ready to begin implementation.",
            planReview: review,
            createdAt: now,
            timeout: 90
        )

        try render(
            actionPanel(task: task, request: request),
            size: NSSize(width: 464, height: 430),
            to: outputDirectory.appendingPathComponent("23-plan-review-surface.png")
        )
    }

    private func actionPanel(
        task: AgentTask,
        request: AgentActionRequest
    ) -> some View {
        let layout = NotchMetrics.Layout(
            hasNotch: false,
            barHeight: 28,
            notchHeight: 0,
            menuBarHeight: 28,
            notchWidth: NotchMetrics.defaultNotchWidth,
            topMargin: 0
        )
        return NotchPanelView(
            tasks: [task],
            manusConnectionStatus: .connected,
            localAgentStatus: .listening,
            apiKeyStatus: .valid,
            layout: layout,
            highlightedTask: task.identity,
            pendingActionRequests: [request],
            onTaskTap: { _ in },
            onSettingsTap: {},
            onConnectTap: {},
            isLive: false
        )
        .padding(22)
        .background(Color(white: 0.16))
        .preferredColorScheme(.dark)
    }

    private func questionSelectionRow(
        title: String,
        allowsMultipleSelection: Bool
    ) -> some View {
        HStack(spacing: 14) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.textSecondary)
                .frame(width: 112, alignment: .leading)

            ForEach([false, true], id: \.self) { selected in
                HStack(spacing: 7) {
                    QuestionSelectionMark(
                        selected: selected,
                        allowsMultipleSelection: allowsMultipleSelection
                    )
                    Text(selected ? "Selected" : "Resting")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(
                            selected ? Palette.textPrimary : Palette.textTertiary
                        )
                }
                .frame(width: 76, alignment: .leading)
            }
        }
    }

    private func snapshotDirectory() throws -> URL? {
        guard let outputPath = ProcessInfo.processInfo.environment[
            "DEV_ISLAND_VISUAL_SNAPSHOT_DIR"
        ], !outputPath.isEmpty else {
            return nil
        }
        let directory = URL(fileURLWithPath: outputPath, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        return directory
    }

    /// `DEV_ISLAND_VISUAL_SNAPSHOT_APPEARANCE=dark` (or `light`) renders the
    /// windows in that appearance instead of the machine's.
    private var snapshotAppearance: NSAppearance? {
        switch ProcessInfo.processInfo.environment["DEV_ISLAND_VISUAL_SNAPSHOT_APPEARANCE"] {
        case "dark": return NSAppearance(named: .darkAqua)
        case "light": return NSAppearance(named: .aqua)
        default: return nil
        }
    }

    private func configureApplicationIconForPackageTests() {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        AgentBrand.resourceDirectoryOverride = repositoryRoot
            .appendingPathComponent("IslandApp/Resources", isDirectory: true)
        let iconURL = repositoryRoot
            .appendingPathComponent("IslandApp/Resources/AppIcon.icns")
        if let icon = NSImage(contentsOf: iconURL) {
            NSApplication.shared.applicationIconImage = icon
        }
    }

    private func render<Content: View>(
        _ content: Content,
        language: DevIslandLanguage = .english,
        size: NSSize,
        to destination: URL
    ) throws {
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            XCTFail("Refusing to overwrite visual evidence at \(destination.path)")
            return
        }
        _ = NSApplication.shared

        let hostingView = NSHostingView(
            rootView: LocalizedAppRoot(language: language) {
                content
            }
        )
        hostingView.frame = NSRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        if let appearance = snapshotAppearance {
            window.appearance = appearance
        }
        window.contentView = hostingView

        hostingView.layoutSubtreeIfNeeded()
        hostingView.displayIfNeeded()

        guard let bitmap = hostingView.bitmapImageRepForCachingDisplay(
            in: hostingView.bounds
        ) else {
            XCTFail("Could not allocate a visual snapshot bitmap")
            return
        }
        hostingView.cacheDisplay(in: hostingView.bounds, to: bitmap)

        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            XCTFail("Could not encode the visual snapshot as PNG")
            return
        }
        try png.write(to: destination, options: .atomic)
    }
}
