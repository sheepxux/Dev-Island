import Foundation
import CryptoKit
import XCTest
@testable import IslandCore

final class HermesNativeApprovalCoreTests: XCTestCase {
    func testPinnedNativeQueueShapeOffersOnlyOnceAndDeny() throws {
        // Native tools/approval.py:862 omits choices in queued entries. Its
        // server._approval_request_payload always adds once and deny.
        let request = try HermesNativeApprovalRequest.decode(HermesApprovalFixture.payload(), identity: HermesApprovalFixture.identity)
        XCTAssertEqual(request.choices, [.once, .deny])
        XCTAssertEqual(request.command, "printf fixture")
        XCTAssertEqual(request.entry().taskIdentity, .init(source: "hermes", id: "stored-fixture"))
    }

    func testExplicitChoicesNeverGainAnUnadvertisedChoice() throws {
        for (offered, expected) in [(["deny"], [HermesNativeApprovalChoice.deny]),
                                     (["once", "session", "always", "deny"], [.once, .deny])] {
            var value = HermesApprovalFixture.payload(); value["choices"] = offered
            XCTAssertEqual(try HermesNativeApprovalRequest.decode(value, identity: HermesApprovalFixture.identity).choices, expected)
        }
        for offered: Any in [[], ["session"], ["once", "once"], ["unknown"], NSNull(), "once"] {
            var value = HermesApprovalFixture.payload(); value["choices"] = offered
            XCTAssertThrowsError(try HermesNativeApprovalRequest.decode(value, identity: HermesApprovalFixture.identity))
        }
    }

    func testPayloadRevisionChangesWithoutChangingRequestIdentity() throws {
        let original = try HermesApprovalFixture.request()
        for (key, replacement): (String, Any) in [("command", "printf changed"), ("description", "Changed scope"),
                                                  ("allow_session", false), ("additional_native_policy", true)] {
            var value = HermesApprovalFixture.payload(); value[key] = replacement
            let changed = try HermesNativeApprovalRequest.decode(value, identity: HermesApprovalFixture.identity)
            XCTAssertEqual(original.id, changed.id)
            XCTAssertNotEqual(original.revision, changed.revision)
        }
        let changedOwner = HermesApprovalIdentity(pid: 77, startedAt: 200, port: 3333, leaseID: "new-lease",
            runtimeID: "runtime-fixture", sessionID: "stored-fixture", observerFingerprint: HermesApprovalFixture.observerFingerprint)
        XCTAssertNotEqual(original.id, try HermesNativeApprovalRequest.decode(HermesApprovalFixture.payload(), identity: changedOwner).id)
    }

    func testMalformedOrOversizedApprovalCannotBeDisplayed() {
        for (key, bad): (String, Any) in [("request_id", ""), ("request_id", "../bad"),
            ("command", ""), ("command", String(repeating: "x", count: 32_769)),
            ("command", "x\0y"), ("description", String(repeating: "x", count: 8_193))] {
            var value = HermesApprovalFixture.payload(); value[key] = bad
            XCTAssertThrowsError(try HermesNativeApprovalRequest.decode(value, identity: HermesApprovalFixture.identity))
        }
    }

    func testExactNativeDecisionShapeCannotFallBackToFIFOOrAll() throws {
        let request = try HermesApprovalFixture.request()
        let params = try HermesNativeApprovalWire.sessionParams(request.identity, request: request, choice: .deny)
        let bytes = try HermesNativeApprovalWire.request(id: "fixture", method: "approval.respond", params: params)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let p = try XCTUnwrap(root["params"] as? [String: Any])
        XCTAssertEqual(root["method"] as? String, "approval.respond")
        XCTAssertEqual(p["session_id"] as? String, request.identity.runtimeID)
        XCTAssertEqual(p["request_id"] as? String, request.requestID)
        XCTAssertEqual(p["choice"] as? String, "deny")
        XCTAssertEqual(p["profile"] as? String, "default")
        XCTAssertEqual(p["all"] as? Bool, false)
        XCTAssertThrowsError(try HermesNativeApprovalWire.request(id: "fixture", method: "session.activate", params: params))
    }

    func testNativeReceiptsRequireExactIntegerZeroOrOne() throws {
        XCTAssertEqual(try HermesNativeApprovalWire.resolved(Data(#"{"resolved":1}"#.utf8)), 1)
        XCTAssertEqual(try HermesNativeApprovalWire.resolved(Data(#"{"resolved":0}"#.utf8)), 0)
        for value in ["true", "2", "-1", "null", "\"1\"", "1.5"] {
            XCTAssertThrowsError(try HermesNativeApprovalWire.resolved(Data("{\"resolved\":\(value)}".utf8)))
        }
    }

    func testNativeRowsMustMatchBothRuntimeAndDurableIdentityAndBeWaiting() throws {
        for status in ["working", "idle", "starting"] {
            XCTAssertTrue(try HermesNativeApprovalWire.waiting(HermesApprovalFixture.rows(status: status),
                candidates: [HermesApprovalFixture.identity]).isEmpty)
        }
        XCTAssertEqual(try HermesNativeApprovalWire.waiting(HermesApprovalFixture.rows(),
            candidates: [HermesApprovalFixture.identity]), [HermesApprovalFixture.identity])
        let foreign = HermesApprovalIdentity(pid: 77, startedAt: 100, port: 3333,
            leaseID: "lease-fixture", runtimeID: "other-runtime", sessionID: "stored-fixture",
            observerFingerprint: HermesApprovalFixture.observerFingerprint)
        XCTAssertTrue(try HermesNativeApprovalWire.waiting(HermesApprovalFixture.rows(), candidates: [foreign]).isEmpty)
    }

    func testDuplicatePendingIDsAreRejected() throws {
        let data = try JSONSerialization.data(withJSONObject: ["approvals": [HermesApprovalFixture.payload(), HermesApprovalFixture.payload()]])
        XCTAssertThrowsError(try HermesNativeApprovalWire.pending(data, identity: HermesApprovalFixture.identity))
    }

    func testRevocationAndDuplicateFencePreventAnyEnqueue() throws {
        let permit = HermesApprovalPermit(); var writes = 0
        try permit.enqueueOnce(requestID: "first") { writes += 1 }
        XCTAssertThrowsError(try permit.enqueueOnce(requestID: "first") { writes += 1 })
        permit.revoke()
        XCTAssertThrowsError(try permit.enqueueRead { writes += 1 })
        XCTAssertThrowsError(try permit.enqueueOnce(requestID: "other") { writes += 1 })
        XCTAssertEqual(writes, 1)
    }

    func testKernelLaunchParserRetainsOnlyRuntimeSelectorsAndRejectsDuplicateSelector() throws {
        let parsed = try XCTUnwrap(HermesNativeApprovalCompatibility.parseLaunch(launchBytes(
            environment: ["HERMES_HOME=/fixture/.hermes", "PYTHONPATH=/fixture/.hermes/hermes-agent", "HERMES_DESKTOP=1", "PRIVATE_KEY=secret-fixture"])))
        XCTAssertEqual(parsed.home, "/fixture/.hermes")
        XCTAssertFalse(String(describing: parsed).contains("secret-fixture"))
        XCTAssertNil(HermesNativeApprovalCompatibility.parseLaunch(launchBytes(environment: ["HERMES_HOME=a", "HERMES_HOME=b"])))
        XCTAssertNil(HermesNativeApprovalCompatibility.parseLaunch(Data([1, 2, 3])))
    }

    func testInstalledIsolatedBootstrapMatchesNativeScriptAndRejectsArbitraryCodeOrProfile() throws {
        let source = "/Users/xu/.hermes/hermes-agent"
        let script = try XCTUnwrap(HermesNativeApprovalCompatibility.installedBootstrap(source: source))
        XCTAssertEqual(SHA256.hash(data: Data(script.utf8)).map { String(format: "%02x", $0) }.joined(),
                       "94b3d7896f4d104648f6d0bd29078483046c3e3c1615957cff9ee860cd55b982")
        let home = URL(fileURLWithPath: "/fixture")
        let fixtureScript = try XCTUnwrap(HermesNativeApprovalCompatibility.installedBootstrap(source: "/fixture/.hermes/hermes-agent"))
        let python = URL(fileURLWithPath: "/fixture/.hermes/tools/python-fixture/bin/python3")
        let tail = ["--profile", "default", "serve", "--host", "127.0.0.1", "--port", "0"]
        func launch(_ args: [String]) -> HermesNativeApprovalCompatibility.Launch {
            .init(executable: python.path, arguments: [python.path] + args,
                  home: "/fixture/.hermes", pythonPath: "", pythonHome: "", desktop: "1",
                  overrideRoot: nil, runtimeRoot: nil, pythonSourceRoot: nil)
        }
        XCTAssertTrue(HermesNativeApprovalCompatibility.accepts(launch(["-I", "-c", fixtureScript] + tail),
                                                                home: home, installedPython: python))
        for args in [["-c", fixtureScript] + tail,
                     ["-I", "-c", fixtureScript + "print('changed')"] + tail,
                     ["-I", "-c", fixtureScript] + tail.map { $0 == "default" ? "other" : $0 }] {
            XCTAssertFalse(HermesNativeApprovalCompatibility.accepts(launch(args), home: home, installedPython: python))
        }
        XCTAssertFalse(HermesNativeApprovalCompatibility.accepts(launch(["-I", "-c", fixtureScript] + tail),
            home: home, installedPython: URL(fileURLWithPath: "/other/python")))
    }

    private func launchBytes(environment: [String]) -> Data {
        let args = ["python", "-m", "hermes_cli.main", "--profile", "default", "serve", "--host", "127.0.0.1", "--port", "0"]
        var count = Int32(args.count)
        var data = withUnsafeBytes(of: &count) { Data($0) }
        data.append(Data("/fixture/python\0\0".utf8))
        data.append(Data((args + environment).joined(separator: "\0").utf8)); data.append(contentsOf: [0, 0])
        return data
    }
}

enum HermesApprovalFixture {
    // Real private-file read evidence; no synthetic production authority initializer.
    static let observerFingerprint: HermesPluginInstaller.ReadCompatibleObserverFingerprint = try! freshObserverFingerprint()
    static let identity = HermesApprovalIdentity(pid: 77, startedAt: 100, port: 3333,
        leaseID: "lease-fixture", runtimeID: "runtime-fixture", sessionID: "stored-fixture",
        observerFingerprint: observerFingerprint)

    static func freshObserverFingerprint() throws -> HermesPluginInstaller.ReadCompatibleObserverFingerprint {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hermes-approval-authority-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = directory.appendingPathComponent("config.yaml")
        try HermesPluginInstaller.install(configURL: config, port: LocalHooksInstaller.defaultPort)
        try Data("plugins: {enabled: [dev-island], disabled: []}\n".utf8).write(to: config)
        return try XCTUnwrap(HermesPluginInstaller.readCompatibleEnabledFingerprint(configURL: config))
    }

    static func payload(command: String = "printf fixture", requestID: String = String(repeating: "a", count: 32)) -> [String: Any] {
        ["request_id": requestID, "command": command, "description": "Fixture approval", "pattern_key": "fixture",
         "pattern_keys": ["fixture"], "allow_permanent": false, "allow_session": true]
    }
    static func request(command: String = "printf fixture") throws -> HermesNativeApprovalRequest {
        try .decode(payload(command: command), identity: identity)
    }
    static func rows(status: String = "waiting") -> Data {
        Data("{\"sessions\":[{\"id\":\"runtime-fixture\",\"session_key\":\"stored-fixture\",\"status\":\"\(status)\"}]}".utf8)
    }
    static func pending(command: String = "printf fixture") throws -> Data {
        try JSONSerialization.data(withJSONObject: ["approvals": [payload(command: command)]])
    }
}
