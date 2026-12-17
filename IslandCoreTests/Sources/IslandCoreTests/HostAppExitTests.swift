import Foundation
import XCTest
@testable import IslandCore

/// A session that lives in a desktop app ends when that app quits, as its
/// missing session-end event would have ended it; nothing else does.
final class HostAppExitPolicyTests: XCTestCase {
    private let claudeApp = "com.anthropic.claudefordesktop"
    private let terminal = "com.mitchellh.ghostty"

    private func task(_ id: String, source: String = "claude-code", status: TaskStatus = .running,
                      context: SessionJumpContext?) -> AgentTask {
        AgentTask(id: id, source: source, title: "app", status: status, createdAt: .distantPast,
                  updatedAt: .distantPast, taskURL: "", jumpContext: context)
    }

    func testOnlySessionsThatLiveInTheAppThatQuitEnd() {
        let inApp = task("in-app", context: SessionJumpContext(terminalBundleIdentifier: claudeApp))
        let finishedInApp = task("done-in-app", status: .completed,
                                 context: SessionJumpContext(terminalBundleIdentifier: claudeApp))
        let inTerminal = task("in-terminal", context: SessionJumpContext(terminalBundleIdentifier: terminal,
                                                                         tty: "/dev/ttys004"))
        let withDevice = task("app-with-tty", context: SessionJumpContext(terminalBundleIdentifier: claudeApp,
                                                                         tty: "/dev/ttys005"))
        let inTmux = task("tmux", context: SessionJumpContext(terminalBundleIdentifier: claudeApp,
            tmuxEnvironment: "/private/tmp/tmux-501/default,123,0", tmuxPane: "%1"))
        let unknownHost = task("no-host", context: nil)
        let all = [inApp, finishedInApp, inTerminal, withDevice, inTmux, unknownHost]

        XCTAssertEqual(HostAppExitPolicy.hookSessions(endedByExitOf: claudeApp, tasks: all, pending: []).map(\.id),
                       ["in-app", "done-in-app"], "running or resting, the app's own sessions leave with it")
        XCTAssertTrue(HostAppExitPolicy.hookSessions(endedByExitOf: terminal, tasks: all, pending: []).isEmpty,
                      "a session with a terminal device is asked through that device, not ended on a guess")
        XCTAssertTrue(HostAppExitPolicy.hookSessions(endedByExitOf: "com.apple.Safari", tasks: all, pending: []).isEmpty)
        XCTAssertTrue(HostAppExitPolicy.hookSessions(endedByExitOf: "", tasks: all, pending: []).isEmpty)
        XCTAssertEqual(HostAppExitPolicy.hookSessions(endedByExitOf: claudeApp, tasks: all,
                                                      pending: [inApp.identity]).map(\.id), ["done-in-app"],
                       "a session with a request still waiting is never ended this way")
    }

    func testCodexDesktopSessionsEndOnlyWithCodexsDesktopApp() {
        let ids: Set<String> = ["a", "b"]
        XCTAssertEqual(HostAppExitPolicy.codexDesktopSessions(endedByExitOf: "com.openai.codex",
                                                              desktopSessionIDs: ids, pending: []), ids)
        XCTAssertTrue(HostAppExitPolicy.codexDesktopSessions(endedByExitOf: terminal,
                                                             desktopSessionIDs: ids, pending: []).isEmpty)
        XCTAssertEqual(HostAppExitPolicy.codexDesktopSessions(endedByExitOf: "com.openai.codex",
            desktopSessionIDs: ids, pending: [TaskIdentity(source: "codex", id: "a")]), ["b"])
    }

    func testOnlyTheDesktopAppsOwnSessionsAreMarkedAsItsOwn() {
        func observation(originator: String) -> CodexSessionObservation? {
            var parser = CodexSessionLogParser()
            let formatter = ISO8601DateFormatter()
            func line(_ type: String, _ offset: TimeInterval, _ payload: [String: Any]) -> Data {
                try! JSONSerialization.data(withJSONObject: ["type": type,
                    "timestamp": formatter.string(from: Date(timeIntervalSince1970: 1_788_696_000 + offset)),
                    "payload": payload])
            }
            parser.consume(line: line("session_meta", 0, ["id": "session-1", "cwd": "/Users/dev/app",
                                                          "source": "vscode", "originator": originator]))
            parser.consume(line: line("event_msg", 1, ["type": "task_started", "turn_id": "turn-1"]))
            return parser.observation
        }
        XCTAssertEqual(observation(originator: "Codex Desktop")?.isDesktopApp, true)
        XCTAssertEqual(observation(originator: "codex-tui")?.isDesktopApp, false)
        XCTAssertEqual(observation(originator: "codex_exec")?.isDesktopApp, false)
    }
}

@MainActor
final class HostAppExitStoreTests: XCTestCase {
    private let claudeApp = "com.anthropic.claudefordesktop"
    private let session = "44444444-4444-4444-8444-444444444444"

    private func prompt(host: String?, tty: String? = nil) -> LocalAgentEvent {
        LocalAgentEvent(sessionId: session, cwd: "/Users/dev/app",
                        jumpContext: SessionJumpContext(terminalBundleIdentifier: host, tty: tty),
                        action: .running)
    }

    func testTheAppsSessionEndsAfterTheGracePeriodUnlessTheAppIsBack() async {
        // Gone for good: the session leaves.
        var store = TaskStore.localHookFixture(sources: ["claude-code"])
        await store.ingestLocalAgentEvent(source: "claude-code", event: prompt(host: claudeApp))
        XCTAssertEqual(store.tasks.map(\.id), [session])
        store.hostApplicationDidTerminate(bundleIdentifier: claudeApp, gracePeriod: 0, isRunning: { _ in false })
        await store.pendingHostExitCheck(for: claudeApp)?.value
        XCTAssertTrue(store.tasks.isEmpty, "the app quit and stayed gone")
        _ = await store.shutdown()

        // Back within the grace period (an update, a restart): it stays.
        store = TaskStore.localHookFixture(sources: ["claude-code"])
        await store.ingestLocalAgentEvent(source: "claude-code", event: prompt(host: claudeApp))
        store.hostApplicationDidTerminate(bundleIdentifier: claudeApp, gracePeriod: 0, isRunning: { _ in true })
        await store.pendingHostExitCheck(for: claudeApp)?.value
        XCTAssertEqual(store.tasks.map(\.id), [session], "the app is running again")

        store.hostApplicationDidTerminate(bundleIdentifier: claudeApp, gracePeriod: 30, isRunning: { _ in false })
        XCTAssertNotNil(store.pendingHostExitCheck(for: claudeApp))
        store.hostApplicationDidLaunch(bundleIdentifier: claudeApp)
        XCTAssertNil(store.pendingHostExitCheck(for: claudeApp), "its relaunch calls the check off")
        XCTAssertEqual(store.tasks.map(\.id), [session])
        _ = await store.shutdown()
    }

    func testOtherAppsAndTerminalSessionsAreLeftAlone() async {
        let store = TaskStore.localHookFixture(sources: ["claude-code"])
        await store.ingestLocalAgentEvent(source: "claude-code",
                                          event: prompt(host: "com.mitchellh.ghostty", tty: "/dev/ttys004"))
        store.hostApplicationDidTerminate(bundleIdentifier: "com.mitchellh.ghostty", gracePeriod: 0,
                                          isRunning: { _ in false })
        XCTAssertNil(store.pendingHostExitCheck(for: "com.mitchellh.ghostty"),
                     "a terminal session is not this check's to end")
        store.hostApplicationDidTerminate(bundleIdentifier: "com.apple.Safari", gracePeriod: 0,
                                          isRunning: { _ in false })
        XCTAssertNil(store.pendingHostExitCheck(for: "com.apple.Safari"), "an app that hosts no session is not waited on")
        await store.endSessions(hostedBy: "com.mitchellh.ghostty")
        XCTAssertEqual(store.tasks.map(\.id), [session])
        _ = await store.shutdown()
    }

    func testASessionWithARequestWaitingIsNeverEndedThisWay() async throws {
        let store = TaskStore.localHookFixture(sources: ["claude-code"])
        await store.ingestLocalAgentEvent(source: "claude-code", event: prompt(host: claudeApp))
        let request = AgentActionRequest(source: "claude-code", sessionId: session, kind: .permission,
                                         title: "Approve Bash", message: "ls")
        let pending = Task { await store.awaitActionResponse(for: request) }
        for _ in 0..<200 where !store.pendingActionRequests.contains(where: { $0.id == request.id }) {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        await store.endSessions(hostedBy: claudeApp)
        XCTAssertEqual(store.tasks.map(\.id), [session], "the request still waits on the user")
        XCTAssertTrue(store.respond(to: request.id, decision: .deny))
        _ = await pending.value
        // Answered, with no event since: the app quitting now ends it.
        await store.endSessions(hostedBy: claudeApp)
        XCTAssertTrue(store.tasks.isEmpty)
        _ = await store.shutdown()
    }

    func testASessionWhoseCardWentWithTheAppDoesNotStayWaiting() async throws {
        let store = TaskStore.localHookFixture(sources: ["claude-code"])
        await store.ingestLocalAgentEvent(source: "claude-code", event: prompt(host: claudeApp))
        let request = AgentActionRequest(source: "claude-code", sessionId: session, kind: .permission,
                                         title: "Approve Bash", message: "ls")
        let pending = Task { await store.awaitActionResponse(for: request) }
        for _ in 0..<200 where store.pendingActionRequests.isEmpty {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        pending.cancel()
        _ = await pending.value
        XCTAssertEqual(store.tasks.map(\.status), [.waiting])
        await store.endSessions(hostedBy: claudeApp)
        XCTAssertTrue(store.tasks.isEmpty, "nothing is left to answer it")
        _ = await store.shutdown()
    }

    func testCodexDesktopSessionsLeaveWithTheAppAndReturnIfItGoesOn() async throws {
        let fixture = try CodexChecklistConfigurationFile(base:
            Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down) - 90))
        defer { fixture.remove() }
        try fixture.append(fixture.record("session_meta", at: 0, ["id": "configuration-session",
            "source": "vscode", "originator": "Codex Desktop"]))
        try fixture.append(fixture.start(at: 1))
        let store = TaskStore.codexSessionMonitorFixture()
        let monitor = CodexSessionLogMonitor(root: fixture.root)
        _ = await store.pollCodexSessionMonitorForTesting(monitor, now: fixture.date(3),
            isInitialSnapshot: true, restoringBefore: fixture.date(0))
        XCTAssertEqual(store.tasks.map(\.id), ["configuration-session"])

        await store.endSessions(hostedBy: "com.apple.Safari")
        XCTAssertEqual(store.tasks.count, 1, "another app quitting ends nothing")
        store.hostApplicationDidTerminate(bundleIdentifier: "com.openai.codex", gracePeriod: 0,
                                          isRunning: { _ in false })
        await store.pendingHostExitCheck(for: "com.openai.codex")?.value
        XCTAssertTrue(store.tasks.isEmpty, "the desktop app quit: its session leaves the island")

        _ = await store.pollCodexSessionMonitorForTesting(monitor, now: fixture.date(4), restoringBefore: fixture.date(0))
        XCTAssertTrue(store.tasks.isEmpty, "what the log recorded before the quit does not bring it back")

        // The app is opened again and the session goes on: a record written
        // after the quit shows it again.
        try fixture.append(fixture.start(at: 200, turn: "turn-2"))
        _ = await store.pollCodexSessionMonitorForTesting(monitor, now: fixture.date(201), restoringBefore: fixture.date(0))
        XCTAssertEqual(store.tasks.map(\.id), ["configuration-session"])
        XCTAssertEqual(store.tasks.first?.status, .running)
        _ = await store.shutdown()
    }
}
