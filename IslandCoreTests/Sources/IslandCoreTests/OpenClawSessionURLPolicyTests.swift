import Darwin
import Foundation
import XCTest
@testable import IslandCore

final class OpenClawSessionURLPolicyTests: XCTestCase {
    func testControlUIFallbackDoesNotInventASessionOrCarryAuthentication() throws {
        let data = Data(#"{"gateway":{"mode":"local","port":18999,"controlUi":{"basePath":"/tools/openclaw"},"auth":{"token":"private-token"}}}"#.utf8)
        let url = try XCTUnwrap(OpenClawSessionURLPolicy.controlUIURL(configuration: data))
        XCTAssertEqual(url.absoluteString, "http://127.0.0.1:18999/tools/openclaw/")
        XCTAssertNil(URLComponents(url: url, resolvingAgainstBaseURL: false)?.query)
    }

    func testDefaultRouteUsesTheNativeKeyAndNeverTaskURLOrAuthentication() throws {
        let task = task(id: "agent:main:desktop+room/&next=https://evil.invalid?token=x#片段")
        let config = #"{"gateway":{"mode":"local","auth":{"token":"private-token","password":"private-password"}}}"#
        let url = try XCTUnwrap(link(task, config))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "http")
        XCTAssertEqual(components.host, "127.0.0.1")
        XCTAssertEqual(components.port, 18_789)
        XCTAssertEqual(components.path, "/chat")
        XCTAssertEqual(components.queryItems, [URLQueryItem(name: "session", value: task.id)])
        XCTAssertTrue(url.absoluteString.contains("desktop%2Broom%2F%26next%3D"))
        XCTAssertFalse(url.absoluteString.contains("private-"))
        XCTAssertNil(components.user)
        XCTAssertNil(components.password)
        XCTAssertNil(components.fragment)
    }

    func testConfiguredPortAndNativeBasePathNormalizationArePreserved() {
        for base in ["/tools/openclaw", "tools/openclaw/", " /tools/openclaw/ "] {
            let config = """
            {"gateway":{"mode":"local","port":18999,"controlUi":{"enabled":true,"basePath":"\(base)"},"tls":{"enabled":false}}}
            """
            XCTAssertEqual(link(task(), config)?.absoluteString,
                "http://127.0.0.1:18999/tools/openclaw/chat?session=agent%3Amain%3Amain")
        }
        for base in ["", "/", " "] {
            XCTAssertEqual(link(task(), """
                {"gateway":{"mode":"local","controlUi":{"basePath":"\(base)"}}}
                """)?.path, "/chat")
        }
    }

    func testUnsupportedOrAmbiguousConfigurationKeepsAppFallback() {
        let rejected = [
            "{}", #"{"gateway":{}}"#,
            #"{"gateway":{"mode":"remote","remote":{"url":"https://remote.invalid"}}}"#,
            #"{"gateway":{"mode":"local","controlUi":{"enabled":false}}}"#,
            #"{"gateway":{"mode":"local","controlUi":{"enabled":1}}}"#,
            #"{"gateway":{"mode":"local","controlUi":false}}"#,
            #"{"gateway":{"mode":"local","tls":{"enabled":true}}}"#,
            #"{"gateway":{"mode":"local","tls":{"enabled":"false"}}}"#,
            #"{"gateway":{"mode":"local","tls":false}}"#,
            #"{"gateway":{"mode":"local","bind":"tailnet"}}"#,
            #"{"gateway":{"mode":"local","bind":"auto"}}"#,
            #"{"gateway":{"mode":"local","bind":"custom","customBindHost":"192.168.1.10"}}"#,
            #"{"$include":"elsewhere.json","gateway":{"mode":"local"}}"#,
            #"{"gateway":{"mode":"local","controlUi":{"$include":"elsewhere.json"}}}"#,
            #"{"env":{"OPENCLAW_GATEWAY_PORT":"19000"},"gateway":{"mode":"local"}}"#,
            #"{"env":{"vars":{"OPENCLAW_CONFIG_PATH":"elsewhere.json"}},"gateway":{"mode":"local"}}"#,
            #"{"gateway":{"mode":"local","mode":"local"}}"#,
        ]
        for config in rejected {
            XCTAssertNil(link(task(), config), config)
            XCTAssertNil(OpenClawSessionURLPolicy.controlUIURL(configuration: Data(config.utf8)), config)
        }
        for port in ["0", "65536", "-1", "true", "1.5", "1e100", #""18999""#, "null"] {
            XCTAssertNil(link(task(), """
                {"gateway":{"mode":"local","port":\(port)}}
                """), port)
        }
        for path in ["//other.invalid", "/a//b", "/a/../b", "/a/./b", "/a%2Fb", "/a?token=x", "/a#x", "${BASE_PATH}"] {
            XCTAssertNil(link(task(), """
                {"gateway":{"mode":"local","controlUi":{"basePath":"\(path)"}}}
                """), path)
        }
    }

    func testOnlyUnchangedNativeConversationKeysCanNavigate() {
        let config = #"{"gateway":{"mode":"local"}}"#
        for key in ["", "main", "gateway:startup", "agent::main", "agent:main:",
                    "agent:main:cron:job", "agent:main:subagent:child", "agent:main:heartbeat",
                    " agent:main:main", "agent:main:main\n", String(repeating: "a", count: 20_000)] {
            XCTAssertNil(link(task(id: key), config), key)
        }
        XCTAssertNil(link(task(source: "codex"), config))
        XCTAssertNil(link(task(source: "hermes"), config))
        for bind in ["loopback", "lan", "custom"] {
            XCTAssertNotNil(link(task(), """
                {"gateway":{"mode":"local","bind":"\(bind)","customBindHost":"127.0.0.1"}}
                """))
        }
    }

    func testDefaultProfileRequiresManagedInstallationAndOnlyReadsIt() throws {
        let root = ProcessInfo.processInfo.environment["DEV_ISLAND_TEST_TMPDIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        let home = root.appendingPathComponent("openclaw-navigation-\(UUID().uuidString)", isDirectory: true)
        let profile = home.appendingPathComponent(".openclaw", isDirectory: true)
        let config = profile.appendingPathComponent("openclaw.json")
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try Data(#"{"gateway":{"mode":"local","port":18999}}"#.utf8).write(to: config)
        XCTAssertNil(OpenClawSessionURLPolicy.defaultProfileURL(for: task(), homeDirectory: home, environment: [:]))
        XCTAssertNil(OpenClawSessionURLPolicy.defaultControlUIURL(homeDirectory: home, environment: [:]))
        try LocalHooksInstaller(.openClaw).install(configURL: config, allowOpenClawConversationAccess: true)
        let before = try Data(contentsOf: config)
        XCTAssertEqual(OpenClawSessionURLPolicy.defaultProfileURL(for: task(), homeDirectory: home, environment: [:])?.absoluteString,
            "http://127.0.0.1:18999/chat?session=agent%3Amain%3Amain")
        XCTAssertEqual(try Data(contentsOf: config), before)
        XCTAssertEqual(OpenClawSessionURLPolicy.defaultControlUIURL(homeDirectory: home, environment: [:])?.absoluteString,
            "http://127.0.0.1:18999/")
        XCTAssertNil(OpenClawSessionURLPolicy.defaultControlUIURL(homeDirectory: home, environment: ["OPENCLAW_PROFILE": "other"]))
        XCTAssertNil(OpenClawSessionURLPolicy.defaultProfileURL(
            for: task(), homeDirectory: home, environment: ["OPENCLAW_PROFILE": "other"]))
        XCTAssertNil(OpenClawSessionURLPolicy.defaultProfileURL(
            for: task(), homeDirectory: home, environment: ["OPENCLAW_GATEWAY_PORT": "20000"]))
        for dotenv in [home.appendingPathComponent(".env"), profile.appendingPathComponent(".env"),
                       home.appendingPathComponent(".config/openclaw/gateway.env")] {
            try FileManager.default.createDirectory(at: dotenv.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("OPENCLAW_GATEWAY_PORT=20000\n".utf8).write(to: dotenv)
            XCTAssertNil(OpenClawSessionURLPolicy.defaultProfileURL(for: task(), homeDirectory: home, environment: [:]))
            XCTAssertNil(OpenClawSessionURLPolicy.defaultControlUIURL(homeDirectory: home, environment: [:]))
            try FileManager.default.removeItem(at: dotenv)
        }
    }

    func testExactDefaultProfileDotEnvSupportsRegularAndAliasedProfilesOnly() throws {
        let temporary = ProcessInfo.processInfo.environment["DEV_ISLAND_TEST_TMPDIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        for alias in [false, true] {
            let root = temporary.appendingPathComponent("openclaw-navigation-dotenv-\(UUID().uuidString)", isDirectory: true)
            let home = root.appendingPathComponent("home", isDirectory: true)
            let profile = home.appendingPathComponent(".openclaw", isDirectory: true)
            let physical = alias ? root.appendingPathComponent("physical profile", isDirectory: true) : profile
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: physical, withIntermediateDirectories: true)
            if alias { try FileManager.default.createSymbolicLink(at: profile, withDestinationURL: physical) }
            let config = profile.appendingPathComponent("openclaw.json")
            let dotenv = profile.appendingPathComponent(".env")
            try Data(#"{"gateway":{"mode":"local","port":18999}}"#.utf8).write(to: config)
            try LocalHooksInstaller(.openClaw).install(configURL: config, allowOpenClawConversationAccess: true)
            let originalConfig = try Data(contentsOf: config)
            let expectedText = "OPENCLAW_STATE_DIR=\"\(profile.path)\"\n"
                + "OPENCLAW_CONFIG_PATH=\"\(try physicalPath(physical))/openclaw.json\"\n"
            let expected = Data(expectedText.utf8)
            XCTAssertEqual(OpenClawSessionURLPolicy.defaultProfileDotEnv(homeDirectory: home), expected)
            try expected.write(to: dotenv)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dotenv.path)
            XCTAssertEqual(OpenClawSessionURLPolicy.defaultProfileURL(for: task(), homeDirectory: home, environment: [:])?.absoluteString,
                "http://127.0.0.1:18999/chat?session=agent%3Amain%3Amain")
            XCTAssertEqual(OpenClawSessionURLPolicy.defaultControlUIURL(homeDirectory: home, environment: [:])?.absoluteString,
                "http://127.0.0.1:18999/")
            for environment in [["OPENCLAW_STATE_DIR": profile.path], ["OPENCLAW_CONFIG_PATH": config.path]] {
                XCTAssertNil(OpenClawSessionURLPolicy.defaultControlUIURL(homeDirectory: home, environment: environment))
            }

            let rejected = [
                expectedText + "OPENCLAW_GATEWAY_PORT=20000\n",
                expectedText.replacingOccurrences(of: "OPENCLAW_STATE_DIR=\"\(profile.path)\"", with: "OPENCLAW_STATE_DIR=\"/other/profile\""),
                "OPENCLAW_STATE_DIR=\"\(profile.path)\"\nOPENCLAW_CONFIG_PATH=\"/other/openclaw.json\"\n",
                expectedText + "OPENCLAW_STATE_DIR=\"\(profile.path)\"\n",
                expectedText + "# extra line\n",
                expectedText.replacingOccurrences(of: "\n", with: "\r\n"),
                String(repeating: "a", count: 4_097),
            ]
            for text in rejected {
                try Data(text.utf8).write(to: dotenv)
                XCTAssertNil(OpenClawSessionURLPolicy.defaultProfileURL(for: task(), homeDirectory: home, environment: [:]))
                XCTAssertNil(OpenClawSessionURLPolicy.defaultControlUIURL(homeDirectory: home, environment: [:]))
            }
            try expected.write(to: dotenv)
            try FileManager.default.setAttributes([.posixPermissions: 0o666], ofItemAtPath: dotenv.path)
            XCTAssertNil(OpenClawSessionURLPolicy.defaultControlUIURL(homeDirectory: home, environment: [:]))
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dotenv.path)
            for other in [home.appendingPathComponent(".env"), home.appendingPathComponent(".config/openclaw/gateway.env")] {
                try FileManager.default.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("OPENCLAW_GATEWAY_PORT=20000\n".utf8).write(to: other)
                XCTAssertNil(OpenClawSessionURLPolicy.defaultControlUIURL(homeDirectory: home, environment: [:]))
                try FileManager.default.removeItem(at: other)
            }
            let source = profile.appendingPathComponent("dotenv-source")
            try FileManager.default.moveItem(at: dotenv, to: source)
            try FileManager.default.createSymbolicLink(at: dotenv, withDestinationURL: source)
            XCTAssertNil(OpenClawSessionURLPolicy.defaultControlUIURL(homeDirectory: home, environment: [:]))
            XCTAssertEqual(try Data(contentsOf: config), originalConfig)
            XCTAssertEqual(try Data(contentsOf: source), expected)
        }
    }

    /// The product writes the physical path the kernel reports. Foundation's
    /// `resolvingSymlinksInPath()` strips `/private` from temporary paths on
    /// some macOS releases and keeps it on others, so the expectation asks
    /// the kernel directly instead of depending on the host's Foundation.
    private func physicalPath(_ url: URL) throws -> String {
        let resolved = try XCTUnwrap(Darwin.realpath(url.path, nil))
        defer { Darwin.free(resolved) }
        return String(cString: resolved)
    }

    func testDefaultProfileDotEnvRejectsPathsThatNeedEscaping() throws {
        let temporary = ProcessInfo.processInfo.environment["DEV_ISLAND_TEST_TMPDIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        let root = temporary.appendingPathComponent("openclaw-navigation-dotenv-paths-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for (index, character) in ["\"", "'", "\\", "\n", "\r", "\t", "$", "`"].enumerated() {
            let home = root.appendingPathComponent("home-\(index)", isDirectory: true)
            let unsafeHome = root.appendingPathComponent("unsafe-\(index)-\(character)", isDirectory: true)
            let unsafeProfile = unsafeHome.appendingPathComponent(".openclaw", isDirectory: true)
            try FileManager.default.createDirectory(at: unsafeProfile, withIntermediateDirectories: true)
            XCTAssertNil(OpenClawSessionURLPolicy.defaultProfileDotEnv(homeDirectory: unsafeHome))
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".openclaw"), withDestinationURL: unsafeProfile)
            XCTAssertNil(OpenClawSessionURLPolicy.defaultProfileDotEnv(homeDirectory: home))
        }
    }

    private func link(_ task: AgentTask, _ config: String) -> URL? {
        OpenClawSessionURLPolicy.url(for: task, configuration: Data(config.utf8))
    }

    private func task(id: String = "agent:main:main", source: String = "openclaw") -> AgentTask {
        AgentTask(id: id, source: source, title: "OpenClaw", status: .running,
            createdAt: .now, updatedAt: .now, taskURL: "openclaw://agent?message=must-not-run")
    }
}
