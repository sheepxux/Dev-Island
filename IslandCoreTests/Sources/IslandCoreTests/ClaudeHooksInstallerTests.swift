import XCTest
import Foundation
@testable import IslandCore

final class ClaudeHooksInstallerTests: XCTestCase {

    private var tempDir: URL!
    private var settingsURL: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("island-hooks-\(UUID().uuidString)")
        settingsURL = tempDir.appendingPathComponent("settings.json")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func readRoot() throws -> [String: Any] {
        let data = try Data(contentsOf: settingsURL)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: - Tests

    func testInstallIntoMissingFile() throws {
        XCTAssertFalse(ClaudeHooksInstaller.isInstalled(settingsURL: settingsURL))
        try ClaudeHooksInstaller.install(settingsURL: settingsURL)
        XCTAssertTrue(ClaudeHooksInstaller.isInstalled(settingsURL: settingsURL))

        let hooks = try XCTUnwrap(try readRoot()["hooks"] as? [String: Any])
        XCTAssertEqual(Set(hooks.keys), Set(ClaudeHooksInstaller.events))
    }

    func testInstallPreservesExistingSettingsAndHooks() throws {
        let existing: [String: Any] = [
            "model": "opus",
            "hooks": [
                "Stop": [
                    ["matcher": "", "hooks": [["type": "command", "command": "terminal-notifier -message done"]]]
                ]
            ],
        ]
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: existing).write(to: settingsURL)

        try ClaudeHooksInstaller.install(settingsURL: settingsURL)

        let root = try readRoot()
        XCTAssertEqual(root["model"] as? String, "opus")
        let stopGroups = try XCTUnwrap((root["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])
        XCTAssertEqual(stopGroups.count, 2)  // user's + ours
        let commands = stopGroups.flatMap { ($0["hooks"] as? [[String: Any]]) ?? [] }
            .compactMap { $0["command"] as? String }
        XCTAssertTrue(commands.contains { $0.contains("terminal-notifier") })
        XCTAssertTrue(commands.contains { $0.contains("/hooks/claude-code") })
    }

    func testInstallIsIdempotent() throws {
        try ClaudeHooksInstaller.install(settingsURL: settingsURL)
        try ClaudeHooksInstaller.install(settingsURL: settingsURL)

        let hooks = try XCTUnwrap(try readRoot()["hooks"] as? [String: Any])
        let passiveGroups = LocalAgentDescriptor.claudeCode.passiveHookGroups
        for event in ClaudeHooksInstaller.events {
            let groups = try XCTUnwrap(hooks[event] as? [[String: Any]])
            let expected = 1 + passiveGroups.filter { $0.event == event }.count
            XCTAssertEqual(groups.count, expected, "duplicate group for \(event)")
        }
    }

    func testUninstallRemovesOnlyOurs() throws {
        let existing: [String: Any] = [
            "hooks": [
                "Stop": [
                    ["matcher": "", "hooks": [["type": "command", "command": "terminal-notifier -message done"]]]
                ]
            ]
        ]
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: existing).write(to: settingsURL)

        try ClaudeHooksInstaller.install(settingsURL: settingsURL)
        try ClaudeHooksInstaller.uninstall(settingsURL: settingsURL)

        XCTAssertFalse(ClaudeHooksInstaller.isInstalled(settingsURL: settingsURL))
        let hooks = try XCTUnwrap(try readRoot()["hooks"] as? [String: Any])
        // The user's Stop hook survives; our event keys are gone entirely.
        XCTAssertEqual(Set(hooks.keys), ["Stop"])
        let stopGroups = try XCTUnwrap(hooks["Stop"] as? [[String: Any]])
        XCTAssertEqual(stopGroups.count, 1)
    }

    func testUninstallFromCleanInstallRemovesHooksKey() throws {
        try ClaudeHooksInstaller.install(settingsURL: settingsURL)
        try ClaudeHooksInstaller.uninstall(settingsURL: settingsURL)
        XCTAssertNil(try readRoot()["hooks"])
    }

    func testHookCommandNeverFailsTheTurn() {
        // The trailing `|| true` is a hard requirement: a dead Dev Island
        // must never surface as a hook error inside Claude Code.
        XCTAssertTrue(ClaudeHooksInstaller.hookCommand().hasSuffix("|| true"))
        XCTAssertTrue(ClaudeHooksInstaller.hookCommand().hasPrefix(LocalHookLauncher.shellPath))
        XCTAssertTrue(LocalHooksInstaller.launcherScript().contains("send 2 >/dev/null 2>&1 || true"))
    }

    func testPermissionRequestIsSynchronousAndKeepsStdout() {
        let command = LocalHooksInstaller(.claudeCode)
            .hookCommand(for: "PermissionRequest")
        XCTAssertTrue(command.contains("--route /hooks/claude-code --event PermissionRequest --port 7824"))
        XCTAssertTrue(command.hasSuffix("|| true"))
        let script = LocalHooksInstaller.launcherScript()
        XCTAssertTrue(script.contains("/hooks/claude-code/PermissionRequest"), "waits for the decision")
        XCTAssertTrue(script.contains("ANSWER=$(printf '%s' \"$PAYLOAD\" | send \"$LEFT\" 2>/dev/null)"), "stdout carries the decision")
    }

    func testPermissionRequestWritesTimeoutAndStatus() throws {
        try ClaudeHooksInstaller.install(settingsURL: settingsURL)
        let hooks = try XCTUnwrap(try readRoot()["hooks"] as? [String: Any])
        let groups = try XCTUnwrap(hooks["PermissionRequest"] as? [[String: Any]])
        let handlers = try XCTUnwrap(groups.first?["hooks"] as? [[String: Any]])
        let handler = try XCTUnwrap(handlers.first)
        XCTAssertEqual(handler["timeout"] as? Int, 100)
        XCTAssertEqual(handler["statusMessage"] as? String, "Waiting for Dev Island")
    }

    func testInteractiveToolsHookIsMatcherScopedAndSynchronous() throws {
        try ClaudeHooksInstaller.install(settingsURL: settingsURL)
        let hooks = try XCTUnwrap(try readRoot()["hooks"] as? [String: Any])
        let groups = try XCTUnwrap(hooks["PreToolUse"] as? [[String: Any]])
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group["matcher"] as? String, "AskUserQuestion|ExitPlanMode")

        let handlers = try XCTUnwrap(group["hooks"] as? [[String: Any]])
        let handler = try XCTUnwrap(handlers.first)
        let command = try XCTUnwrap(handler["command"] as? String)
        XCTAssertTrue(command.contains("--route /hooks/claude-code --event PreToolUse --port 7824"))
        XCTAssertTrue(LocalHooksInstaller.launcherScript().contains("/hooks/claude-code/PreToolUse"))
        XCTAssertTrue(LocalHooksInstaller.launcherScript().contains(#"-H "X-Dev-Island-Agent-PID: ${PPID:-}""#),
                      "the launcher names the process it ran under, as a witness for the liveness sweep")
        XCTAssertEqual(handler["timeout"] as? Int, 100)
        XCTAssertEqual(handler["statusMessage"] as? String, "Waiting for Dev Island")
    }

    func testToolActivityHooksAreCatchAllAndFireAndForget() throws {
        try ClaudeHooksInstaller.install(settingsURL: settingsURL)
        let hooks = try XCTUnwrap(try readRoot()["hooks"] as? [String: Any])

        // PreToolUse keeps the synchronous matcher-scoped decision group and
        // gains a second passive group that sees every tool.
        let preGroups = try XCTUnwrap(hooks["PreToolUse"] as? [[String: Any]])
        XCTAssertEqual(preGroups.count, 2)
        let activityGroup = try XCTUnwrap(preGroups.last)
        XCTAssertEqual(activityGroup["matcher"] as? String, "")
        let activityHandlers = try XCTUnwrap(activityGroup["hooks"] as? [[String: Any]])
        let activityHandler = try XCTUnwrap(activityHandlers.first)
        let activityCommand = try XCTUnwrap(activityHandler["command"] as? String)
        XCTAssertTrue(activityCommand.contains("--route /hooks/claude-code --event PreToolUseActivity --port 7824"))
        XCTAssertTrue(activityCommand.hasSuffix("|| true"))
        XCTAssertNil(activityHandler["timeout"])
        XCTAssertNil(activityHandler["statusMessage"])

        let postGroups = try XCTUnwrap(hooks["PostToolUse"] as? [[String: Any]])
        XCTAssertEqual(postGroups.count, 1)
        XCTAssertEqual(postGroups[0]["matcher"] as? String, "")
        let postHandler = try XCTUnwrap((postGroups[0]["hooks"] as? [[String: Any]])?.first)
        XCTAssertTrue(try XCTUnwrap(postHandler["command"] as? String).contains("--event PostToolUse --port 7824"))
        XCTAssertNil(postHandler["timeout"])
        XCTAssertFalse(LocalAgentDescriptor.claudeCode.actionHookEvents.contains("PostToolUse"))

        // The launcher only waits for the exact synchronous route/event pairs;
        // both activity tokens fall into the two-second passive branch, and
        // every request tells the listener which branch sent it.
        let script = LocalHooksInstaller.launcherScript()
        let actionCase = try XCTUnwrap(script.components(separatedBy: "case \"$ROUTE/$EVENT\" in ").dropFirst().first)
        XCTAssertTrue(actionCase.contains("/hooks/claude-code/PreToolUse|"))
        XCTAssertFalse(actionCase.contains("/hooks/claude-code/PreToolUseActivity"))
        XCTAssertFalse(actionCase.contains("/hooks/claude-code/PostToolUse"))
        XCTAssertTrue(script.contains("-H \"X-Dev-Island-Hook-Mode: ${MODE}\""))
        XCTAssertTrue(script.contains("MODE=passive"))
        XCTAssertTrue(script.contains("MODE=action"))
    }

    func testInstallWithoutActivityGroupsIsPresentedAsUpdateAndUninstallRemovesBoth() throws {
        try ClaudeHooksInstaller.install(settingsURL: settingsURL)
        var root = try readRoot()
        var hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        var preGroups = try XCTUnwrap(hooks["PreToolUse"] as? [[String: Any]])
        preGroups.removeLast()
        hooks["PreToolUse"] = preGroups
        hooks.removeValue(forKey: "PostToolUse")
        root["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: root).write(to: settingsURL)

        let installer = LocalHooksInstaller(.claudeCode)
        XCTAssertFalse(installer.isInstalled(configURL: settingsURL))
        XCTAssertTrue(installer.requiresUpdate(configURL: settingsURL))

        try ClaudeHooksInstaller.install(settingsURL: settingsURL)
        XCTAssertTrue(installer.isInstalled(configURL: settingsURL))
        hooks = try XCTUnwrap(try readRoot()["hooks"] as? [String: Any])
        XCTAssertEqual((hooks["PreToolUse"] as? [[String: Any]])?.count, 2)

        try ClaudeHooksInstaller.uninstall(settingsURL: settingsURL)
        XCTAssertNil(try readRoot()["hooks"], "both PreToolUse groups and PostToolUse leave together")
    }

    func testUnscopedInteractiveToolsHookIsPresentedAsUpdate() throws {
        try ClaudeHooksInstaller.install(settingsURL: settingsURL)
        var root = try readRoot()
        var hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        var groups = try XCTUnwrap(hooks["PreToolUse"] as? [[String: Any]])
        groups[0]["matcher"] = ""
        hooks["PreToolUse"] = groups
        root["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: root).write(to: settingsURL)

        let installer = LocalHooksInstaller(.claudeCode)
        XCTAssertFalse(installer.isInstalled(configURL: settingsURL))
        XCTAssertTrue(installer.requiresUpdate(configURL: settingsURL))
    }

    func testPreviousManagedInstallIsPresentedAsAnUpdate() throws {
        try ClaudeHooksInstaller.install(settingsURL: settingsURL)
        var root = try readRoot()
        var hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        hooks.removeValue(forKey: "PermissionRequest")
        root["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: root).write(to: settingsURL)

        let installer = LocalHooksInstaller(.claudeCode)
        XCTAssertFalse(installer.isInstalled(configURL: settingsURL))
        XCTAssertTrue(installer.requiresUpdate(configURL: settingsURL))
    }

    func testSubagentHooksArePassiveAndOlderManagedInstallNeedsUpdate() throws {
        try ClaudeHooksInstaller.install(settingsURL: settingsURL)
        var root = try readRoot()
        var hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        for event in ["SubagentStart", "SubagentStop"] {
            let groups = try XCTUnwrap(hooks[event] as? [[String: Any]])
            let group = try XCTUnwrap(groups.first)
            XCTAssertEqual(group["matcher"] as? String, "")
            let handlers = try XCTUnwrap(group["hooks"] as? [[String: Any]])
            let handler = try XCTUnwrap(handlers.first)
            let command = try XCTUnwrap(handler["command"] as? String)
            XCTAssertTrue(command.contains("--event \(event)"))
            XCTAssertTrue(command.hasSuffix("|| true"))
            XCTAssertNil(handler["statusMessage"])
            XCTAssertFalse(LocalAgentDescriptor.claudeCode.actionHookEvents.contains(event))
            hooks.removeValue(forKey: event)
        }
        root["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: root).write(to: settingsURL)
        let installer = LocalHooksInstaller(.claudeCode)
        XCTAssertFalse(installer.isInstalled(configURL: settingsURL))
        XCTAssertTrue(installer.requiresUpdate(configURL: settingsURL))
        try ClaudeHooksInstaller.install(settingsURL: settingsURL)
        XCTAssertTrue(installer.isInstalled(configURL: settingsURL))
    }
}
