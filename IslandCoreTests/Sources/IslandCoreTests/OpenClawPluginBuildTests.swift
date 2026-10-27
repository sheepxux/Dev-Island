import Foundation
import XCTest
@testable import IslandCore

final class OpenClawPluginBuildTests: XCTestCase {
    func testBuildIdentifierCoversEveryManagedFileAndConfiguredPort() {
        let port = 17_824
        let files = OpenClawHookPack.placeholderFiles(port: port)
        XCTAssertEqual(files.map(\.name), ["HOOK.md", "handler.js", "openclaw.plugin.json",
            "index.js", "observer.mjs", "approvals-protocol.mjs", "approvals.mjs"])
        let build = OpenClawHookPack.canonicalBuildIdentifier(files: files)
        XCTAssertEqual(build, OpenClawHookPack.buildIdentifier(port: port))
        XCTAssertEqual(build.count, 64)
        XCTAssertTrue(build.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) })
        XCTAssertNotEqual(build, OpenClawHookPack.buildIdentifier(port: port + 1))

        for changedIndex in files.indices {
            let changed = files.enumerated().map { index, file in
                ManagedHookPack.File(name: file.name,
                    data: index == changedIndex ? file.data + Data([0x20]) : file.data)
            }
            XCTAssertNotEqual(build, OpenClawHookPack.canonicalBuildIdentifier(files: changed),
                              "Changing \(files[changedIndex].name) must change the whole-pack identity")
        }
    }

    func testBuildRenderingIsDeterministicAndEmbedsOneCoherentIdentity() {
        let port = 17_824
        let build = OpenClawHookPack.buildIdentifier(port: port)
        let first = OpenClawHookPack.render(port: port)
        let second = OpenClawHookPack.render(port: port)
        XCTAssertEqual(first.files.map(\.name), second.files.map(\.name))
        XCTAssertEqual(first.files.map(\.data), second.files.map(\.data))
        for file in first.files {
            XCTAssertTrue(String(decoding: file.data, as: UTF8.self).contains(build), file.name)
        }
    }

    func testCanonicalFramingSeparatesFileNamesAndContentBoundaries() {
        let first: [ManagedHookPack.File] = [.init(name: "a", data: Data("bc".utf8))]
        let second: [ManagedHookPack.File] = [.init(name: "ab", data: Data("c".utf8))]
        XCTAssertNotEqual(OpenClawHookPack.canonicalBuildIdentifier(files: first),
                          OpenClawHookPack.canonicalBuildIdentifier(files: second))
        XCTAssertNotEqual(OpenClawHookPack.canonicalBuildIdentifier(files: first),
                          OpenClawHookPack.canonicalBuildIdentifier(files: first + [.init(name: "empty", data: Data())]))
    }

    func testBuildMetadataIsBoundedClassifiedAndRemovedBeforeDelivery() throws {
        let build = String(repeating: "a", count: 64)
        let expected = OpenClawPluginBuildLabel(build)
        XCTAssertEqual(expected.digest?.count, 32)
        let current = try decoded(["plugin_build": build])
            .resolvingOpenClawPluginBuild(expected: expected)
        XCTAssertEqual(current.openClawPluginBuildStatus, .current)
        XCTAssertNil(current.openClawPluginBuildLabel)
        XCTAssertEqual(current.withJumpContext(nil).openClawPluginBuildStatus, .current)
        XCTAssertEqual(current.runObservation?.runId, "run-1")

        let invalid: [Any] = [1, true, [], ["value": build], "", "a", String(repeating: "b", count: 64),
            build.uppercased(), " " + build, build + "\n", build + "a", String(repeating: "é", count: 64),
            String(repeating: "PRIVATE-UNBOUNDED-LABEL", count: 20_000)]
        for value in invalid {
            let event = try decoded(["plugin_build": value])
                .resolvingOpenClawPluginBuild(expected: expected)
            XCTAssertEqual(event.openClawPluginBuildStatus, .other)
            XCTAssertNil(event.openClawPluginBuildLabel)
            XCTAssertEqual(event.runObservation?.runId, "run-1", "Malformed optional metadata must preserve observation")
        }
        let absentValues: [[String: Any]] = [[:], ["plugin_build": NSNull()]]
        for fields in absentValues {
            let event = try decoded(fields).resolvingOpenClawPluginBuild(expected: expected)
            XCTAssertEqual(event.openClawPluginBuildStatus, .unversioned)
        }
        let unknownExpected = try decoded(["plugin_build": build]).resolvingOpenClawPluginBuild(expected: nil)
        XCTAssertEqual(unknownExpected.openClawPluginBuildStatus, .other)
    }

    func testLegacyResetAndInvalidLifecycleCannotClaimTheNativeCurrentBuild() throws {
        let build = String(repeating: "a", count: 64)
        let expected = OpenClawPluginBuildLabel(build)
        let nonNativeVariants: [[String: Any]] = [
            ["schema_version": 1, "event": "message:received"],
            ["schema_version": 1, "event": "command:reset"],
            ["event": "command:new"], ["event": "command:reset"],
        ]
        for changes in nonNativeVariants {
            let event = try decoded(changes.merging(["plugin_build": build]) { _, new in new })
                .resolvingOpenClawPluginBuild(expected: expected)
            XCTAssertEqual(event.openClawPluginBuildStatus, .unversioned)
            XCTAssertNil(event.openClawPluginBuildLabel)
        }
        let invalidVariants: [[String: Any]] = [
            ["schema_version": 3], ["session_key": "agent:main:cron:private"],
            ["observer_id": ""], ["event_sequence": 0], ["run_id": NSNull()],
        ]
        for changes in invalidVariants {
            let data = try payload(changes.merging(["plugin_build": build]) { _, new in new })
            XCTAssertNil(LocalAgentDescriptor.openClaw.decodeEvent(data))
        }
    }

    func testGenericActivityCannotConfirmCurrentOpenClawInstallation() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = directory.appendingPathComponent("openclaw.json")
        let installer = LocalHooksInstaller(.openClaw)
        try installer.install(configURL: config, allowOpenClawConversationAccess: true)
        let before = try Data(contentsOf: config)

        let generic = LocalAgentHookDiagnostics.snapshot(descriptors: [.openClaw],
            configURLsBySource: ["openclaw": config], hookEventSources: ["openclaw"])
        XCTAssertEqual(generic.agents.first?.state, .configured)
        let current = LocalAgentHookDiagnostics.snapshot(descriptors: [.openClaw],
            configURLsBySource: ["openclaw": config], hookEventSources: ["openclaw"],
            hasReceivedCurrentOpenClawPluginActivity: true)
        XCTAssertEqual(current.agents.first?.state, .connected)
        XCTAssertEqual(try Data(contentsOf: config), before)

        try installer.install(configURL: config, port: 19_999)
        let stale = LocalAgentHookDiagnostics.snapshot(descriptors: [.openClaw],
            configURLsBySource: ["openclaw": config], hookEventSources: ["openclaw"],
            hasReceivedCurrentOpenClawPluginActivity: true)
        XCTAssertEqual(stale.agents.first?.state, .updateRequired)
        try installer.uninstall(configURL: config)
        let removed = LocalAgentHookDiagnostics.snapshot(descriptors: [.openClaw],
            configURLsBySource: ["openclaw": config], hookEventSources: ["openclaw"],
            hasReceivedCurrentOpenClawPluginActivity: true)
        XCTAssertEqual(removed.agents.first?.state, .disconnected)
    }

    private func makeDirectory() throws -> URL {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let directory = repository.appendingPathComponent(".build/openclaw-build-tests/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        return directory
    }

    private func decoded(_ changes: [String: Any]) throws -> LocalAgentEvent {
        try XCTUnwrap(LocalAgentDescriptor.openClaw.decodeEvent(payload(changes)))
    }

    private func payload(_ changes: [String: Any]) throws -> Data {
        let base: [String: Any] = ["schema_version": 2, "event": "run:start",
            "session_key": "agent:main:build-test", "observer_id": "observer-1",
            "event_sequence": 1, "run_id": "run-1"]
        return try JSONSerialization.data(withJSONObject: base.merging(changes) { _, new in new })
    }
}
