import Foundation
import XCTest
@testable import IslandCore

final class OpenClawPluginPathEditorTests: XCTestCase {
    private let config = URL(fileURLWithPath: "/synthetic/home/.openclaw/openclaw.json")
    private let source = URL(fileURLWithPath: "/synthetic/home/.openclaw/hooks/dev-island", isDirectory: true)
    private let native = "/synthetic/external/DevIsland-OpenClaw-test/hooks/dev-island"
    private let scanner = "/synthetic/external/DevIsland-OpenClaw-test/hooks"

    func testMovePreservesAllConsentStatesAndUnrelatedArrayOrder() throws {
        for enabled in [false, true] {
            for conversation in [false, true] {
                var root = configuration()
                var plugins = try XCTUnwrap(root["plugins"] as? [String: Any])
                plugins["enabled"] = enabled
                plugins["allow"] = ["other", "dev-island"]
                plugins["deny"] = ["blocked", "dev-island"]
                plugins["entries"] = ["dev-island": ["enabled": enabled,
                    "hooks": ["allowConversationAccess": conversation], "config": ["user": "keep"]]]
                root["plugins"] = plugins
                let (updated, paths) = try move(root)
                let result = try object(updated)
                var expected = root
                plugins["load"] = ["paths": ["/first", native, "/last"], "watch": false]
                expected["plugins"] = plugins
                var hooks = try XCTUnwrap(expected["hooks"] as? [String: Any])
                var internalHooks = try XCTUnwrap(hooks["internal"] as? [String: Any])
                internalHooks["load"] = ["extraDirs": ["/first-hook", "/last-hook", scanner], "user": 7]
                hooks["internal"] = internalHooks; expected["hooks"] = hooks
                XCTAssertEqual(result as NSDictionary, expected as NSDictionary)
                XCTAssertTrue(paths.nativeReferenced)
                XCTAssertTrue(paths.scannerAdded)
            }
        }
    }

    func testMissingNativeDiscoveryIsNotIntroducedByMovingHookFiles() throws {
        let root: [String: Any] = ["plugins": ["entries": ["dev-island": ["enabled": false]]],
                                   "agents": ["defaults": ["model": "preserved"]]]
        let (updated, paths) = try move(root)
        let result = try object(updated)
        XCTAssertEqual(result["plugins"] as? NSDictionary, root["plugins"] as? NSDictionary)
        XCTAssertFalse(paths.nativeReferenced)
        XCTAssertTrue(paths.scannerAdded)
        XCTAssertEqual(try OpenClawPluginPathEditor.references(updated).native, [])
        XCTAssertEqual(try OpenClawPluginPathEditor.references(updated).scanners, [scanner])
    }

    func testExistingScannerDiscoveryRetainsItsOriginalPositionAndOwnership() throws {
        var root = configuration()
        root["hooks"] = ["internal": ["load": ["extraDirs": ["/before", scanner, "/after"]]]]
        let (updated, paths) = try move(root)
        XCTAssertFalse(paths.scannerAdded)
        XCTAssertEqual(try OpenClawPluginPathEditor.references(updated).scanners, ["/before", scanner, "/after"])
        let removed = try OpenClawPluginPathEditor.prepareRemoval(from: updated, configURL: config, paths: paths)
        XCTAssertEqual(try OpenClawPluginPathEditor.references(removed).scanners, ["/before", scanner, "/after"])
    }

    func testRemovalDeletesOnlyExactOwnedPathAdditionsAndPreservesUserOptions() throws {
        let (updated, paths) = try move(configuration())
        var root = try object(updated)
        var hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        var internalHooks = try XCTUnwrap(hooks["internal"] as? [String: Any])
        internalHooks["load"] = ["extraDirs": ["/first-hook", scanner + "/", scanner, "/last-hook"], "user": 7]
        hooks["internal"] = internalHooks; root["hooks"] = hooks
        let removed = try OpenClawPluginPathEditor.prepareRemoval(from: encode(root), configURL: config, paths: paths)
        let references = try OpenClawPluginPathEditor.references(removed)
        XCTAssertEqual(references.native, ["/first", "/last"])
        XCTAssertEqual(references.scanners, ["/first-hook", scanner + "/", "/last-hook"])
        let result = try object(removed)
        XCTAssertEqual(result["gateway"] as? NSDictionary, ["mode": "local", "port": 18789])
        let plugins = try XCTUnwrap(result["plugins"] as? [String: Any])
        XCTAssertEqual(plugins["allow"] as? [String], ["other", "dev-island"])
        XCTAssertEqual(plugins["deny"] as? [String], ["blocked"])
        let entries = try XCTUnwrap(plugins["entries"] as? [String: Any])
        let entry = try XCTUnwrap(entries["dev-island"] as? [String: Any])
        XCTAssertEqual(entry["config"] as? NSDictionary, ["user": "keep"])
    }

    func testUserOwnedExternalNativeReferenceIsNeverAdoptedAsAMigration() throws {
        var root = configuration()
        root["plugins"] = ["load": ["paths": [source.path, native]]]
        XCTAssertThrowsError(try move(root)) { XCTAssertEqual($0 as? ManagedPluginStorageError, .destinationInUse) }
    }

    func testNativeSourceAliasesAndAlternateEntryFilesAreRejected() throws {
        for alias in [source.path + "/", source.path + "/index.js", source.path + "/../dev-island",
                      "hooks/dev-island", "hooks/dev-island/handler.js"] {
            XCTAssertThrowsError(try move(["plugins": ["load": ["paths": [alias]]]]), alias)
        }
    }

    func testDuplicatePathsAndMalformedContainersFailBeforeAnyEdit() throws {
        let roots: [[String: Any]] = [
            ["plugins": true], ["plugins": ["load": false]], ["plugins": ["load": ["paths": "bad"]]],
            ["plugins": ["load": ["paths": [true]]]], ["plugins": ["load": ["paths": ["", source.path]]]],
            ["plugins": ["load": ["paths": [source.path, source.path]]]],
            ["hooks": ["internal": ["load": ["extraDirs": ["/duplicate", "/duplicate"]]]]],
            ["hooks": ["internal": ["load": ["extraDirs": ["/bad\0path"]]]]],
            ["hooks": ["internal": ["load": ["extraDirs": Array(repeating: "/same", count: 129)]]]],
        ]
        for root in roots { XCTAssertThrowsError(try move(root), String(describing: root)) }
        for text in [#"{"plugins":{},"plugins":{}}"#, "{ /* comment */ }", "{\"plugins\":{},}", "[]"] {
            XCTAssertThrowsError(try OpenClawPluginPathEditor.prepareMove(from: Data(text.utf8), configURL: config,
                source: source, nativePath: native, scannerParent: scanner), text)
        }
    }

    func testResumeIsIdempotentAndCannotAcquireNewPathOwnership() throws {
        let original = try encode(configuration())
        let (updated, paths) = try OpenClawPluginPathEditor.prepareMove(from: original, configURL: config,
            source: source, nativePath: native, scannerParent: scanner)
        XCTAssertEqual(try OpenClawPluginPathEditor.prepareResume(from: updated, configURL: config, paths: paths), updated)
        XCTAssertEqual(try OpenClawPluginPathEditor.prepareResume(from: original, configURL: config, paths: paths), updated)
        var changed = configuration()
        changed["hooks"] = ["internal": ["load": ["extraDirs": [scanner]]]]
        XCTAssertThrowsError(try OpenClawPluginPathEditor.prepareResume(from: encode(changed), configURL: config, paths: paths))
    }

    func testRemovalRejectsPartialConfigPathCommitInsteadOfGuessingOwnership() throws {
        let (updated, paths) = try move(configuration())
        var changed = try object(updated)
        changed["hooks"] = ["internal": ["load": ["extraDirs": []]]]
        XCTAssertThrowsError(try OpenClawPluginPathEditor.prepareRemoval(from: encode(changed), configURL: config, paths: paths))
        changed = try object(updated)
        changed["plugins"] = ["load": ["paths": [source.path]]]
        XCTAssertThrowsError(try OpenClawPluginPathEditor.prepareRemoval(from: encode(changed), configURL: config, paths: paths))
    }

    private func configuration() -> [String: Any] {
        ["plugins": ["enabled": false, "allow": ["other", "dev-island"], "deny": ["blocked"],
                     "load": ["paths": ["/first", source.path, "/last"], "watch": false],
                     "entries": ["dev-island": ["enabled": false, "hooks": ["allowConversationAccess": false],
                                                "config": ["user": "keep"]]]],
         "hooks": ["internal": ["enabled": false,
                                "entries": ["dev-island": ["enabled": false, "env": ["USER": "preserved"]]],
                                "load": ["extraDirs": ["/first-hook", "/last-hook"], "user": 7]]],
         "gateway": ["mode": "local", "port": 18789]]
    }

    private func move(_ root: [String: Any]) throws -> (Data, OpenClawPluginPathEditor.Paths) {
        try OpenClawPluginPathEditor.prepareMove(from: encode(root), configURL: config,
            source: source, nativePath: native, scannerParent: scanner)
    }
    private func encode(_ root: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: root) }
    private func object(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
