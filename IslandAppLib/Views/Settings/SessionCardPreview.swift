import SwiftUI
import IslandCore

/// Display › Session Cards: example cards under the switches, drawn by the
/// panel's own views, so a switch shows what it does as it is turned
/// (contract v7.2.108).
///
/// Vibe Island has a live preview card under its own switches (hands-on,
/// 2026-11-21: a checklist, subagents with state and time, the tool in
/// use). Its look was not captured. This one is Dev Island's: two example
/// sessions, since a working card's last line is its tool call and the
/// model only shows on a card that is not working.
struct SessionCardPreview: View {
    var details: IslandSessionCardDetails
    var showsOutputSpeed: Bool
    @Environment(\.devIslandLanguage) private var language

    static let cornerRadius: CGFloat = 10
    static let padding: CGFloat = 6
    /// A fixed moment: nothing in the preview ticks.
    static let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    static let branch = "main"

    var body: some View {
        let example = Example(language: language)
        VStack(spacing: 0) {
            TaskCard(task: example.working, now: Self.now, isLive: false, namesProject: true,
                     model: example.model, branchOverride: Self.branch, onTap: {})
            if details.showsSubagents {
                SubagentActivityView(children: example.subagents, isLive: false, initiallyExpanded: true)
            }
            TaskCard(task: example.finished, now: Self.now, isLive: false, namesProject: true,
                     model: example.model, outputSpeed: showsOutputSpeed ? example.speed : nil,
                     isUnread: true, branchOverride: Self.branch, onTap: {})
        }
        .padding(Self.padding)
        .environment(\.islandSessionCardDetails, details)
        .environment(\.colorScheme, .dark)
        .background(Palette.notchBlack)
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .animation(.easeInOut(duration: 0.2), value: details)
        .animation(.easeInOut(duration: 0.2), value: showsOutputSpeed)
        // A picture of cards, not cards: nothing in it is a control.
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.string("Preview of session cards", language: language))
    }

    /// The example sessions. They exist only in this view: nothing reads
    /// them as sessions, and none of it comes from the user's own.
    struct Example {
        let working: AgentTask
        let finished: AgentTask
        let subagents: [TaskFamilyPresentation.Child]
        let model: AgentModelLabel?
        let speed: AgentOutputSpeed?

        init(language: DevIslandLanguage) {
            let now = SessionCardPreview.now
            let url = "https://devisland.app/example"
            // Terminal is on every Mac, so the icon is always there to show.
            let terminal = SessionJumpContext(terminalBundleIdentifier: "com.apple.Terminal")
            var working = AgentTask(
                id: "preview-working", source: "codex", title: "web-app", status: .running,
                createdAt: now.addingTimeInterval(-180), updatedAt: now.addingTimeInterval(-180),
                taskURL: url, jumpContext: terminal,
                sessionTitle: AgentSessionTitle(named: L10n.string("Fix the login page", language: language)),
                latestPrompt: L10n.string("Make the sign-in button blue", language: language))
            working.currentActivity = AgentToolActivity(tool: "Edit", subject: "login.tsx", stage: .started)
            self.working = working
            finished = AgentTask(
                id: "preview-finished", source: "codex", title: "web-app", status: .completed,
                currentPhase: "Reply finished",
                createdAt: now.addingTimeInterval(-720), updatedAt: now.addingTimeInterval(-720),
                taskURL: url, jumpContext: terminal,
                sessionTitle: AgentSessionTitle(named: L10n.string("Write release notes", language: language)))
            let parent = working.identity
            func subagent(_ id: String, _ title: String, _ status: TaskStatus) -> AgentTask {
                AgentTask(id: id, source: "codex", title: title, status: status,
                          createdAt: now.addingTimeInterval(-120), updatedAt: now.addingTimeInterval(-60),
                          taskURL: url, parentIdentity: parent)
            }
            subagents = TaskFamilyPresentation(tasks: [
                working,
                subagent("preview-explorer", "Explorer", .running),
                subagent("preview-worker", "Worker", .completed),
            ]).children(of: parent)
            model = AgentModelLabel(model: "gpt-5-codex", effort: "high")
            speed = AgentOutputSpeed(outputTokens: 1_260, seconds: 30)
        }
    }
}
