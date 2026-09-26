import Darwin
import Foundation
import XCTest
@testable import IslandCore

final class HermesPluginActivationTests: XCTestCase {
    private var home: URL!
    private var profile: URL { home.appendingPathComponent(".hermes") }
    private var source: URL { profile.appendingPathComponent("hermes-agent") }
    private var executable: URL { source.appendingPathComponent(".hermes/bin/hermes") }
    private var config: URL { profile.appendingPathComponent("config.yaml") }

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent("Hermes activation \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try HermesPluginInstaller.install(configURL: config, port: LocalHooksInstaller.defaultPort)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
        home = nil
    }

    func testUsesExactArgumentsIsolatedHomeProfileDirectoryAndClosedInput() throws {
        try makeExecutable("""
        [ "$#" = 5 ] || exit 11
        [ "$1" = --profile ] && [ "$2" = default ] || exit 12
        [ "$3" = plugins ] && [ "$4" = enable ] && [ "$5" = dev-island ] || exit 13
        expected_home=$(cd "$HOME/.hermes" && /bin/pwd -P)
        [ "$HERMES_HOME" = "$expected_home" ] && [ "$PWD" = "$HERMES_HOME" ] || exit 14
        [ -z "$HERMES_PROFILE$HERMES_ENABLE_PROJECT_PLUGINS$HERMES_BUNDLED_PLUGINS" ] || exit 15
        [ -z "$PYTHONPATH$PYTHONHOME$BASH_ENV$ENV$OPENAI_API_KEY" ] || exit 16
        [ "$TERM" = dumb ] && [ "$NO_COLOR" = 1 ] || exit 17
        [ ! -t 0 ] || exit 18
        if IFS= read -r answer; then exit 19; fi
        printf 'Plugin enabled. Takes effect on next session.\n'
        """)
        XCTAssertEqual(activate(), .commandSucceeded)
        XCTAssertFalse(HermesPluginInstaller.isEnabled(configURL: config),
                       "A successful command alone must not claim enabled state or a live receipt")
    }

    func testRelocatedProfileUsesCanonicalDirectoryWithoutChangingHome() throws {
        try makeExecutable("""
        [ -L "$HOME/.hermes" ] || exit 20
        [ "$HERMES_HOME" = "$(cd "$HOME/relocated Hermes" && /bin/pwd -P)" ] || exit 21
        [ "$PWD" = "$HERMES_HOME" ] || exit 22
        [ -f "$HERMES_HOME/plugins/dev-island/plugin.yaml" ] || exit 23
        [ "$2" = default ] && [ "$4" = enable ] && [ "$5" = dev-island ] || exit 24
        """)
        let relocated = home.appendingPathComponent("relocated Hermes", isDirectory: true)
        try FileManager.default.moveItem(at: profile, to: relocated)
        try FileManager.default.createSymbolicLink(at: profile, withDestinationURL: relocated)
        XCTAssertEqual(activate(), .commandSucceeded)
        XCTAssertFalse(FileManager.default.fileExists(atPath: config.path))
    }

    func testMissingExecutableAndUnsafeExecutableNeverFallBackToRealHome() throws {
        XCTAssertEqual(activate(), .executableUnavailable)
        try makeExecutable("exit 0")
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: executable.path)
        XCTAssertEqual(activate(), .executableUnavailable)
    }

    func testDiscoveryAcceptsStandardVenvAndLocalSymlinkButRejectsOutsideTarget() throws {
        let target = source.appendingPathComponent("venv/bin/hermes")
        try write("#!/bin/sh\nexit 0\n", to: target, permissions: 0o700)
        let link = home.appendingPathComponent(".local/bin/hermes")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertEqual(HermesPluginActivation.executableURL(homeDirectory: home)?.path, try canonicalPath(target))
        try FileManager.default.removeItem(at: target)
        try FileManager.default.removeItem(at: link)
        let unrelated = home.appendingPathComponent("unrelated-hermes")
        try write("#!/bin/sh\nexit 0\n", to: unrelated, permissions: 0o700)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: unrelated)
        XCTAssertNil(HermesPluginActivation.executableURL(homeDirectory: home))
    }

    func testMissingOrModifiedManagedPluginDoesNotRunCLI() throws {
        try makeExecutable("touch \"$HOME/was-run\"")
        let manifest = profile.appendingPathComponent("plugins/dev-island/plugin.yaml")
        try write("name: dev-island\n", to: manifest)
        XCTAssertEqual(activate(), .commandFailed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("was-run").path))
    }

    func testSameNameUserOrBundledPluginsRefuseActivation() throws {
        try makeExecutable("touch \"$HOME/was-run\"")
        for relative in ["plugins/other", "plugins/category/other", "hermes-agent/plugins/category/other"] {
            let collision = profile.appendingPathComponent(relative)
            try write("name: dev-island\n", to: collision.appendingPathComponent("plugin.yaml"))
            XCTAssertEqual(activate(), .commandFailed, relative)
            try FileManager.default.removeItem(at: collision)
        }
        let portable = profile.appendingPathComponent("plugins/other/plugin.json")
        try write("{\"name\":\"dev-island\"}", to: portable)
        XCTAssertEqual(activate(), .commandFailed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("was-run").path))
    }

    func testUnrelatedNativeAndPortablePluginsRemainCompatible() throws {
        try makeExecutable("exit 0")
        try write("name: other\n", to: profile.appendingPathComponent("plugins/other/plugin.yml"))
        try write("{\"name\":\"portable\"}", to: source.appendingPathComponent("plugins/category/portable/plugin.json"))
        XCTAssertEqual(activate(), .commandSucceeded)
    }

    func testAmbiguousUnreadableOrLinkedManifestFailsBeforeCLI() throws {
        try makeExecutable("touch \"$HOME/was-run\"")
        let directory = profile.appendingPathComponent("plugins/other")
        let manifest = directory.appendingPathComponent("plugin.yaml")
        for yaml in ["name: other\nname: dev-island\n", "name: [other]\n", "[invalid"] {
            try write(yaml, to: manifest)
            XCTAssertEqual(activate(), .commandFailed)
        }
        try FileManager.default.removeItem(at: directory)
        try FileManager.default.createSymbolicLink(at: directory, withDestinationURL: profile.appendingPathComponent("plugins/dev-island"))
        XCTAssertEqual(activate(), .commandFailed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("was-run").path))
    }

    func testNonzeroExitAndNativeUnansweredConsentAreNotSuccess() throws {
        try makeExecutable("printf 'Plugin enabled.\n'; exit 1")
        XCTAssertEqual(activate(), .commandFailed)
        try makeExecutable("printf 'Non-interactive session: capabilities NOT granted (fail closed).\n'")
        XCTAssertEqual(activate(), .additionalConsentRequired)
    }

    func testTimeoutDoesNotImplyTheVendorConfigWasUnchanged() throws {
        try makeExecutable("""
        printf 'plugins:\n  enabled: [dev-island]\n' > "$HERMES_HOME/config.yaml"
        exec /bin/sleep 30
        """)
        let start = Date()
        XCTAssertEqual(activate(timeout: 1), .timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2.5)
        XCTAssertTrue(HermesPluginInstaller.isEnabled(configURL: config))
    }

    func testOutputOverflowAndInvalidBudgetFailLocally() throws {
        try makeExecutable("/usr/bin/head -c 20000 /dev/zero")
        XCTAssertEqual(activate(), .outputLimitExceeded)
        try makeExecutable("touch \"$HOME/was-run\"")
        XCTAssertEqual(activate(timeout: 11), .commandFailed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("was-run").path))
    }

    func testBoundedRunnerPreservesDefaultDirectoryAndRejectsInvalidOverride() throws {
        let before = FileManager.default.currentDirectoryPath
        let inherited = try XCTUnwrap(BoundedChildProcess.run(
            executableURL: URL(fileURLWithPath: "/bin/pwd"), arguments: [], environment: [:],
            outputLimit: 4_096, timeout: 2
        ))
        XCTAssertEqual(String(data: inherited.output, encoding: .utf8)?.trimmingCharacters(in: .newlines), before)
        let changed = try XCTUnwrap(BoundedChildProcess.run(
            executableURL: URL(fileURLWithPath: "/bin/pwd"), arguments: [], environment: [:],
            outputLimit: 4_096, timeout: 2, currentDirectoryURL: profile
        ))
        XCTAssertEqual(String(data: changed.output, encoding: .utf8)?.trimmingCharacters(in: .newlines), try canonicalPath(profile))
        XCTAssertEqual(FileManager.default.currentDirectoryPath, before)
        XCTAssertNil(BoundedChildProcess.run(
            executableURL: URL(fileURLWithPath: "/bin/pwd"), arguments: [], environment: [:],
            outputLimit: 4_096, timeout: 2, currentDirectoryURL: home.appendingPathComponent("missing")
        ))
    }

    private func activate(timeout: TimeInterval = 5) -> HermesPluginActivationResult {
        HermesPluginActivation.enableDefaultProfile(homeDirectory: home, timeout: timeout)
    }

    private func makeExecutable(_ body: String) throws {
        try write("#!/bin/sh\n\(body)\n", to: executable, permissions: 0o700)
    }

    private func canonicalPath(_ url: URL) throws -> String {
        let path = try XCTUnwrap(Darwin.realpath(url.path, nil))
        defer { Darwin.free(path) }
        return String(cString: path)
    }

    private func write(_ text: String, to url: URL, permissions: Int = 0o600) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }
}
