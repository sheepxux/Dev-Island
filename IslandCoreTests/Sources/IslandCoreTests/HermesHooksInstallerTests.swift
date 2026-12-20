import Foundation
import XCTest
@testable import IslandCore

final class HermesHooksInstallerTests: XCTestCase {
    // Keep the retired exact YAML contract executable for migration fixtures.
    private static let legacyDescriptor = LocalAgentDescriptor(
        source: "hermes", displayName: "Hermes Agent", settingsSubtitle: "Legacy fixture",
        releaseStage: .preview, hookActivationRequirement: .reviewInAgent(command: "legacy"),
        configPath: "~/.hermes/config.yaml", hookEvents: LocalAgentDescriptor.hermes.hookEvents,
        hookEntryStyle: .yamlEventLists, appCandidates: [], usesTerminalFallback: true,
        hookCommandRenderer: { LocalAgentDescriptor.hermesHookCommand(event: $0, port: $1) },
        decodeEvent: LocalAgentDescriptor.hermes.decodeEvent
    )
    private let installer = LocalHooksInstaller(HermesHooksInstallerTests.legacyDescriptor)
    private var directory: URL!
    private var config: URL { directory.appendingPathComponent("config.yaml") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("hermes-hooks-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func write(_ text: String) throws { try Data(text.utf8).write(to: config) }
    private func read() throws -> String { try String(contentsOf: config, encoding: .utf8) }

    func testCommandMatchesHermesNonShellArgvContract() {
        XCTAssertEqual(installer.hookCommand(for: "pre_llm_call"),
            "/bin/sh -c '\"${HOME}/Library/Application Support/island-app/bin/dev-island-hook\" --route /hooks/hermes --event pre_llm_call --port 7824 || true'")
        XCTAssertTrue(installer.hookCommand().hasPrefix("/bin/sh -c '"))
    }

    func testNewConfigInstallIsIdempotentAndReportsConfigured() throws {
        XCTAssertFalse(installer.isInstalled(configURL: config))
        try installer.install(configURL: config)
        let first = try read()
        XCTAssertTrue(installer.isInstalled(configURL: config))
        XCTAssertFalse(installer.requiresUpdate(configURL: config))
        try installer.install(configURL: config)
        XCTAssertEqual(try read(), first)
        let health = LocalAgentHookDiagnostics.snapshot(descriptors: [Self.legacyDescriptor], configURLsBySource: ["hermes": config])
        XCTAssertEqual(health.agents.first?.state, .configured)
        XCTAssertEqual(health.connectedCount, 0)
        XCTAssertFalse(first.contains("hooks_auto_accept"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("shell-hooks-allowlist.json").path))
        try installer.uninstall(configURL: config)
        XCTAssertEqual(try read(), "")
    }

    func testExistingYAMLCommentsAndUserHooksSurviveByteForByte() throws {
        let original = """
        # User configuration: 中文 and comments stay exact
        model: "vendor/model" # keep
        hooks:
          # My observer
          pre_llm_call:
            - command: '/usr/local/bin/my-observer --flag'
              timeout: 12
              future: true
          outbound:
            - url: 'https://example.invalid/hook'
              events: [on_session_end]
          output_spill:
            enabled: false
        extra:
          notes: |
            hooks: this is a string
            pre_llm_call: not a real event
        """ + "\n"
        try write(original)
        try installer.install(configURL: config)
        XCTAssertTrue(installer.isInstalled(configURL: config))
        XCTAssertTrue(try read().contains("/usr/local/bin/my-observer"))
        try installer.uninstall(configURL: config)
        XCTAssertEqual(try read(), original)
    }

    func testNoTrailingNewlineIsRestoredExactly() throws {
        let original = "model: 'α-model' # no newline"
        try write(original)
        try installer.install(configURL: config)
        XCTAssertTrue(installer.isInstalled(configURL: config))
        try installer.uninstall(configURL: config)
        XCTAssertEqual(try read(), original)
    }

    func testCRLFOutsideManagedBlocksSurvivesExactly() throws {
        let original = "model: test\r\nhooks:\r\n  pre_llm_call:\r\n    - command: 'user-hook'\r\n"
        try write(original)
        try installer.install(configURL: config)
        try installer.uninstall(configURL: config)
        XCTAssertEqual(try read(), original)
    }

    func testStalePortCanBeUpgradedWithoutChangingUserData() throws {
        try write("model: test\n")
        try installer.install(configURL: config, port: 7830)
        XCTAssertFalse(installer.isInstalled(configURL: config))
        XCTAssertTrue(installer.requiresUpdate(configURL: config))
        try installer.install(configURL: config)
        XCTAssertTrue(installer.isInstalled(configURL: config))
        try installer.uninstall(configURL: config)
        XCTAssertEqual(try read(), "model: test\n")
    }

    func testAmbiguousOrUnsupportedYAMLIsNeverChanged() throws {
        let fixtures = [
            "hooks:\n  pre_llm_call: []\n", "hooks: {}\n", "hooks: null\n",
            "hooks:\n  pre_llm_call: []\nhooks: {}\n",
            "defaults: &defaults {model: x}\ncopy: *defaults\n",
            "object: !python/object:danger {}\n", "? [complex, key]\n: value\n",
            "model: [unterminated\n", "---\nmodel: one\n---\nmodel: two\n",
            "model: one\n...\n", "hooks:\n  pre_llm_call:\n    - command: \"echo --route /hooks/hermes\"\n",
        ]
        for original in fixtures {
            try write(original)
            XCTAssertThrowsError(try installer.install(configURL: config), original)
            XCTAssertEqual(try read(), original)
        }
    }

    func testEditedOwnedBlockIsNeverDeletedOrRepaired() throws {
        try installer.install(configURL: config)
        let changed = try read().replacingOccurrences(of: "timeout: 5", with: "timeout: 5\n      user_owned: true")
        try write(changed)
        XCTAssertFalse(installer.isInstalled(configURL: config))
        XCTAssertTrue(installer.requiresUpdate(configURL: config))
        XCTAssertThrowsError(try installer.uninstall(configURL: config))
        XCTAssertThrowsError(try installer.install(configURL: config))
        XCTAssertEqual(try read(), changed)
    }

    func testMarkerLookingScalarIsNeverMistakenForOwnedComment() throws {
        try installer.install(configURL: config)
        let managed = try read().split(separator: "\n").map { "  " + $0 }.joined(separator: "\n")
        let original = "notes: |\n" + managed + "\n"
        try write(original)
        XCTAssertThrowsError(try installer.uninstall(configURL: config))
        XCTAssertThrowsError(try installer.install(configURL: config))
        XCTAssertEqual(try read(), original)
    }

    func testBrokenManagedMarkerStaysUpdateRequiredAndRefusesWrite() throws {
        try installer.install(configURL: config)
        let changed = try read().replacingOccurrences(of: "# Dev Island Hermes end /hooks/hermes", with: "# missing end /hooks/hermes")
        try write(changed)
        XCTAssertFalse(installer.isInstalled(configURL: config))
        XCTAssertTrue(installer.requiresUpdate(configURL: config))
        XCTAssertThrowsError(try installer.uninstall(configURL: config))
        XCTAssertEqual(try read(), changed)
    }

    func testSymlinkDestinationIsNotMutated() throws {
        let target = directory.appendingPathComponent("user.yaml")
        try Data("model: mine\n".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: config, withDestinationURL: target)
        XCTAssertThrowsError(try installer.install(configURL: config))
        XCTAssertEqual(try String(contentsOf: target), "model: mine\n")
    }

    func testPreparedUninstallSupportsTransactionalMaintenance() throws {
        let original = "model: keep\n"
        try write(original)
        try installer.install(configURL: config)
        let installed = try Data(contentsOf: config)
        let prepared = try installer.preparedUninstall(from: installed, at: config)
        guard case .replace(let data) = prepared else { return XCTFail("Expected replacement") }
        XCTAssertEqual(data, Data(original.utf8))
        XCTAssertEqual(try Data(contentsOf: config), installed)
    }

    func testMixedJSONAndYAMLDisconnectRollsBackOnWriteFailure() throws {
        enum Failure: Error { case injected }
        let claude = directory.appendingPathComponent("claude.json")
        try LocalHooksInstaller(.claudeCode).install(configURL: claude)
        try installer.install(configURL: config)
        let claudeBefore = try Data(contentsOf: claude)
        let hermesBefore = try Data(contentsOf: config)
        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: [.claudeCode, Self.legacyDescriptor],
            configURLsBySource: ["claude-code": claude, "hermes": config],
            beforeWrite: { _, _, index in if index == 1 { throw Failure.injected } }
        ))
        XCTAssertEqual(try Data(contentsOf: claude), claudeBefore)
        XCTAssertEqual(try Data(contentsOf: config), hermesBefore)
    }

    func testMalformedYAMLStopsDisconnectBeforeAnyJSONWrite() throws {
        let claude = directory.appendingPathComponent("claude.json")
        try LocalHooksInstaller(.claudeCode).install(configURL: claude)
        let before = try Data(contentsOf: claude)
        try write("hooks: [invalid # /hooks/hermes")
        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: [.claudeCode, Self.legacyDescriptor],
            configURLsBySource: ["claude-code": claude, "hermes": config]
        ))
        XCTAssertEqual(try Data(contentsOf: claude), before)
        XCTAssertEqual(try read(), "hooks: [invalid # /hooks/hermes")
    }

    func testCompletePinnedOfficialConfigRoundTripsByteForByte() throws {
        // Repository fixture, excluded from the app; provenance is in
        // docs/hermes-hooks-notes.md and its upstream MIT notice is adjacent.
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/Hermes/config.yaml")
        let original = try Data(contentsOf: fixture)
        try original.write(to: config)
        try installer.install(configURL: config)
        XCTAssertTrue(installer.isInstalled(configURL: config))
        let health = LocalAgentHookDiagnostics.snapshot(descriptors: [Self.legacyDescriptor], configURLsBySource: ["hermes": config])
        XCTAssertEqual(health.agents.first?.state, .configured)
        try installer.uninstall(configURL: config)
        XCTAssertEqual(try Data(contentsOf: config), original)
    }

    func testHermesArgvContractExecutesWithSpacesAndShellCharactersInHome() throws {
        let python = "/usr/bin/python3"
        guard FileManager.default.isExecutableFile(atPath: python) else {
            throw XCTSkip("Python is only used to emulate the pinned Hermes argv contract")
        }
        let fakeHome = directory.appendingPathComponent("home spaces $(untouched) ' 中文")
        let launcher = fakeHome.appendingPathComponent(LocalHookLauncher.relativePath)
        try FileManager.default.createDirectory(at: launcher.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n[ \"$1\" = --route ] && [ \"$2\" = /hooks/hermes ] || exit 99\n/bin/cat\nexit 42\n".utf8).write(to: launcher)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: launcher.path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = ["-c", """
        import os, shlex, subprocess, sys
        # The reviewed POSIX Hermes shell_hooks._spawn argv preparation.
        argv = shlex.split(os.path.expanduser(sys.argv[1]))
        p = subprocess.run(argv, input=b'{"fixture":true}', capture_output=True, timeout=5)
        assert p.returncode == 0, p.returncode
        assert p.stdout == b'{"fixture":true}', p.stdout
        assert p.stderr == b'', p.stderr
        # A failed or missing launcher must not fail the Hermes turn.
        os.unlink(os.path.join(os.environ["HOME"], "Library/Application Support/island-app/bin/dev-island-hook"))
        missing = subprocess.run(argv, input=b'{}', capture_output=True, timeout=5)
        assert missing.returncode == 0, missing.returncode
        assert missing.stdout == b'', missing.stdout
        """, installer.hookCommand(for: "pre_llm_call")]
        process.environment = ["HOME": fakeHome.path, "PATH": "/usr/bin:/bin"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0,
            String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }
}
