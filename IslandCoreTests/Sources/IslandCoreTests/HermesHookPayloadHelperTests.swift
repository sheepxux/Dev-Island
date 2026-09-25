import Foundation
import XCTest
@testable import IslandCore

final class HermesHookPayloadHelperTests: XCTestCase {
    private var home: URL!
    private var source: URL { home.appendingPathComponent("bundled-helper") }
    private var destination: URL { HermesHookPayloadHelper.url(homeDirectory: home) }

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent("hermes-helper-install-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try writeSource("first fixture")
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }

    private func writeSource(_ text: String) throws {
        try Data(text.utf8).write(to: source)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: source.path)
    }

    private func install() throws {
        let state = try HermesHookPayloadHelper.ensureInstalled(sourceURL: source, at: destination)
        XCTAssertEqual(state, .current)
    }

    func testInstallsExactPrivateBytesWithoutRewritingCurrentHelper() throws {
        try install()
        XCTAssertEqual(try Data(contentsOf: destination), try Data(contentsOf: source))
        let attributes = try FileManager.default.attributesOfItem(atPath: destination.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o700)
        let inode = attributes[.systemFileNumber] as? Int
        try install()
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: destination.path)[.systemFileNumber] as? Int, inode)
    }

    func testRepairsStaleAndMissingHelperEvenWhenLauncherIsAlreadyCurrent() throws {
        let launcher = LocalHookLauncher.url(homeDirectory: home)
        try LocalHookLauncher.ensureInstalled(at: launcher)
        LocalHookLauncher.selfHeal(helperSourceURL: source, helperURL: destination, launcherURL: launcher)
        XCTAssertEqual(try Data(contentsOf: destination), try Data(contentsOf: source))
        try writeSource("second fixture")
        LocalHookLauncher.selfHeal(helperSourceURL: source, helperURL: destination, launcherURL: launcher)
        XCTAssertEqual(try Data(contentsOf: destination), try Data(contentsOf: source))
        XCTAssertEqual(LocalHookLauncher.state(at: launcher), .current)
    }

    func testMissingBundledHelperStillReplacesOldRawForwardingLauncher() throws {
        let launcher = LocalHookLauncher.url(homeDirectory: home)
        try LocalHookLauncher.ensureInstalled(at: launcher)
        try Data("#!/bin/sh\n/usr/bin/curl --data-binary @-\n".utf8).write(to: launcher)
        try FileManager.default.removeItem(at: source)
        LocalHookLauncher.selfHeal(helperSourceURL: source, helperURL: destination, launcherURL: launcher)
        XCTAssertEqual(LocalHookLauncher.state(at: launcher), .current)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testUnsafeDestinationIsNeverOverwritten() throws {
        try install()
        let original = try Data(contentsOf: destination)
        try writeSource("new fixture")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        XCTAssertThrowsError(try install())
        XCTAssertEqual(try Data(contentsOf: destination), original)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: destination.path)
        let peer = home.appendingPathComponent("peer")
        try FileManager.default.linkItem(at: destination, to: peer)
        XCTAssertThrowsError(try install())
        XCTAssertEqual(try Data(contentsOf: peer), original)
        try FileManager.default.removeItem(at: destination)
        try FileManager.default.createSymbolicLink(at: destination, withDestinationURL: peer)
        XCTAssertThrowsError(try install())
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: destination.path), peer.path)
        XCTAssertEqual(try Data(contentsOf: peer), original)
    }

    func testUnsafeBundledSourceCannotReplaceValidInstalledHelper() throws {
        try install()
        let original = try Data(contentsOf: destination)
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: source.path)
        XCTAssertThrowsError(try install())
        XCTAssertEqual(try Data(contentsOf: destination), original)
        try FileManager.default.removeItem(at: source)
        try FileManager.default.createSymbolicLink(at: source, withDestinationURL: destination)
        XCTAssertThrowsError(try install())
        XCTAssertEqual(try Data(contentsOf: destination), original)
    }
}
