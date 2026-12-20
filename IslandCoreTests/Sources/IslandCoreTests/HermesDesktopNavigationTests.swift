import Foundation
import XCTest
@testable import IslandCore

final class HermesDesktopNavigationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let attempt = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!

    private func metadata(_ values: [String: Any] = [:]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "requested_session_id": "stored-session", "session_id": "stored-session",
            "path": ["stored-session"], "changed": false,
        ].merging(values) { _, new in new })
    }

    func testCompletedSessionUsesDurableIdentityWithoutAnActiveRuntime() throws {
        let link = try XCTUnwrap(HermesDesktopNavigationPolicy.link(sessionID: "stored-session",
            metadata: metadata(), now: now, attempt: attempt))
        let components = try XCTUnwrap(URLComponents(url: link, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "hermes")
        XCTAssertEqual(components.host, "open")
        XCTAssertEqual(components.path, "/dev-island-open")
        XCTAssertEqual(components.queryItems, [
            .init(name: "session", value: "stored-session"),
            .init(name: "expires", value: "1790000015000"),
            .init(name: "attempt", value: attempt.uuidString.lowercased()),
        ])
        let compressed = try metadata(["session_id": "compression-tip", "path": ["stored-session", "compression-tip"], "changed": true])
        XCTAssertEqual(HermesDesktopNavigationPolicy.link(sessionID: "stored-session",
            metadata: compressed, now: now, attempt: attempt), link)
    }

    func testAliasedOrMalformedLineagesHaveNoLink() throws {
        let changes: [[String: Any]] = [
            ["requested_session_id": "other-session"], ["session_id": "other-session"],
            ["path": []], ["path": ["stored-session", "stored-session"]],
            ["changed": true], ["changed": "false"],
        ]
        for changed in changes {
            XCTAssertNil(HermesDesktopNavigationPolicy.link(sessionID: "stored-session",
                metadata: try metadata(changed), now: now))
        }
        for malformed in ["", " session", "a/b", "a?b", "a#b", "a%2fb", String(repeating: "x", count: 257)] {
            XCTAssertNil(HermesDesktopNavigationPolicy.link(sessionID: malformed,
                metadata: try metadata(["requested_session_id": malformed, "session_id": malformed,
                                       "path": [malformed]]), now: now))
        }
        XCTAssertNil(HermesDesktopNavigationPolicy.link(sessionID: "stored-session", metadata: Data("{}".utf8)))
    }

    func testInstallerPreservesForeignFilesAndAnUnchangedRuntimeCopy() throws {
        let root = try temporaryDirectory()
        let config = root.appendingPathComponent("config.yaml")
        let file = try HermesDesktopNavigationInstaller.install(configURL: config)
        XCTAssertTrue(HermesDesktopNavigationInstaller.isInstalled(configURL: config))
        let before = try XCTUnwrap(ManagedConfigFile.snapshotIfExists(at: file))
        _ = try HermesDesktopNavigationInstaller.install(configURL: config)
        XCTAssertEqual(try ManagedConfigFile.snapshotIfExists(at: file)?.readFingerprint, before.readFingerprint)
        try HermesDesktopNavigationInstaller.uninstall(configURL: config)
        try Data("export default { id: 'foreign' };".utf8).write(to: file)
        XCTAssertThrowsError(try HermesDesktopNavigationInstaller.install(configURL: config))
        XCTAssertEqual(try String(contentsOf: file), "export default { id: 'foreign' };")
        try FileManager.default.removeItem(at: file)
        let other = root.appendingPathComponent("foreign.js")
        try Data("foreign".utf8).write(to: other)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
        XCTAssertThrowsError(try HermesDesktopNavigationInstaller.install(configURL: config))
        XCTAssertEqual(try String(contentsOf: other), "foreign")
    }

    func testOfficialSDKRouteRejectsWrongOwnerExpiredAndRetiredRequests() throws {
        let root = try temporaryDirectory()
        let source = String(decoding: HermesDesktopNavigationPlugin.source, as: UTF8.self)
            .replacingOccurrences(of: "import { createElement, useEffect, useState } from 'react';", with: "")
            .replacingOccurrences(of: "import { host, ROUTES_AREA } from '@hermes/plugin-sdk';", with: "const host = {}; const ROUTES_AREA = 'routes';")
        let script = root.appendingPathComponent("navigation.mjs")
        try (source + #"""

        import assert from 'node:assert/strict';
        const stamp = Date.now();
        const hash = '#/dev-island-open?session=stored-session&expires=' + (stamp + 14000)
          + '&attempt=11111111-2222-4333-8444-555555555555';
        const request = parseRequest(hash, stamp);
        assert(request);
        for (const invalid of [hash + '&session=other', hash + '&profile=remote', '#/other?session=x', '#//%'])
          assert.equal(parseRequest(invalid, stamp), null);
        assert.equal(parseRequest(hash, stamp + 16000), null);
        assert.equal(parseRequest(hash, stamp - 2000), null);
        const owner = { connectionId: 'local', mode: 'local', profile: 'default', targetProfile: 'default' };
        const remote = { ...owner, connectionId: 'remote', mode: 'remote' };
        const calls = [];
        const sdk = { profileRoutes: async () => [remote, owner],
          openSession: async (...args) => { calls.push(args); } };
        assert.equal(await openRequest(request, () => true, sdk), true);
        assert.deepEqual(calls, [['stored-session', { route: owner, intent: 'stack', awaitHydration: true,
          hydrationTimeoutMs: 3000, retryHydrationTimeoutOnce: false }]]);
        for (const routes of [[remote], [owner, owner], [{ ...owner, targetProfile: 'other' }]]) {
          calls.length = 0;
          assert.equal(await openRequest(request, () => true, { ...sdk, profileRoutes: async () => routes }), false);
          assert.equal(calls.length, 0);
        }
        let current = true;
        assert.equal(await openRequest(request, () => current, { ...sdk, profileRoutes: async () => {
          current = false; return [owner];
        } }), false);
        assert.equal(calls.length, 0);
        assert.equal(await openRequest({ ...request, expires: 0 }, () => true, sdk), false);
        await assert.rejects(openRequest(request, () => true,
          { ...sdk, openSession: async () => { throw new Error('hydration failed'); } }));
        let disposed;
        let contribution;
        plugin.register({ onDispose: fn => { disposed = fn; }, register: value => { contribution = value; } });
        assert.equal(contribution.area, 'routes');
        assert.equal(contribution.data.path, '/dev-island-open');
        disposed();
        console.log('Hermes navigation SDK fixture passed');
        """#).write(to: script, atomically: true, encoding: .utf8)
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["node", script.path]
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: data, as: UTF8.self))
    }

    private func temporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hermes-navigation-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
}
