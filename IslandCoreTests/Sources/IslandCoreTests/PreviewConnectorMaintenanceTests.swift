import Foundation
import XCTest
@testable import IslandCore

/// Integration coverage for the two new storage formats in one transaction:
/// YAML block replacement plus a JSON enable key and multiple owned files.
final class PreviewConnectorMaintenanceTests: XCTestCase {
    private var directory: URL!
    private var hermesURL: URL { directory.appendingPathComponent("hermes.yaml") }
    private var openClawURL: URL { directory.appendingPathComponent("openclaw.json") }
    private var urls: [String: URL] { ["hermes": hermesURL, "openclaw": openClawURL] }
    private let descriptors: [LocalAgentDescriptor] = [.hermes, .openClaw]

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("preview-maintenance-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    func testLatePackRemovalFailureRestoresYAMLJSONAndDeletedPackFile() throws {
        enum Failure: Error { case injected }
        let userYAML = Data("# keep exact bytes\nmodel: 'test' # no newline".utf8)
        try userYAML.write(to: hermesURL)
        try Data(#"{"gateway":{"port":18789}}"#.utf8).write(to: openClawURL)
        try LocalHooksInstaller(.hermes).install(configURL: hermesURL)
        let openClaw = LocalHooksInstaller(.openClaw)
        try openClaw.install(configURL: openClawURL, allowOpenClawConversationAccess: true)
        let packFiles = openClaw.managedHookPackFileURLs(configURL: openClawURL)
        XCTAssertEqual(packFiles.count, 7, "Rollback must cover the observer and both native approval bridge files")
        let first = try XCTUnwrap(packFiles.first)
        let last = try XCTUnwrap(packFiles.last)
        let tracked = [hermesURL, openClawURL] + packFiles
        let originals = try Dictionary(uniqueKeysWithValues: tracked.map { ($0, try Data(contentsOf: $0)) })
        var reachedLastRemoval = false

        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: descriptors,
            configURLsBySource: urls,
            beforeWrite: { _, url, _ in
                if url == last {
                    reachedLastRemoval = true
                    XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
                    XCTAssertEqual(try Data(contentsOf: self.hermesURL), userYAML)
                    throw Failure.injected
                }
            }
        )) { error in
            XCTAssertEqual(error as? LocalAgentHookMaintenanceError,
                           .writeFailed(source: "openclaw", rollbackConflicts: []))
        }
        XCTAssertTrue(reachedLastRemoval)
        for url in tracked { XCTAssertEqual(try Data(contentsOf: url), originals[url]) }
        XCTAssertTrue(LocalHooksInstaller(.hermes).isInstalled(configURL: hermesURL))
        XCTAssertTrue(openClaw.isInstalled(configURL: openClawURL))

        let removal = try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: descriptors, configURLsBySource: urls
        )
        XCTAssertEqual(removal.removedSources, ["hermes", "openclaw"])
        XCTAssertEqual(try Data(contentsOf: hermesURL), userYAML)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(contentsOf: openClawURL)) as? NSDictionary,
                       ["gateway": ["port": 18789]])
        for url in packFiles { XCTAssertFalse(FileManager.default.fileExists(atPath: url.path)) }
    }

    func testMalformedYAMLPreflightPreservesOpenClawConfigurationAndPack() throws {
        try LocalHooksInstaller(.hermes).install(configURL: hermesURL)
        let openClaw = LocalHooksInstaller(.openClaw)
        try openClaw.install(configURL: openClawURL, allowOpenClawConversationAccess: true)
        let invalidYAML = Data("hooks: [invalid # /hooks/hermes\n".utf8)
        try invalidYAML.write(to: hermesURL)
        let tracked = [openClawURL] + openClaw.managedHookPackFileURLs(configURL: openClawURL)
        let originals = try Dictionary(uniqueKeysWithValues: tracked.map { ($0, try Data(contentsOf: $0)) })
        var wroteAnything = false

        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(
            // Put OpenClaw first so its prepared edit precedes the YAML failure.
            descriptors: [.openClaw, .hermes], configURLsBySource: urls,
            beforeWrite: { _, _, _ in wroteAnything = true }
        )) { error in
            XCTAssertEqual(error as? LocalAgentHookMaintenanceError, .couldNotPrepare(source: "hermes"))
        }
        XCTAssertFalse(wroteAnything)
        XCTAssertEqual(try Data(contentsOf: hermesURL), invalidYAML)
        for url in tracked { XCTAssertEqual(try Data(contentsOf: url), originals[url]) }
    }
}
