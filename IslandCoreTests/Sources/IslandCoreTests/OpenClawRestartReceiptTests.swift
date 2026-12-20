import Foundation
import XCTest
@testable import IslandCore

final class OpenClawRestartReceiptTests: XCTestCase {
    private var home: URL!
    private var defaults: UserDefaults!
    private var suite: String!
    private var store: OpenClawRestartReceiptStorage!
    private var config: URL { home.appendingPathComponent(".openclaw/openclaw.json") }

    override func setUpWithError() throws {
        let root = ProcessInfo.processInfo.environment["DEV_ISLAND_TEST_TMPDIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        home = root.appendingPathComponent("OpenClaw receipt \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try Data(#"{"gateway":{"mode":"local","auth":{"token":"private-fixture-token"}}}"#.utf8).write(to: config)
        try LocalHooksInstaller(.openClaw).install(configURL: config, allowOpenClawConversationAccess: true)
        suite = "app.devisland.tests.restart-receipt.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        store = OpenClawRestartReceiptStorage(defaults: defaults)
    }

    override func tearDownWithError() throws {
        defaults?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: home)
    }

    func testUnknownReceiptSurvivesAnotherStoreWithoutClaimingSuccessOrSavingContent() throws {
        let identity = try XCTUnwrap(OpenClawRestartInstallationIdentity.capture(home: home))
        let receipt = try XCTUnwrap(store.begin(installation: identity))
        let reopened = OpenClawRestartReceiptStorage(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(reopened.restore(home: home), receipt)
        XCTAssertEqual(receipt.outcome, .unknown)
        let bytes = try XCTUnwrap(defaults.data(forKey: OpenClawRestartReceiptStorage.key))
        let text = try XCTUnwrap(String(data: bytes, encoding: .utf8))
        XCTAssertFalse(text.contains("private-fixture-token"))
        XCTAssertFalse(text.contains(home.path))
        XCTAssertFalse(text.contains("allowConversationAccess"))
        XCTAssertLessThan(bytes.count, 2_048)
    }

    func testAcceptedReceiptKeepsOriginalRequestIdentityAndTime() throws {
        let identity = try XCTUnwrap(OpenClawRestartInstallationIdentity.capture(home: home))
        let time = Date(timeIntervalSince1970: 1_700_000_000)
        let receipt = try XCTUnwrap(store.begin(installation: identity, now: time))
        store.finish(receipt, outcome: .accepted, home: home)
        let restored = try XCTUnwrap(store.restore(home: home))
        XCTAssertEqual(restored.requestID, receipt.requestID)
        XCTAssertEqual(restored.requestedAt, time)
        XCTAssertEqual(restored.outcome, .accepted)
        store.invalidate()
        XCTAssertNil(store.restore(home: home))
    }

    func testChangedConfigurationInvalidatesReceiptEvenWhenManagedSetupIsCurrent() throws {
        let identity = try XCTUnwrap(OpenClawRestartInstallationIdentity.capture(home: home))
        _ = try XCTUnwrap(store.begin(installation: identity))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String: Any])
        object["unrelatedFixturePreference"] = true
        try JSONSerialization.data(withJSONObject: object).write(to: config)
        XCTAssertTrue(LocalHooksInstaller(.openClaw).isInstalled(configURL: config))
        XCTAssertNil(store.restore(home: home))
        XCTAssertNil(defaults.data(forKey: OpenClawRestartReceiptStorage.key))
    }

    func testAllSevenManagedFilesParticipateAndChangedPackCannotRestore() throws {
        let files = LocalHooksInstaller(.openClaw).managedHookPackFileURLs(configURL: config)
        XCTAssertEqual(files.count, 7)
        for file in files {
            let original = try Data(contentsOf: file)
            let identity = try XCTUnwrap(OpenClawRestartInstallationIdentity.capture(home: home))
            _ = try XCTUnwrap(store.begin(installation: identity))
            try (original + Data("\n// changed fixture\n".utf8)).write(to: file)
            XCTAssertNil(store.restore(home: home), file.lastPathComponent)
            try original.write(to: file)
        }
    }

    func testProfileDirectoryReplacementCannotInheritReceipt() throws {
        let identity = try XCTUnwrap(OpenClawRestartInstallationIdentity.capture(home: home))
        _ = try XCTUnwrap(store.begin(installation: identity))
        let profile = config.deletingLastPathComponent()
        let previous = home.appendingPathComponent("previous-profile")
        try FileManager.default.moveItem(at: profile, to: previous)
        try FileManager.default.copyItem(at: previous, to: profile)
        XCTAssertTrue(LocalHooksInstaller(.openClaw).isInstalled(configURL: config))
        XCTAssertNil(store.restore(home: home))
    }

    func testChangedSnapshotAndUnexpectedInitialConfigurationAreRejected() throws {
        XCTAssertNil(OpenClawRestartInstallationIdentity.capture(home: home, expectedConfiguration: Data()))
        var changed = false
        let identity = OpenClawRestartInstallationIdentity.capture(home: home, betweenReads: {
            guard let data = try? Data(contentsOf: self.config) else { return }
            do { try (data + Data(" ".utf8)).write(to: self.config); changed = true } catch {}
        })
        XCTAssertTrue(changed)
        XCTAssertNil(identity)
    }

    func testOldValidationAndCompletionCannotDeleteOrReplaceANewerRequest() throws {
        let identity = try XCTUnwrap(OpenClawRestartInstallationIdentity.capture(home: home))
        let older = try XCTUnwrap(store.begin(installation: identity))
        var newer: OpenClawRestartReceipt?
        let stale = store.restore(home: home, afterCapture: { newer = self.store.begin(installation: identity) })
        XCTAssertNil(stale)
        let current = try XCTUnwrap(newer)
        store.finish(older, outcome: .accepted, home: home)
        XCTAssertEqual(store.restore(home: home), current)
        XCTAssertEqual(store.restore(home: home)?.outcome, .unknown)
    }

    func testInvalidOrFutureReceiptIsRemovedWithoutRestoring() throws {
        defaults.set(Data("invalid".utf8), forKey: OpenClawRestartReceiptStorage.key)
        XCTAssertNil(store.restore(home: home))
        let identity = try XCTUnwrap(OpenClawRestartInstallationIdentity.capture(home: home))
        _ = try XCTUnwrap(store.begin(installation: identity, now: Date().addingTimeInterval(3_600)))
        XCTAssertNil(store.restore(home: home))
        XCTAssertNil(defaults.data(forKey: OpenClawRestartReceiptStorage.key))
    }
}
