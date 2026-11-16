import AppKit

/// Resolves which running application to activate for "jump back to the
/// session" (contract v1.4.0, J2 — `TaskStore.jumpToTask`).
///
/// Managed Hooks now provide a bounded host hint, so CLI tasks can prefer the
/// terminal that actually emitted the event. tmux sessions additionally select
/// their original window and pane before the host app is activated, and
/// terminals that name their own tab and can focus it without system
/// permission (iTerm2, Warp, WezTerm, kitty) are asked to. Terminal and
/// Ghostty can only be asked through Apple events, which happens only after
/// the user turned `TerminalAutomation` on and allowed it in macOS. In any
/// other terminal a tab still falls back to app-level activation.
enum SourceAppResolver {

    /// Terminal emulators that commonly host CLI agents, ordered by how
    /// likely a developer is to have exactly one of them as their daily
    /// driver. Only *running* apps are considered, so order rarely matters
    /// in practice.
    private static let terminalCandidates = [
        "com.googlecode.iterm2",         // iTerm2
        "com.mitchellh.ghostty",         // Ghostty
        "dev.warp.Warp-Stable",          // Warp
        "net.kovidgoyal.kitty",          // kitty
        "org.alacritty",                 // Alacritty
        "com.github.wez.wezterm",        // WezTerm
        "com.apple.Terminal",            // Terminal.app (last: everyone has it)
    ]

    /// A host that is none of the terminal emulators above may be an editor
    /// with terminals of its own. Whether it is one, and whether it has the
    /// extension that can show a terminal, is found out by asking; an app
    /// that has no such windows costs one look at an empty folder.
    static func mayBeEditor(_ bundleIdentifier: String) -> Bool {
        !terminalCandidates.contains(bundleIdentifier)
    }

    /// Candidate bundle IDs per task source, most specific first — driven
    /// by the agent's registry row (own app first, then terminals when its
    /// CLI sessions live in one). Sources without a registry entry (manus
    /// & friends) resolve to nothing and the caller falls back.
    static func candidates(for source: String) -> [String] {
        guard let descriptor = LocalAgentRegistry.descriptor(for: source) else { return [] }
        return descriptor.appCandidates
            + (descriptor.usesTerminalFallback ? terminalCandidates : [])
    }

    /// Pure resolution step, unit-testable: pick the first candidate that
    /// is actually running.
    static func resolveBundleId(
        source: String,
        running: Set<String>,
        preferredTerminalBundleIdentifier: String? = nil
    ) -> String? {
        if LocalAgentRegistry.descriptor(for: source)?.usesTerminalFallback == true,
           let preferredTerminalBundleIdentifier,
           running.contains(preferredTerminalBundleIdentifier) {
            return preferredTerminalBundleIdentifier
        }
        return candidates(for: source).first(where: running.contains)
    }

    /// The running app the resolver would activate for `task`, so the caller
    /// can ask `SessionDeepLinkPolicy` whether that app can open the exact
    /// session instead of merely coming forward.
    @MainActor
    static func resolvedHostBundleIdentifier(for task: AgentTask) -> String? {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return resolveBundleId(
            source: task.source,
            running: running,
            preferredTerminalBundleIdentifier: task.jumpContext?.terminalBundleIdentifier
        )
    }

    /// Synchronous compatibility path: activate only, without scheduling a
    /// delayed tmux selection or activation. Product views use the awaited path.
    @MainActor
    static func activateApp(for task: AgentTask) -> Bool {
        let apps = NSWorkspace.shared.runningApplications
        let running = Set(apps.compactMap(\.bundleIdentifier))
        let preferred = task.jumpContext?.terminalBundleIdentifier
        guard let bundleId = resolveBundleId(
            source: task.source,
            running: running,
            preferredTerminalBundleIdentifier: preferred
        ),
              let app = apps.first(where: { $0.bundleIdentifier == bundleId })
        else { return false }

        return activate(app)
    }

    struct HostApplication: Equatable, Sendable {
        let bundleIdentifier: String
        let processIdentifier: Int32
    }

    @MainActor
    static func activateAppAwaitingHandoff(
        for task: AgentTask,
        cancellation: TaskNavigationCancellation
    ) async -> Bool {
        let hosts = NSWorkspace.shared.runningApplications.compactMap { app in
            app.bundleIdentifier.map { HostApplication(bundleIdentifier: $0, processIdentifier: app.processIdentifier) }
        }
        return await activateAppAwaitingHandoff(
            for: task, cancellation: cancellation, runningApplications: hosts,
            selectPane: { context, cancellation in
                // The owning navigation retains and awaits this worker. Its
                // shared cancellation flag reaches the POSIX cleanup loop.
                await Task.detached(priority: .userInitiated) {
                    TmuxSessionNavigator.selectOriginalPane(context, isCancelled: { cancellation.isCancelled })
                }.value
            },
            selectTab: { task, host, cancellation in
                // Addressed to the very process that is still running.
                guard let context = task.jumpContext,
                      let application = NSWorkspace.shared.runningApplications.first(where: {
                          $0.bundleIdentifier == host.bundleIdentifier
                              && $0.processIdentifier == host.processIdentifier && !$0.isTerminated
                      }) else { return false }
                if context.terminalTab != nil {
                    guard let terminal = TerminalTabNavigator.host(for: application) else { return false }
                    return await TerminalTabNavigator.select(context, host: terminal,
                                                             isCancelled: { cancellation.isCancelled })
                }
                if TerminalAutomation.supportedBundleIdentifiers.contains(host.bundleIdentifier) {
                    // Terminal and Ghostty: only when the user opted in.
                    return await TerminalAutomationNavigator.select(
                        task, hostBundleIdentifier: host.bundleIdentifier,
                        hostProcessIdentifier: host.processIdentifier,
                        isCancelled: { cancellation.isCancelled }
                    )
                }
                // An editor: its windows are asked, if it has the extension.
                let selection = await Task.detached(priority: .userInitiated) {
                    EditorTerminalNavigator.select(context, hostProcessIdentifier: host.processIdentifier,
                                                   isCancelled: { cancellation.isCancelled })
                }.value
                guard let selection else { return false }
                // The terminal now shows in its window. Opening the folder
                // that window has open is how an editor is told which of its
                // windows to bring forward.
                if let workspace = selection.workspace, let editor = application.bundleURL,
                   !cancellation.isCancelled, !application.isTerminated {
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.activates = true
                    configuration.promptsUserIfNeeded = false
                    configuration.createsNewApplicationInstance = false
                    _ = try? await NSWorkspace.shared.open([workspace], withApplicationAt: editor,
                                                           configuration: configuration)
                }
                return true
            },
            activateHost: { host in
                guard let app = NSWorkspace.shared.runningApplications.first(where: {
                    $0.bundleIdentifier == host.bundleIdentifier
                        && $0.processIdentifier == host.processIdentifier && !$0.isTerminated
                }) else { return false }
                return activate(app)
            }
        )
    }

    /// Inert seam for completion, cancellation and fallback checks. Selecting
    /// a pane or a tab does not prove which terminal viewer is visible. Even
    /// when the selection fails, the unchanged live request may still
    /// activate its host.
    @MainActor
    static func activateAppAwaitingHandoff(
        for task: AgentTask,
        cancellation: TaskNavigationCancellation,
        runningApplications: [HostApplication],
        selectPane: @Sendable (SessionJumpContext, TaskNavigationCancellation) async -> Bool,
        selectTab: @MainActor (AgentTask, HostApplication, TaskNavigationCancellation) async -> Bool
            = { _, _, _ in false },
        activateHost: @MainActor (HostApplication) -> Bool
    ) async -> Bool {
        guard !cancellation.isCancelled, !Task.isCancelled,
              let bundleID = resolveBundleId(
                source: task.source,
                running: Set(runningApplications.map(\.bundleIdentifier)),
                preferredTerminalBundleIdentifier: task.jumpContext?.terminalBundleIdentifier
              ),
              let firstHost = runningApplications.first(where: { $0.bundleIdentifier == bundleID })
        else { return false }
        // Several processes of one terminal can run at once. When the
        // session's own identifier names its process, that one is asked and
        // activated. The pid only chooses among processes that already carry
        // the resolved bundle identifier.
        let namedProcess = bundleID == task.jumpContext?.terminalBundleIdentifier
            ? task.jumpContext?.terminalTab?.hostProcessIdentifier : nil
        let host = namedProcess.flatMap { pid in
            runningApplications.first(where: { $0.bundleIdentifier == bundleID && $0.processIdentifier == pid })
        } ?? firstHost
        if bundleID == task.jumpContext?.terminalBundleIdentifier, let context = task.jumpContext {
            if context.hasPreciseTmuxTarget {
                _ = await selectPane(context, cancellation)
            } else if context.terminalTab != nil
                        || (!context.isInsideMultiplexer
                            && (TerminalAutomation.supportedBundleIdentifiers.contains(bundleID)
                                || (context.tty != nil && mayBeEditor(bundleID)))) {
                // Only the terminal that hosted the session is asked, and
                // its answer never decides whether the app comes forward.
                _ = await selectTab(task, host, cancellation)
            }
        }
        guard !cancellation.isCancelled, !Task.isCancelled else { return false }
        return activateHost(host)
    }

    /// Called only by an explicit native-approval recovery click. A closed
    /// Desktop app must open normally instead of sending the user to a terminal.
    /// No session URL, launch argument or vendor operation is constructed.
    @MainActor
    static func openNativeApp(for source: String) async -> Bool {
        let workspace = NSWorkspace.shared
        let apps = workspace.runningApplications
        return await openNativeApp(
            for: source,
            runningBundleIdentifiers: Set(apps.compactMap(\.bundleIdentifier)),
            activateRunning: { candidate in
                guard let app = apps.first(where: { $0.bundleIdentifier == candidate }) else { return false }
                return activate(app)
            },
            installedApplication: { workspace.urlForApplication(withBundleIdentifier: $0) },
            bundleIdentifier: { Bundle(url: $0)?.bundleIdentifier },
            openInstalled: { url, candidate in
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                configuration.createsNewApplicationInstance = false
                do {
                    let app = try await workspace.openApplication(at: url, configuration: configuration)
                    return !app.isTerminated && app.bundleIdentifier == candidate
                } catch {
                    return false
                }
            }
        )
    }

    /// Narrow injection seam: offline checks can exercise launch completion
    /// without closing, opening or activating a user's real application.
    @MainActor
    static func openNativeApp(
        for source: String,
        runningBundleIdentifiers: Set<String>,
        activateRunning: @MainActor (String) -> Bool,
        installedApplication: @MainActor (String) -> URL?,
        bundleIdentifier: @MainActor (URL) -> String?,
        openInstalled: @MainActor (URL, String) async -> Bool
    ) async -> Bool {
        guard !Task.isCancelled,
              let descriptor = LocalAgentRegistry.descriptor(for: source) else { return false }
        // Only the registry's native apps are candidates. Terminal hints and
        // task-provided paths cannot select an application for this action.
        if let candidate = descriptor.appCandidates.first(where: runningBundleIdentifiers.contains) {
            return activateRunning(candidate)
        }
        for candidate in descriptor.appCandidates {
            guard let url = installedApplication(candidate), url.isFileURL,
                  url.pathExtension.lowercased() == "app",
                  bundleIdentifier(url) == candidate else { continue }
            guard !Task.isCancelled else { return false }
            // Await the actual Launch Services result; an enqueued request is
            // not sufficient evidence to hide the user's recovery card.
            return await openInstalled(url, candidate)
        }
        return false
    }

    /// Cooperative activation (macOS 14+): Dev Island is the active app at
    /// this point, because the click that asked for the jump activated it,
    /// so it yields to the host first and asks the host to take activation
    /// from it. A plain `activate()` is only honoured when the system feels
    /// like it; the fallback keeps older behaviour.
    @MainActor
    private static func activate(_ app: NSRunningApplication) -> Bool {
        NSApplication.shared.yieldActivation(to: app)
        if app.activate(from: NSRunningApplication.current, options: []) {
            return true
        }
        return app.activate()
    }
}
