import Darwin
import Foundation
import XCTest
@testable import IslandCore

final class CodexExecutableDiscoveryTests: XCTestCase {
    private var temporaryDirectory: URL!
    private let nestedBundlePath = "Contents/Resources/codex-cli/CodexCLI.app"

    override func setUpWithError() throws {
        // Foundation preserves the /var alias on macOS; POSIX realpath gives
        // these positive fixtures a root without that system symbolic link.
        let canonicalTemporaryPath = try XCTUnwrap(realpath(
            FileManager.default.temporaryDirectory.path, nil
        ))
        defer { free(canonicalTemporaryPath) }
        temporaryDirectory = URL(fileURLWithPath: String(cString: canonicalTemporaryPath))
            .appendingPathComponent("codex-discovery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: temporaryDirectory, withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryDirectory)
        temporaryDirectory = nil
    }

    func testBothOfficialApplicationNamesSupportLegacyAndNestedLayouts() throws {
        for name in ["ChatGPT.app", "Codex.app"] {
            for nested in [false, true] {
                let fixture = try makeFixture(name: name, nested: nested)
                XCTAssertEqual(
                    discover(fixture.root), fixture.executable,
                    "\(name), nested=\(nested)"
                )
            }
        }
    }

    func testNestedLayoutIndependentlyChecksParentChildBundleAndExecutableIdentity() throws {
        let fixture = try makeFixture()
        var checked: [(URL, String)] = []
        let result = CodexExecutableDiscovery.verifiedExecutable(
            applicationRoots: [fixture.root],
            signatureVerifier: { url, identifier in
                checked.append((url, identifier))
                return true
            }
        )
        XCTAssertEqual(result, fixture.executable)
        XCTAssertEqual(checked.map(\.0), [fixture.application, fixture.cliBundle, fixture.executable])
        XCTAssertEqual(checked.map(\.1), ["com.openai.codex", "codex", "codex"])
    }

    func testValidParentCannotAuthorizeReplacedChildBundleOrExecutable() throws {
        let fixture = try makeFixture()
        for rejected in [fixture.application, fixture.cliBundle, fixture.executable] {
            XCTAssertNil(CodexExecutableDiscovery.verifiedExecutable(
                applicationRoots: [fixture.root],
                signatureVerifier: { url, _ in url != rejected }
            ), rejected.path)
        }
    }

    func testLegacyExecutableAlsoRequiresItsOwnSignature() throws {
        let fixture = try makeFixture(nested: false)
        XCTAssertNil(CodexExecutableDiscovery.verifiedExecutable(
            applicationRoots: [fixture.root],
            signatureVerifier: { url, _ in url == fixture.application }
        ))
    }

    func testWrongParentChildOrExecutableMetadataIsRejectedEvenWithValidSignatures() throws {
        for target in ["parent", "child", "executable"] {
            let fixture = try makeFixture()
            try writeMetadata(
                to: target == "parent" ? fixture.application : fixture.cliBundle,
                identifier: target == "parent" ? "com.example.codex"
                    : target == "child" ? "com.example.cli" : "com.openai.codex.cli",
                executable: target == "executable" ? "other" : "codex"
            )
            XCTAssertNil(discover(fixture.root), target)
        }
    }

    func testEveryCandidatePathComponentAndBothMetadataFilesRejectSymbolicLinks() throws {
        let paths = [
            "", "ChatGPT.app", "ChatGPT.app/Contents",
            "ChatGPT.app/Contents/Info.plist", "ChatGPT.app/Contents/Resources",
            "ChatGPT.app/Contents/Resources/codex-cli",
            "ChatGPT.app/\(nestedBundlePath)",
            "ChatGPT.app/\(nestedBundlePath)/Contents",
            "ChatGPT.app/\(nestedBundlePath)/Contents/Info.plist",
            "ChatGPT.app/\(nestedBundlePath)/Contents/MacOS",
            "ChatGPT.app/\(nestedBundlePath)/Contents/MacOS/codex",
        ]
        for path in paths {
            let fixture = try makeFixture()
            let original = path.isEmpty ? fixture.root : fixture.root.appendingPathComponent(path)
            let replacement = temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: original, to: replacement)
            try FileManager.default.createSymbolicLink(at: original, withDestinationURL: replacement)
            XCTAssertNil(discover(fixture.root), path)
        }
    }

    func testLegacyExecutableSymlinkIsRejected() throws {
        let fixture = try makeFixture(nested: false)
        let replacement = temporaryDirectory.appendingPathComponent("legacy-replacement")
        try FileManager.default.moveItem(at: fixture.executable, to: replacement)
        try FileManager.default.createSymbolicLink(
            at: fixture.executable, withDestinationURL: replacement
        )
        XCTAssertNil(discover(fixture.root))
    }

    func testNonExecutableRegularFilesDirectoriesAndPipesAreRejected() throws {
        for kind in ["non-executable", "directory", "pipe"] {
            let fixture = try makeFixture()
            if kind == "non-executable" {
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o600], ofItemAtPath: fixture.executable.path
                )
            } else {
                try FileManager.default.removeItem(at: fixture.executable)
                if kind == "directory" {
                    try FileManager.default.createDirectory(
                        at: fixture.executable, withIntermediateDirectories: false
                    )
                } else {
                    XCTAssertEqual(mkfifo(fixture.executable.path, 0o700), 0)
                }
            }
            XCTAssertNil(discover(fixture.root), kind)
        }
    }

    func testOtherLayoutsAndRemoteRootsAreNeverCandidates() throws {
        let fixture = try makeFixture()
        let shim = fixture.root.appendingPathComponent("codex")
        try FileManager.default.moveItem(at: fixture.executable, to: shim)
        XCTAssertNil(discover(fixture.root))
        XCTAssertNil(CodexExecutableDiscovery.verifiedExecutable(
            applicationRoots: [try XCTUnwrap(URL(string: "https://example.com/Applications"))],
            signatureVerifier: { _, _ in XCTFail("Must not verify a remote URL"); return true }
        ))
    }

    func testDeterministicLegacyPreferenceAllowsValidNestedFallback() throws {
        let fixture = try makeFixture()
        let legacy = fixture.application.appendingPathComponent("Contents/Resources/codex")
        try writeExecutable(to: legacy)
        XCTAssertEqual(discover(fixture.root), legacy)
        XCTAssertEqual(CodexExecutableDiscovery.verifiedExecutable(
            applicationRoots: [fixture.root],
            signatureVerifier: { url, _ in url != legacy }
        ), fixture.executable)
    }

    func testInvalidCandidateDoesNotHideAnotherOfficialApplication() throws {
        let fixture = try makeFixture()
        let other = try makeFixture(name: "Codex.app", root: fixture.root)
        XCTAssertEqual(CodexExecutableDiscovery.verifiedExecutable(
            applicationRoots: [fixture.root],
            signatureVerifier: { url, _ in url != fixture.application }
        ), other.executable)
    }

    func testProductionVerifierRejectsUnsignedFixtureApplications() throws {
        for nested in [false, true] {
            let fixture = try makeFixture(nested: nested)
            XCTAssertNil(CodexExecutableDiscovery.verifiedExecutable(applicationRoots: [fixture.root]))
        }
    }

    private func discover(_ root: URL) -> URL? {
        CodexExecutableDiscovery.verifiedExecutable(
            applicationRoots: [root], signatureVerifier: { _, _ in true }
        )
    }

    private struct Fixture {
        let root: URL
        let application: URL
        let cliBundle: URL
        let executable: URL
    }

    private func makeFixture(
        name: String = "ChatGPT.app", nested: Bool = true, root: URL? = nil
    ) throws -> Fixture {
        let root = root ?? temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let application = root.appendingPathComponent(name, isDirectory: true)
        let cliBundle = application.appendingPathComponent(nestedBundlePath, isDirectory: true)
        try writeMetadata(to: application, identifier: "com.openai.codex", executable: "ChatGPT")
        let executable: URL
        if nested {
            try writeMetadata(to: cliBundle, identifier: "com.openai.codex.cli", executable: "codex")
            executable = cliBundle.appendingPathComponent("Contents/MacOS/codex")
        } else {
            executable = application.appendingPathComponent("Contents/Resources/codex")
        }
        try writeExecutable(to: executable)
        return Fixture(root: root, application: application, cliBundle: cliBundle, executable: executable)
    }

    private func writeMetadata(to bundle: URL, identifier: String, executable: String) throws {
        let info = bundle.appendingPathComponent("Contents/Info.plist")
        try FileManager.default.createDirectory(
            at: info.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": identifier, "CFBundleExecutable": executable],
            format: .xml, options: 0
        )
        try data.write(to: info)
    }

    private func writeExecutable(to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data("#!/bin/sh\nexit 99\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }
}
