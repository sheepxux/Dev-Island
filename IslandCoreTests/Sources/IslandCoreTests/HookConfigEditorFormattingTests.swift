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
