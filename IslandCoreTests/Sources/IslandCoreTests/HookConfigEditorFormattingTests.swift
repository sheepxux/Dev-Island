import Foundation
import XCTest
@testable import IslandCore

/// The JSON editor re-emits the whole document, so the parts of the user's
/// file it cannot preserve structurally must at least survive as text: path
/// slashes stay literal and the final newline follows the original.
final class HookConfigEditorFormattingTests: XCTestCase {
    private var directory: URL!
    private var configURL: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dev-island-json-format-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        configURL = directory.appendingPathComponent("settings.json")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testOnlyCommandsDevIslandWroteAreItsOwn() {
        let marker = "/hooks/claude-code"
        for own in [
            "\"/Users/dev/Library/Application Support/Dev Island/dev-island-hook\" --route /hooks/claude-code --event Stop --port 7824",
            "curl -sf -m 2 -X POST http://127.0.0.1:7823/hooks/claude-code -H 'Content-Type: application/json'",
            "curl http://127.0.0.1:9999/hooks/claude-code",
        ] { XCTAssertTrue(HookConfigEditor.isManagedCommand(own, marker: marker), own) }
        for users in [
            "~/.claude/hooks/claude-code-notify.sh", "/Users/dev/.claude/hooks/claude-code", "bash ./hooks/claude-code stop",
            "curl http://127.0.0.1:9999/hooks/claude-code-mirror", "curl https://example.com/hooks/claude-code",
            "curl http://127.0.0.1:/hooks/claude-code", "notify --route /hooks/claude-code/extra", "",
        ] { XCTAssertFalse(HookConfigEditor.isManagedCommand(users, marker: marker), users) }
    }

    func testTheUsersOwnScriptInAHooksFolderSurvivesConnectUpdateAndDisconnect() throws {
        let script = "~/.claude/hooks/claude-code-notify.sh"
        try Data(#"{"hooks":{"Stop":[{"matcher":"","hooks":[{"type":"command","command":"\#(script)"}]}]}}"#.utf8)
            .write(to: configURL)
        let original = try JSONSerialization.jsonObject(with: Data(contentsOf: configURL)) as? NSDictionary
        let installer = LocalHooksInstaller(.claudeCode)
        XCTAssertFalse(installer.hasManagedEntries(configURL: configURL))
        for port in [7_830, 7_824] {
            try installer.install(configURL: configURL, port: port)
            XCTAssertTrue(try String(contentsOf: configURL, encoding: .utf8).contains(script))
        }
        XCTAssertTrue(installer.isInstalled(configURL: configURL))
        try installer.uninstall(configURL: configURL)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(contentsOf: configURL)) as? NSDictionary, original)
        XCTAssertFalse(installer.hasManagedEntries(configURL: configURL))
    }

    func testInstallAndUninstallKeepUserSlashesLiteralAndTheTrailingNewline() throws {
        let userConfig = """
        {
          "hooks" : {
            "Stop" : [
              {
                "hooks" : [
                  {
                    "command" : "/usr/local/bin/notify --project ~/Code/app",
                    "type" : "command"
                  }
                ],
                "matcher" : ""
              }
            ]
          },
          "model" : "opus"
        }

        """
        try Data(userConfig.utf8).write(to: configURL)

        try LocalHooksInstaller(.claudeCode).install(configURL: configURL)
        let installed = try String(contentsOf: configURL, encoding: .utf8)
        XCTAssertFalse(installed.contains("\\/"), "user and managed paths must stay readable")
        XCTAssertTrue(installed.contains("/usr/local/bin/notify --project ~/Code/app"))
        XCTAssertTrue(installed.contains(LocalAgentDescriptor.claudeCode.endpointPath))
        XCTAssertTrue(installed.hasSuffix("}\n"), "the original file ended with a newline")
        XCTAssertFalse(installed.hasSuffix("\n\n"))

        try LocalHooksInstaller(.claudeCode).uninstall(configURL: configURL)
        XCTAssertEqual(try Data(contentsOf: configURL), Data(userConfig.utf8),
            "removing our hooks returns the user's sorted, pretty-printed file byte for byte")
    }

    func testFileWithoutTrailingNewlineStaysThatWay() throws {
        try Data(#"{"model":"opus"}"#.utf8).write(to: configURL)

        try LocalHooksInstaller(.codex).install(configURL: configURL)
        let installed = try Data(contentsOf: configURL)
        XCTAssertEqual(installed.last, UInt8(ascii: "}"))

        try LocalHooksInstaller(.codex).uninstall(configURL: configURL)
        XCTAssertEqual(try Data(contentsOf: configURL).last, UInt8(ascii: "}"))
    }

    func testManagedEntriesAreStillRecognizedInFilesWrittenByOlderReleases() throws {
        // Earlier releases wrote `\/` into every managed command. Those files
        // must still read as connected so Settings offers Update, not Enable.
        let legacy = #"{"hooks":{"Stop":[{"hooks":[{"command":"curl http:\/\/127.0.0.1:7823\#(LocalAgentDescriptor.codex.endpointPath.replacingOccurrences(of: "/", with: "\\/"))","type":"command"}]}]}}"#
        try Data(legacy.utf8).write(to: configURL)

        XCTAssertTrue(LocalHooksInstaller(.codex).hasManagedEntries(configURL: configURL))
        try LocalHooksInstaller(.codex).uninstall(configURL: configURL)
        XCTAssertFalse(LocalHooksInstaller(.codex).hasManagedEntries(configURL: configURL))
    }
}
