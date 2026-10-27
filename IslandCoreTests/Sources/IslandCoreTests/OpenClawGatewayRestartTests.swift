import Foundation
import XCTest
@testable import IslandCore

final class OpenClawGatewayRestartTests: XCTestCase {
    private var home: URL!
    private var profile: URL { home.appendingPathComponent(".openclaw") }
    private var config: URL { profile.appendingPathComponent("openclaw.json") }
    private var package: URL { home.appendingPathComponent(".local/npm/lib/node_modules/openclaw") }
    private var launcher: URL { package.appendingPathComponent("openclaw.mjs") }
    private var node: URL { home.appendingPathComponent(".local/node/bin/node") }
    private let installer = LocalHooksInstaller(.openClaw)
    private let accepted = #"{"ok":true,"status":"scheduled","preflight":{"safe":true,"blockers":[]},"restart":{}}"#
    private let reachable = #"{"safe":true,"blockers":[],"counts":{"queueSize":0,"pendingReplies":0,"embeddedRuns":0,"cronRuns":0,"backgroundExecSessions":0,"rootRequests":0,"agentRuns":0,"acpRuns":0,"mediaRuns":0,"totalActive":0}}"#

    func testInjectedReceiptStorePersistsAcceptanceAndUnknownOutcomes() throws {
        let suite = "app.devisland.tests.restart-worker.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let receipts = OpenClawRestartReceiptStorage(defaults: defaults)
        try makeCLI()
        try makeNode("printf '%s' '\(accepted)'")
        XCTAssertEqual(OpenClawGatewayRestart.requestDefaultProfile(
            homeDirectory: home, timeout: 3, receiptStorage: receipts), .requestAccepted)
        XCTAssertEqual(receipts.restore(home: home)?.outcome, .accepted)
        receipts.invalidate()
        try makeNode("exec /bin/sleep 30")
        XCTAssertEqual(OpenClawGatewayRestart.requestDefaultProfile(
            homeDirectory: home, timeout: 0.3, receiptStorage: receipts), .timedOut)
        XCTAssertEqual(receipts.restore(home: home)?.outcome, .unknown)
    }

    override func setUpWithError() throws {
        let root = ProcessInfo.processInfo.environment["DEV_ISLAND_TEST_TMPDIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        home = root.appendingPathComponent("OpenClaw restart \(UUID().uuidString)", isDirectory: true)
        try write(#"{"gateway":{"mode":"local","port":18999,"auth":{"mode":"token","token":"fixture-local-token"}}}"#, to: config)
        try installer.install(configURL: config, allowOpenClawConversationAccess: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
        home = nil
    }

    func testConnectionCheckUsesOnlyReadOnlyPreflightAndKeepsConfiguration() throws {
        try makeCLI()
        try makeNode("""
        [ "$#" = 7 ] || exit 11
        [ "$2" = gateway ] && [ "$3" = call ] && [ "$4" = gateway.restart.preflight ] && [ "$5" = --json ] && [ "$6" = --timeout ] && [ "$7" = 3000 ] || exit 12
        [ "$OPENCLAW_CONFIG_PATH" = "$HOME/.openclaw/openclaw.json" ] || exit 13
        [ "$OPENCLAW_GATEWAY_TOKEN" = fixture-local-token ] && [ -z "$OPENCLAW_GATEWAY_PASSWORD" ] || exit 14
        [ "$OPENCLAW_GATEWAY_URL" = ws://127.0.0.1:18999 ] || exit 15
        [ -z "$OPENCLAW_PROFILE$NODE_OPTIONS$OPENAI_API_KEY$BASH_ENV$ENV" ] || exit 16
        if IFS= read -r answer; then exit 17; fi
        printf '%s' '\(reachable)'
        """)
        let before = try Data(contentsOf: config)
        XCTAssertEqual(check(), .reachable)
        XCTAssertEqual(try Data(contentsOf: config), before)
        XCTAssertTrue(installer.isInstalled(configURL: config))
    }

    func testBusyPreflightStillProvesReachabilityWithoutRestartingOrClaimingActivity() {
        let busy = #"{"safe":false,"blockers":[{"kind":"cron-run","count":1},{"kind":"root-request","count":1}],"counts":{"queueSize":0,"pendingReplies":0,"embeddedRuns":0,"cronRuns":1,"backgroundExecSessions":0,"rootRequests":1,"agentRuns":0,"acpRuns":0,"mediaRuns":0,"totalActive":2}}"#
        XCTAssertEqual(OpenClawGatewayRestart.classifyConnectionCheck(Data(busy.utf8)), .reachable)
        let invalid = [
            accepted, "{}", "banner\n\(reachable)", "\(reachable)\n\(reachable)",
            reachable.replacingOccurrences(of: "\"safe\":true", with: "\"safe\":1"),
            reachable.replacingOccurrences(of: "\"safe\":true", with: "\"safe\":false"),
            reachable.replacingOccurrences(of: "\"safe\":true", with: "\"safe\":true,\"safe\":true"),
            reachable.replacingOccurrences(of: "\"queueSize\":0", with: "\"queueSize\":true"),
            reachable.replacingOccurrences(of: "\"queueSize\":0", with: "\"queueSize\":-1"),
            reachable.replacingOccurrences(of: "\"queueSize\":0", with: "\"queueSize\":0.5"),
            reachable.replacingOccurrences(of: "\"totalActive\":0", with: "\"totalActive\":1"),
            reachable.replacingOccurrences(of: "\"queueSize\":0", with: "\"queueSize\":1e100"),
            reachable.replacingOccurrences(of: "\"cronRuns\":0", with: "\"cronRuns\":1"),
            reachable.replacingOccurrences(of: "\"rootRequests\":0", with: "\"rootRequests\":true"),
            reachable.replacingOccurrences(of: "\"mediaRuns\":0,", with: ""),
            #"{"safe":true,"blockers":[],"counts":{"queueSize":0,"pendingReplies":0,"embeddedRuns":0,"activeTasks":0,"totalActive":0}}"#,
        ]
        for json in invalid {
            XCTAssertEqual(OpenClawGatewayRestart.classifyConnectionCheck(Data(json.utf8)), .unconfirmed)
        }
    }

    func testCheckFailuresAreBoundedAndDoNotFallbackToOtherProfiles() throws {
        XCTAssertEqual(check(), .executableUnavailable)
        try makeCLI()
        try makeNode("printf '%s' '\(reachable)'; exit 1")
        XCTAssertEqual(check(), .unconfirmed)
        try makeNode("exec /bin/sleep 30")
        XCTAssertEqual(check(timeout: 0.3), .unconfirmed)
        try makeNode("/usr/bin/head -c 20000 /dev/zero")
        XCTAssertEqual(check(), .unconfirmed)
        try makeNode("touch \"$HOME/was-run\"")
        try setAuthentication(["mode": "token", "token": "${INDIRECT}"])
        XCTAssertEqual(check(), .authenticationUnavailable)
        try write(#"{"name":"openclaw","version":"2026.9.29","bin":{"openclaw":"openclaw.mjs"}}"#,
                  to: package.appendingPathComponent("package.json"))
        XCTAssertEqual(check(), .unsupportedVersion)
        try installer.uninstall(configURL: config)
        XCTAssertEqual(check(), .installationUnavailable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("was-run").path))
    }

    private func check(timeout: TimeInterval = 3) -> OpenClawGatewayConnectionCheckResult {
        OpenClawGatewayRestart.checkDefaultProfile(homeDirectory: home, timeout: timeout)
    }

    func testExactSafeArgumentsDefaultProfileIsolatedEnvironmentAndClosedInput() throws {
        try makeCLI()
        try makeNode("""
        [ "$#" = 9 ] || exit 11
        expected_launcher_directory=$(cd "$HOME/.local/npm/lib/node_modules/openclaw" && /bin/pwd -P)
        [ "$1" = "$expected_launcher_directory/openclaw.mjs" ] || exit 12
        [ "$2" = gateway ] && [ "$3" = call ] && [ "$4" = gateway.restart.request ] && [ "$5" = --params ] && [ "$6" = '{"reason":"gateway.restart.safe"}' ] && [ "$7" = --json ] && [ "$8" = --timeout ] && [ "$9" = 8000 ] || exit 13
        [ "$OPENCLAW_CONFIG_PATH" = "$HOME/.openclaw/openclaw.json" ] || exit 14
        expected_profile=$(cd "$HOME/.openclaw" && /bin/pwd -P)
        [ "$OPENCLAW_STATE_DIR" = "$expected_profile" ] && [ "$PWD" = "$expected_profile" ] || exit 15
        [ "$OPENCLAW_GATEWAY_URL" = ws://127.0.0.1:18999 ] || exit 16
        [ -z "$OPENCLAW_PROFILE$NODE_OPTIONS$OPENAI_API_KEY$BASH_ENV$ENV" ] || exit 17
        [ "$OPENCLAW_DEFER_SHELL_ENV_FALLBACK" = 1 ] && [ "$NODE_DISABLE_COMPILE_CACHE" = 1 ] || exit 18
        [ "$TERM" = dumb ] && [ "$NO_COLOR" = 1 ] || exit 19
        [ "$OPENCLAW_GATEWAY_TOKEN" = fixture-local-token ] && [ -z "$OPENCLAW_GATEWAY_PASSWORD" ] || exit 22
        [ "${OPENCLAW_GATEWAY_PASSWORD+x}" = x ] || exit 23
        [ ! -t 0 ] || exit 20
        if IFS= read -r answer; then exit 21; fi
        printf '%s' '\(accepted)'
        """)
        let before = try Data(contentsOf: config)
        XCTAssertEqual(request(), .requestAccepted)
        XCTAssertEqual(try Data(contentsOf: config), before)
        XCTAssertTrue(installer.isInstalled(configURL: config))
    }

    func testPasswordAndTokenUseOnlyMatchingLocalCredentialWithoutChangingArguments() throws {
        try makeCLI()
        let literal = "fixture value with spaces; $(false) `false`"
        for mode in ["token", "password"] {
            try setAuthentication([
                "mode": mode,
                mode: "  \(literal)  ",
                mode == "token" ? "password" : "token": "unused-other-credential",
            ])
            let selected = mode == "token" ? "OPENCLAW_GATEWAY_TOKEN" : "OPENCLAW_GATEWAY_PASSWORD"
            let unused = mode == "token" ? "OPENCLAW_GATEWAY_PASSWORD" : "OPENCLAW_GATEWAY_TOKEN"
            try makeNode("""
            [ "$#" = 9 ] || exit 11
            [ "$2" = gateway ] && [ "$3" = call ] && [ "$4" = gateway.restart.request ] && [ "$5" = --params ] && [ "$6" = '{"reason":"gateway.restart.safe"}' ] && [ "$7" = --json ] && [ "$8" = --timeout ] && [ "$9" = 8000 ] || exit 12
            [ "$\(selected)" = '\(literal)' ] && [ -z "$\(unused)" ] || exit 13
            [ "$OPENCLAW_GATEWAY_URL" = ws://127.0.0.1:18999 ] || exit 14
            printf '%s' '\(accepted)'
            """)
            let before = try Data(contentsOf: config)
            XCTAssertEqual(request(), .requestAccepted)
            XCTAssertEqual(try Data(contentsOf: config), before)
        }
    }

    func testUnambiguousImplicitAuthenticationModeUsesItsOnlyLocalCredential() throws {
        try makeCLI()
        for field in ["token", "password"] {
            try setAuthentication([field: "fixture-implicit"])
            let selected = field == "token" ? "OPENCLAW_GATEWAY_TOKEN" : "OPENCLAW_GATEWAY_PASSWORD"
            try makeNode("""
            [ "$\(selected)" = fixture-implicit ] || exit 11
            printf '%s' '\(accepted)'
            """)
            XCTAssertEqual(request(), .requestAccepted)
        }
    }

    func testMissingUnsupportedAndIndirectAuthenticationNeverLaunchesOrFallsBack() throws {
        try makeCLI()
        try makeNode("touch \"$HOME/was-run\"")
        let unsupported: [Any] = [
            NSNull(), "token", [:],
            ["mode": "token"], ["mode": "password", "token": "wrong-mode"],
            ["mode": "none", "token": "unused"], ["mode": "trusted-proxy", "password": "unused"],
            ["mode": "future", "token": "unused"], ["mode": true, "token": "unused"],
            ["token": "one", "password": "two"],
            ["mode": "token", "token": true],
            ["mode": "token", "token": ["source": "env", "provider": "default", "id": "SECRET"]],
            ["mode": "token", "token": ["source": "file", "provider": "local", "id": "/token"]],
            ["mode": "password", "password": ["source": "exec", "id": "provider"]],
        ]
        for auth in unsupported {
            try setAuthentication(auth)
            let before = try Data(contentsOf: config)
            XCTAssertEqual(request(), .authenticationUnavailable)
            XCTAssertEqual(try Data(contentsOf: config), before)
        }
        try setAuthentication(nil)
        XCTAssertEqual(request(), .authenticationUnavailable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("was-run").path))
    }

    func testPlaceholderEmptyAndUnsafeCredentialsAreRejectedBeforeLaunching() throws {
        try makeCLI()
        try makeNode("touch \"$HOME/was-run\"")
        for value in ["", " \n\t", "${SECRET}", "$SECRET", "prefix-${SECRET}",
                      "secretref-env:SECRET", "__env__:SECRET", "invalid\0credential", String(repeating: "x", count: 4_097)] {
            for field in ["token", "password"] {
                try setAuthentication(["mode": field, field: value])
                XCTAssertEqual(request(), .authenticationUnavailable)
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("was-run").path))
    }

    func testIndirectConfigEnvironmentAndIncludesCannotAddAnotherCredential() throws {
        try makeCLI()
        try makeNode("touch \"$HOME/was-run\"")
        let original = try Data(contentsOf: config)
        let indirectSettings: [[String: Any]] = [
            ["env": ["OPENCLAW_GATEWAY_PASSWORD": "another-identity"]],
            ["env": ["vars": [" OPENCLAW_GATEWAY_PASSWORD ": "${OTHER_PASSWORD}"]]],
            ["env": ["OPENCLAW_GATEWAY_TOKEN": "another-token"]],
            ["env": ["vars": ["OPENCLAW_GATEWAY_PASSWORD": ""]]],
            ["env": "invalid"], ["env": ["vars": true]],
            ["$include": "other.json"],
            ["env": ["$include": "environment.json"]],
            ["env": ["vars": ["$include": "variables.json"]]],
            ["unused": [["$include": "nested.json"]]],
        ]
        for additions in indirectSettings {
            var root = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
            root.merge(additions) { _, new in new }
            try JSONSerialization.data(withJSONObject: root).write(to: config)
            XCTAssertEqual(request(), .authenticationUnavailable)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("was-run").path))
    }

    func testNativeRequestOutcomesAreNotRestartCompletion() throws {
        try makeCLI()
        for (status, safe, expected) in [
            ("scheduled", true, OpenClawGatewayRestartResult.requestAccepted),
            ("deferred", false, .deferredUntilIdle),
            ("coalesced", false, .alreadyPending),
            ("coalesced", true, .alreadyPending),
        ] {
            try makeNode("printf '%s' '{\"ok\":true,\"status\":\"\(status)\",\"preflight\":{\"safe\":\(safe),\"blockers\":[]},\"restart\":{}}'")
            XCTAssertEqual(request(), expected)
        }
    }

    func testUnsupportedMissingAndMalformedResultsNeverClaimSuccess() {
        let invalid = [
            #"{"ok":true,"status":"restarted"}"#,
            #"{"ok":1,"status":"scheduled","preflight":{"safe":true,"blockers":[]},"restart":{}}"#,
            #"{"ok":false,"status":"scheduled","preflight":{"safe":true,"blockers":[]},"restart":{}}"#,
            #"{"ok":true,"ok":false,"status":"scheduled","preflight":{"safe":true,"blockers":[]},"restart":{}}"#,
            #"{"ok":true,"status":"scheduled","preflight":{"safe":false,"blockers":[]},"restart":{}}"#,
            #"{"ok":true,"status":"deferred","preflight":{"safe":true,"blockers":[]},"restart":{}}"#,
            #"{"ok":true,"status":"scheduled","preflight":{"safe":true,"blockers":[]},"restart":{},}"#,
            "Gateway restarted", "banner\n\(accepted)", "\(accepted)\n\(accepted)",
        ]
        for text in invalid {
            XCTAssertEqual(OpenClawGatewayRestart.classifyResponse(Data(text.utf8)), .commandFailed)
        }
    }

    func testRPCReceiptUsesStdoutWhileDiagnosticStderrIsDiscarded() throws {
        try makeCLI()
        try makeNode("""
        printf '%s' 'vendor diagnostic output' >&2
        printf '%s' '\(accepted)'
        """)
        XCTAssertEqual(request(), .requestAccepted)
        let lifecycleWrapper = #"{"ok":true,"result":"scheduled","preflight":{"safe":true,"blockers":[]},"restart":{}}"#
        XCTAssertEqual(OpenClawGatewayRestart.classifyResponse(Data(lifecycleWrapper.utf8)), .commandFailed,
                       "Only the reviewed RPC response is accepted, not a different CLI wrapper")
    }

    func testMissingCLIAndNodeNeverFallBackToRealUserInstall() throws {
        XCTAssertEqual(request(), .executableUnavailable)
        try makeCLI()
        XCTAssertEqual(request(), .executableUnavailable)
        try makeNode("printf '%s' '\(accepted)'")
        XCTAssertEqual(request(), .requestAccepted)
    }

    func testGatewayServiceSelectsItsDirectNodeInsteadOfTheOlderGlobalNode() throws {
        try makeCLI()
        try makeNode("exit 40")
        let serviceNode = home.appendingPathComponent("runtime/node24/bin/node")
        let entry = package.appendingPathComponent("dist/index.js")
        try write("#!/bin/sh\nprintf '%s' '\(accepted)'\n", to: serviceNode, permissions: 0o700)
        try write("// fixture entry\n", to: entry)
        try writeGatewayService(arguments: [serviceNode.path, entry.path, "gateway", "--port", "18999"])
        XCTAssertEqual(request(), .requestAccepted)
    }

    func testGatewayServiceWrapperSelectsOnlyItsFixedNodeSlotWithoutReadingEnvironment() throws {
        try makeCLI()
        try makeNode("exit 40")
        let serviceNode = home.appendingPathComponent("runtime/node24/bin/node")
        let entry = package.appendingPathComponent("dist/index.js")
        let wrapper = profile.appendingPathComponent("service-env/ai.openclaw.gateway-env-wrapper.sh")
        let environment = profile.appendingPathComponent("service-env/ai.openclaw.gateway.env")
        try write("#!/bin/sh\nprintf '%s' '\(accepted)'\n", to: serviceNode, permissions: 0o700)
        try write("// fixture entry\n", to: entry)
        try write("#!/bin/sh\ntouch \"$HOME/wrapper-executed\"\nexit 50\n", to: wrapper, permissions: 0o700)
        // The environment file is deliberately absent; runtime selection
        // neither evaluates the wrapper nor consumes any secret environment.
        try writeGatewayService(arguments: [wrapper.path, environment.path, serviceNode.path, entry.path, "gateway"])
        XCTAssertEqual(request(), .requestAccepted)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("wrapper-executed").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: environment.path))
    }

    func testPresentInvalidGatewayServiceNeverFallsBackToGlobalNode() throws {
        try makeCLI()
        try makeNode("touch \"$HOME/global-executed\"\nprintf '%s' '\(accepted)'")
        let entry = package.appendingPathComponent("dist/index.js")
        try write("// fixture entry\n", to: entry)
        let invalid = [
            ["/usr/bin/env", node.path, entry.path, "gateway"],
            [node.path, launcher.path, "gateway"],
            [node.path, entry.path, "other"],
            ["node", entry.path, "gateway"],
            [profile.appendingPathComponent("other-wrapper.sh").path, "unused", node.path, entry.path, "gateway"],
        ]
        for arguments in invalid {
            try writeGatewayService(arguments: arguments)
            XCTAssertEqual(request(), .executableUnavailable)
        }
        try writeGatewayService(arguments: [node.path, entry.path, "gateway"], label: "another.gateway")
        XCTAssertEqual(request(), .executableUnavailable)
        try writeGatewayService(arguments: [node.path, entry.path, "gateway"])
        let service = home.appendingPathComponent("Library/LaunchAgents/ai.openclaw.gateway.plist")
        try FileManager.default.setAttributes([.posixPermissions: 0o666], ofItemAtPath: service.path)
        XCTAssertEqual(request(), .executableUnavailable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("global-executed").path))
    }

    func testLargeNativeSDKExportCatalogStillAllowsRuntimeDiscovery() throws {
        try makeCLI()
        let metadata = package.appendingPathComponent("package.json")
        var value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: metadata)) as? [String: Any])
        value["exports"] = Dictionary(uniqueKeysWithValues: (0..<1_500).map { index in
            ("./plugin-sdk/fixture-\(index)", [
                "types": "./dist/plugin-sdk/fixture-\(index).d.ts",
                "default": "./dist/plugin-sdk/fixture-\(index).js",
            ])
        })
        let data = try JSONSerialization.data(withJSONObject: value)
        XCTAssertGreaterThan(data.count, 128 * 1_024)
        try data.write(to: metadata)
        XCTAssertNoThrow(try LocalHooksInstaller.requireOpenClawRuntime(homeDirectory: home, systemBinDirectories: []))
        try makeNode("printf '%s' '\(reachable)'")
        XCTAssertEqual(check(), .reachable)
    }

    func testOversizedPackageMetadataIsRejectedBeforeExecution() throws {
        try makeCLI()
        let metadata = package.appendingPathComponent("package.json")
        var value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: metadata)) as? [String: Any])
        value["description"] = String(repeating: "x", count: 513 * 1_024)
        try JSONSerialization.data(withJSONObject: value).write(to: metadata)
        try makeNode("touch \"$HOME/was-run\"")
        XCTAssertThrowsError(try LocalHooksInstaller.requireOpenClawRuntime(homeDirectory: home, systemBinDirectories: []))
        XCTAssertEqual(check(), .executableUnavailable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("was-run").path))
    }

    func testNewerVersionAndForeignPackageNeverExecute() throws {
        try makeCLI()
        try makeNode("touch \"$HOME/was-run\"")
        let metadata = package.appendingPathComponent("package.json")
        try write(#"{"name":"openclaw","version":"2026.9.29","bin":{"openclaw":"openclaw.mjs"}}"#, to: metadata)
        XCTAssertEqual(request(), .unsupportedVersion)
        try write(#"{"name":"foreign","version":"2026.9.8","bin":{"openclaw":"openclaw.mjs"}}"#, to: metadata)
        XCTAssertEqual(request(), .executableUnavailable)
        try write(#"{"name":"openclaw","version":"2026.9.8","bin":{"openclaw":"other.mjs"}}"#, to: metadata)
        XCTAssertEqual(request(), .executableUnavailable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("was-run").path))
    }

    func testUnsafeExecutableAndArbitraryShimAreRejected() throws {
        try makeCLI()
        try makeNode("touch \"$HOME/was-run\"")
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: node.path)
        XCTAssertEqual(request(), .executableUnavailable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: node.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: launcher.path)
        XCTAssertEqual(request(), .executableUnavailable)
        let alias = home.appendingPathComponent(".local/npm/bin/openclaw")
        try FileManager.default.removeItem(at: alias)
        try write("#!/bin/sh\nexit 0\n", to: alias, permissions: 0o700)
        XCTAssertEqual(request(), .executableUnavailable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("was-run").path))
    }

    func testRevokedAccessAndForeignObserverFailBeforeRequest() throws {
        try makeCLI()
        try makeNode("touch \"$HOME/was-run\"")
        let original = try Data(contentsOf: config)
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        var plugins = try XCTUnwrap(root["plugins"] as? [String: Any])
        plugins["entries"] = ["dev-island": ["enabled": true, "hooks": ["allowConversationAccess": false]]]
        root["plugins"] = plugins
        try JSONSerialization.data(withJSONObject: root).write(to: config)
        XCTAssertEqual(request(), .installationUnavailable)
        try original.write(to: config)
        try write("foreign", to: profile.appendingPathComponent("hooks/dev-island/index.js"))
        XCTAssertEqual(request(), .installationUnavailable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("was-run").path))
    }

    func testRemoteTLSMissingModeAndInvalidPortsDoNotRestartAnything() throws {
        try makeCLI()
        try makeNode("touch \"$HOME/was-run\"")
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String: Any])
        let gateways: [[String: Any]] = [
            ["mode": "remote", "remote": ["url": "wss://example.invalid"]],
            ["mode": "local", "tls": ["enabled": true]], [:],
            ["mode": "local", "port": true], ["mode": "local", "port": "18789"],
            ["mode": "local", "port": 0], ["mode": "local", "port": 65_536],
            ["mode": "local", "port": 18_789.5],
        ]
        for gateway in gateways {
            root["gateway"] = gateway
            try JSONSerialization.data(withJSONObject: root).write(to: config)
            XCTAssertEqual(request(), .installationUnavailable)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("was-run").path))
    }

    func testRelocatedProfileKeepsNativeConfigPathAndCanonicalWorkingDirectory() throws {
        try makeCLI()
        try makeNode("""
        [ -L "$HOME/.openclaw" ] || exit 22
        [ "$OPENCLAW_CONFIG_PATH" = "$HOME/.openclaw/openclaw.json" ] || exit 23
        expected_profile=$(cd "$HOME/relocated OpenClaw" && /bin/pwd -P)
        [ "$OPENCLAW_STATE_DIR" = "$expected_profile" ] || exit 24
        [ "$PWD" = "$OPENCLAW_STATE_DIR" ] || exit 25
        printf '%s' '\(accepted)'
        """)
        let relocated = home.appendingPathComponent("relocated OpenClaw")
        try FileManager.default.moveItem(at: profile, to: relocated)
        try FileManager.default.createSymbolicLink(at: profile, withDestinationURL: relocated)
        XCTAssertEqual(request(), .requestAccepted)
    }

    func testTimeoutOverflowAndNonzeroExitAreBoundedAndNeverRetried() throws {
        try makeCLI()
        try makeNode("printf 'request sent\\n' >> \"$HOME/request-marker\"; exec /bin/sleep 30")
        let start = Date()
        // Leave time for the shell's first instruction under a loaded test
        // runner; the process deadline itself begins immediately after spawn.
        XCTAssertEqual(request(timeout: 1), .timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        let marker = home.appendingPathComponent("request-marker")
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path),
                      "A timeout can occur after submission; it must not be called an unsubmitted request")
        XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), "request sent\n",
                       "The submitted restart request must run exactly once and never be retried")
        try makeNode("/usr/bin/head -c 20000 /dev/zero")
        XCTAssertEqual(request(), .outputLimitExceeded)
        try makeNode("printf '%s' '\(accepted)'; exit 1")
        XCTAssertEqual(request(), .commandFailed)
        try makeNode("touch \"$HOME/was-run\"")
        XCTAssertEqual(request(timeout: 11), .commandFailed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("was-run").path))
    }

    private func request(timeout: TimeInterval = 3) -> OpenClawGatewayRestartResult {
        OpenClawGatewayRestart.requestDefaultProfile(homeDirectory: home, timeout: timeout)
    }

    private func setAuthentication(_ auth: Any?) throws {
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String: Any])
        var gateway = try XCTUnwrap(root["gateway"] as? [String: Any])
        gateway["auth"] = auth
        // A remote credential is never a fallback for the pinned local profile.
        gateway["remote"] = ["token": "unrelated-remote-token", "password": "unrelated-remote-password"]
        root["gateway"] = gateway
        try JSONSerialization.data(withJSONObject: root).write(to: config)
    }

    private func makeCLI() throws {
        try write("#!/usr/bin/env node\n", to: launcher, permissions: 0o700)
        try write(#"{"name":"openclaw","version":"2026.9.8","bin":{"openclaw":"openclaw.mjs"}}"#,
                  to: package.appendingPathComponent("package.json"))
        let alias = home.appendingPathComponent(".local/npm/bin/openclaw")
        try FileManager.default.createDirectory(at: alias.deletingLastPathComponent(), withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: launcher)
    }

    private func writeGatewayService(arguments: [String], label: String = "ai.openclaw.gateway") throws {
        let plist: [String: Any] = ["Label": label, "ProgramArguments": arguments]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try write(String(decoding: data, as: UTF8.self),
                  to: home.appendingPathComponent("Library/LaunchAgents/ai.openclaw.gateway.plist"))
    }

    private func makeNode(_ body: String) throws {
        try write("#!/bin/sh\n\(body)\n", to: node, permissions: 0o700)
    }

    private func write(_ text: String, to url: URL, permissions: Int = 0o600) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }
}
