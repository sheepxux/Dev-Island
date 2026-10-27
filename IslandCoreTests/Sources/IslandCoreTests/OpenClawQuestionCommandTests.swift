import Foundation
import XCTest
@testable import IslandCore

final class OpenClawQuestionCommandTests: XCTestCase {
    private var home: URL!
    private var config: URL { home.appendingPathComponent(".openclaw/openclaw.json") }
    private var package: URL { home.appendingPathComponent(".local/npm/lib/node_modules/openclaw") }
    private var node: URL { home.appendingPathComponent(".local/node/bin/node") }

    override func setUpWithError() throws {
        let temporary = ProcessInfo.processInfo.environment["DEV_ISLAND_TEST_TMPDIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        home = temporary.appendingPathComponent("OpenClawQuestions-\(UUID().uuidString)")
        try write(#"{"gateway":{"mode":"local","bind":"loopback","port":18999,"auth":{"mode":"token","token":"fixture-token"}}}"#, at: config)
        try LocalHooksInstaller(.openClaw).install(configURL: config, allowOpenClawConversationAccess: true)
        try write("#!/usr/bin/env node\n", at: package.appendingPathComponent("openclaw.mjs"), executable: true)
        try write(#"{"name":"openclaw","version":"2026.9.8","bin":{"openclaw":"openclaw.mjs"},"type":"module"}"#, at: package.appendingPathComponent("package.json"))
        try write("export async function callGatewayFromCli() {}\n", at: package.appendingPathComponent("dist/plugin-sdk/gateway-runtime.js"))
        let command = home.appendingPathComponent(".local/npm/bin/openclaw")
        try FileManager.default.createDirectory(at: command.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: command, withDestinationURL: package.appendingPathComponent("openclaw.mjs"))
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }

    private func write(_ source: String, at url: URL, executable: Bool = false) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(source.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: executable ? 0o700 : 0o600], ofItemAtPath: url.path)
    }

    private func fakeNode(_ script: String) throws { try write("#!/bin/sh\n" + script, at: node, executable: true) }
    private func executeQuestionCommandFixture(_ method: OpenClawQuestionMethod = .list, params: String = "{}", timeout: TimeInterval = 3,
                     binding: OpenClawQuestionCommandBinding? = nil) throws -> Data {
        try OpenClawQuestionCommand.run(method: method, params: Data(params.utf8), home: home,
                                       systemBins: [], timeout: timeout, binding: binding)
    }

    func testPrivateChildEnvironmentAndFixedInvocationNeverPutAnswerInArguments() throws {
        try fakeNode("""
        [ "$#" = 3 ] && [ "$1" = --input-type=module ] && [ "$2" = --eval ] || exit 10
        case "$3" in *PRIVATE_ANSWER*) exit 11;; esac
        [ "$DEV_ISLAND_QUESTION_METHOD" = question.resolve ] || exit 12
        [ "$DEV_ISLAND_QUESTION_PARAMS" = '{"id":"fixture","answers":{"answers":{"theme":["PRIVATE_ANSWER"]}}}' ] || exit 13
        [ "$OPENCLAW_GATEWAY_TOKEN" = fixture-token ] && [ -z "$OPENCLAW_GATEWAY_PASSWORD" ] || exit 14
        [ "$OPENCLAW_GATEWAY_URL" = ws://127.0.0.1:18999 ] || exit 15
        [ -z "$NODE_OPTIONS$OPENAI_API_KEY$OPENCLAW_PROFILE$BASH_ENV$ENV" ] || exit 16
        [ "$NODE_DISABLE_COMPILE_CACHE" = 1 ] && [ "$OPENCLAW_DEFER_SHELL_ENV_FALLBACK" = 1 ] || exit 17
        if IFS= read -r line; then exit 18; fi
        printf '%s' '{"ok":true,"result":{"status":"answered"}}'
        """)
        let before = try Data(contentsOf: config)
        let result = try executeQuestionCommandFixture(.resolve, params: #"{"id":"fixture","answers":{"answers":{"theme":["PRIVATE_ANSWER"]}}}"#)
        XCTAssertEqual(try OpenClawQuestionProtocol.object(result)["status"] as? String, "answered")
        XCTAssertEqual(try Data(contentsOf: config), before)
    }

    func testLongAnswerUsesBoundedPrivateEnvironmentAndOversizeNeverSpawns() throws {
        try fakeNode("""
        [ "${#DEV_ISLAND_QUESTION_PARAMS}" -gt 4096 ] || exit 10
        printf '%s' '{"ok":true,"result":{"status":"answered"}}'
        """)
        let params = "{\"id\":\"fixture\",\"answers\":{\"answers\":{\"theme\":[\"" + String(repeating: "a", count: 48_000) + "\"]}}}"
        XCTAssertNoThrow(try executeQuestionCommandFixture(.resolve, params: params))
        try fakeNode("touch \"$HOME/executed\"\n")
        XCTAssertThrowsError(try executeQuestionCommandFixture(.resolve, params: String(repeating: "a", count: 65_537))) {
            XCTAssertEqual($0 as? OpenClawQuestionFailure, .invalidAnswer)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("executed").path))
    }

    func testRevokedLifetimeStopsAnAlreadyRunningQuestionChild() async throws {
        try fakeNode("touch \"$HOME/started\"\nexec /bin/sleep 5\n")
        let fixtureHome = home!, lifetime = OpenClawApprovalPermit()
        let operation = Task.detached {
            (try? OpenClawQuestionCommand.run(method: .list, params: Data("{}".utf8), home: fixtureHome,
                systemBins: [], timeout: 3, lifetime: lifetime)) == nil
        }
        let deadline = Date().addingTimeInterval(2)
        while !FileManager.default.fileExists(atPath: fixtureHome.appendingPathComponent("started").path), Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixtureHome.appendingPathComponent("started").path))
        let stoppedAt = Date()
        lifetime.revoke()
        let cancelled = await operation.value
        XCTAssertTrue(cancelled)
        XCTAssertLessThan(Date().timeIntervalSince(stoppedAt), 1)
    }

    func testOldOrUnknownVersionCannotRunQuestions() throws {
        try fakeNode("touch \"$HOME/executed\"\n")
        for version in ["2026.6.6", "2026.9.9"] {
            try write("{\"name\":\"openclaw\",\"version\":\"\(version)\",\"bin\":{\"openclaw\":\"openclaw.mjs\"}}", at: package.appendingPathComponent("package.json"))
            XCTAssertThrowsError(try executeQuestionCommandFixture()) { XCTAssertEqual($0 as? OpenClawQuestionFailure, .unsupportedVersion) }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("executed").path))
    }

    func testNativeErrorsRemainCategoricalAndOutputIsBounded() throws {
        for (reason, expected) in [("QUESTION_NOT_FOUND", OpenClawQuestionFailure.notFound),
                                   ("QUESTION_ALREADY_TERMINAL", .alreadyTerminal), ("QUESTION_INVALID_ANSWER", .invalidAnswer)] {
            try fakeNode("printf '%s' '{\"ok\":false,\"reason\":\"\(reason)\"}'; exit 1\n")
            XCTAssertThrowsError(try executeQuestionCommandFixture()) { XCTAssertEqual($0 as? OpenClawQuestionFailure, expected) }
        }
        try fakeNode("exec /bin/sleep 10\n")
        XCTAssertThrowsError(try executeQuestionCommandFixture(timeout: 0.2))
        try fakeNode("/usr/bin/head -c 270000 /dev/zero\n")
        XCTAssertThrowsError(try executeQuestionCommandFixture())
    }

    func testProfileChangeCannotReuseAnEarlierQuestionRead() throws {
        try fakeNode("printf '%s' '{\"ok\":true,\"result\":{\"questions\":[]}}'\n")
        let binding = OpenClawQuestionCommandBinding()
        _ = try executeQuestionCommandFixture(binding: binding)
        let initial = try String(contentsOf: config, encoding: .utf8)
        try write(initial.replacingOccurrences(of: "18999", with: "18998"), at: config)
        XCTAssertThrowsError(try executeQuestionCommandFixture(.get, params: #"{"id":"fixture"}"#, binding: binding)) {
            XCTAssertEqual($0 as? OpenClawQuestionFailure, .installationUnavailable)
        }
        let withoutRead = OpenClawQuestionCommandBinding()
        XCTAssertThrowsError(try executeQuestionCommandFixture(.get, params: #"{"id":"fixture"}"#, binding: withoutRead))
    }
}
