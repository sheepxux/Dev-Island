import Foundation
import XCTest
@testable import IslandCore

final class HermesObserverReadCompatibilityTests: XCTestCase {
    private var home: URL!
    private var config: URL { home.appendingPathComponent(".hermes/config.yaml") }

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("hermes-observer-compatibility-\(UUID())")
        try FileManager.default.createDirectory(at: config.deletingLastPathComponent(),
            withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try LocalHooksInstaller(.hermes).install(configURL: config)
        try Data("plugins: {enabled: [dev-island], disabled: []}\n".utf8).write(to: config)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: home) }

    private func install(_ files: [String: Data]) throws {
        for (name, data) in files {
            let file = HermesPluginInstaller.fileURL(name, configURL: config)
            try data.write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
    }

    func testReviewedPreviousSetIsReadableButStillOffersLatestSourceUpdate() throws {
        try install(HermesNativePluginReviewedObserverV1.render(port: LocalHooksInstaller.defaultPort))
        XCTAssertFalse(HermesPluginInstaller.isInstalled(configURL: config))
        XCTAssertFalse(HermesPluginInstaller.isEnabled(configURL: config))
        XCTAssertNotNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(configURL: config))
        try install(HermesNativePlugin.render(port: LocalHooksInstaller.defaultPort))
        XCTAssertTrue(HermesPluginInstaller.isInstalled(configURL: config))
        XCTAssertTrue(HermesPluginInstaller.isEnabled(configURL: config))
        XCTAssertNotNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(configURL: config))
    }

    func testConfigKeepsItsExistingPermissionPolicy() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: config.path)
        XCTAssertNotNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(configURL: config))
        let before = try XCTUnwrap(HermesPluginInstaller.readCompatibleEnabledFingerprint(configURL: config))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: config.path)
        XCTAssertNotEqual(HermesPluginInstaller.readCompatibleEnabledFingerprint(configURL: config), before)
    }

    func testMixedSourceAndMarkerAreNotAnAdmittedVersion() throws {
        let old = HermesNativePluginReviewedObserverV1.render(port: LocalHooksInstaller.defaultPort)
        let current = HermesNativePlugin.render(port: LocalHooksInstaller.defaultPort)
        try install(old)
        try install([HermesNativePlugin.activationFileName: try XCTUnwrap(current[HermesNativePlugin.activationFileName])])
        XCTAssertNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(configURL: config))
        try install(current)
        try install([HermesNativePlugin.activationFileName: try XCTUnwrap(old[HermesNativePlugin.activationFileName])])
        XCTAssertNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(configURL: config))
    }

    func testArbitraryManagedTextAndWrongPluginPermissionsAreRejected() throws {
        let current = HermesNativePlugin.render(port: LocalHooksInstaller.defaultPort)
        for name in HermesNativePlugin.fileNames {
            try install(current)
            let file = HermesPluginInstaller.fileURL(name, configURL: config)
            var edited = try XCTUnwrap(current[name]); edited.append(Data("\n# edited\n".utf8))
            try edited.write(to: file)
            XCTAssertNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(configURL: config), name)
            try install(current)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            XCTAssertNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(configURL: config), name)
        }
    }

    func testIdenticalByteMarkerReplacementChangesFingerprintAndRevocationDeniesRead() throws {
        let before = try XCTUnwrap(HermesPluginInstaller.readCompatibleEnabledFingerprint(configURL: config))
        let marker = HermesPluginInstaller.fileURL(HermesNativePlugin.activationFileName, configURL: config)
        try Data(contentsOf: marker).write(to: marker, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: marker.path)
        let after = try XCTUnwrap(HermesPluginInstaller.readCompatibleEnabledFingerprint(configURL: config))
        XCTAssertNotEqual(before, after, "Equal content does not revive the replaced worker identity")
        try Data("plugins: {enabled: [dev-island], disabled: [dev-island]}\n".utf8).write(to: config)
        XCTAssertNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(configURL: config))
    }

    func testSymlinkCannotStandInForAnyReviewedFileOrConfiguration() throws {
        for file in [config] + HermesNativePlugin.fileNames.map({ HermesPluginInstaller.fileURL($0, configURL: config) }) {
            let outside = home.appendingPathComponent("moved-\(UUID())")
            try FileManager.default.moveItem(at: file, to: outside)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: outside)
            XCTAssertNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(configURL: config))
            try FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: outside, to: file)
        }
    }
}
