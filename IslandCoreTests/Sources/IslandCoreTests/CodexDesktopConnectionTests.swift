import Darwin
import Foundation
import XCTest
@testable import IslandCore

final class CodexDesktopConnectionTests: XCTestCase {
    func testCompatibilityRequiresAnExactReviewedVersionAndBuildPair() {
        XCTAssertTrue(CodexDesktopCompatibility.isReviewed(version: "26.924.20706", build: "11431"))
        XCTAssertTrue(CodexDesktopCompatibility.isReviewed(version: "26.924.22138", build: "11645"))
        XCTAssertTrue(CodexDesktopCompatibility.isReviewed(version: "26.928.21956", build: "12404"))
        XCTAssertTrue(CodexDesktopCompatibility.isReviewed(version: "26.930.21537", build: "12776"))
        XCTAssertTrue(CodexDesktopCompatibility.isReviewed(version: "26.930.51102", build: "13100"))
        XCTAssertTrue(CodexDesktopCompatibility.isReviewed(version: "26.930.61225", build: "13232"))
        XCTAssertTrue(CodexDesktopCompatibility.isReviewed(version: "26.1002.52244", build: "13536"))
        XCTAssertTrue(CodexDesktopCompatibility.isReviewed(version: "26.1021.31345", build: "21828"))
        XCTAssertTrue(CodexDesktopCompatibility.isReviewed(version: "26.1111.71704", build: "29030"))
        XCTAssertTrue(CodexDesktopCompatibility.isExactRequestActionReviewed(version: "26.1111.71704", build: "29030"))
        for (version, build) in [
            ("26.1111.71704", "21828"), ("26.1021.31345", "29030"),
            ("26.1111.71704", "29029"), ("26.1111.71704", "29031"),
            ("26.1111.71703", "29030"), ("26.1111.71705", "29030"),
            ("26.924.20706", "11645"), ("26.924.22138", "11431"),
            ("26.924.22138", "11646"), ("26.924.22139", "11645"),
            ("26.928.21956", "11645"), ("26.924.22138", "12404"),
            ("26.928.21956", "12405"), ("26.928.21957", "12404"),
            ("26.930.21537", "12404"), ("26.928.21956", "12776"),
            ("26.930.21537", "12775"), ("26.930.21537", "12777"),
            ("26.930.21536", "12776"), ("26.930.21538", "12776"),
            ("26.930.51102", "12776"), ("26.930.21537", "13100"),
            ("26.930.51102", "13099"), ("26.930.51102", "13101"),
            ("26.930.51101", "13100"), ("26.930.51103", "13100"),
            ("26.930.61225", "13100"), ("26.930.51102", "13232"),
            ("26.930.61225", "13231"), ("26.930.61225", "13233"),
            ("26.930.61224", "13232"), ("26.930.61226", "13232"),
            ("26.1002.52244", "13232"), ("26.930.61225", "13536"),
            ("26.1002.52244", "13535"), ("26.1002.52244", "13537"),
            ("26.1002.52243", "13536"), ("26.1002.52245", "13536"),
            ("26.1021.31345", "13536"), ("26.1002.52244", "21828"),
            ("26.1021.31345", "21827"), ("26.1021.31345", "21829"),
            ("26.1021.31344", "21828"), ("26.1021.31346", "21828"),
            ("27.0.0", "11645"), ("", ""),
        ] {
            XCTAssertFalse(CodexDesktopCompatibility.isReviewed(version: version, build: build))
        }
    }

    func testTheBuildThatRemovedTheTransportIsNotAdmitted() {
        // 26.1120.50957 / 30866 was reviewed on 2026-11-25 (contract v7.2.79):
        // the Desktop app no longer runs the IPC router, and the follower
        // protocol and `thread-stream-state-changed` are gone from its
        // bundle. There is nothing to talk to, so admitting the pair would
        // only add a refused connection attempt to every retry.
        XCTAssertFalse(CodexDesktopCompatibility.isReviewed(version: "26.1120.50957", build: "30866"))
        XCTAssertFalse(CodexDesktopCompatibility.isExactRequestActionReviewed(version: "26.1120.50957", build: "30866"))
        XCTAssertNil(CodexDesktopCompatibility.stateStreamVersion(version: "26.1120.50957", build: "30866"),
                     "an unlisted build never falls through to a default state version")
    }

    func testEachReviewedBuildIsReadAtTheStateVersionItSends() {
        XCTAssertEqual(CodexDesktopCompatibility.stateStreamVersion(version: "26.1111.71704", build: "29030"), 13)
        XCTAssertEqual(CodexDesktopCompatibility.stateStreamVersion(version: "26.1021.31345", build: "21828"), 11)
        XCTAssertEqual(CodexDesktopCompatibility.stateStreamVersion(version: "26.924.20706", build: "11431"), 11)
        XCTAssertNil(CodexDesktopCompatibility.stateStreamVersion(version: "26.1111.71704", build: "29031"))
        XCTAssertNil(CodexDesktopCompatibility.stateStreamVersion(version: "27.0.0", build: "1"))
    }

    func testAnUnreviewedInstalledVersionIsRefusedBeforeAnythingIsVerified() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-precheck-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func plist(_ contents: [String: Any]) throws -> URL {
            let url = folder.appendingPathComponent("\(UUID().uuidString).plist")
            try PropertyListSerialization.data(fromPropertyList: contents, format: .xml, options: 0).write(to: url)
            return url
        }
        // A version this build reviewed is not refused: the full check decides.
        XCTAssertFalse(CodexDesktopVersionPrecheck.refuses(infoPlist: try plist([
            "CFBundleShortVersionString": "26.1021.31345", "CFBundleVersion": "21828"])))
        // Any other version or build is refused at once.
        XCTAssertFalse(CodexDesktopVersionPrecheck.refuses(infoPlist: try plist([
            "CFBundleShortVersionString": "26.1111.71704", "CFBundleVersion": "29030"])))
        XCTAssertTrue(CodexDesktopVersionPrecheck.refuses(infoPlist: try plist([
            "CFBundleShortVersionString": "26.1201.10000", "CFBundleVersion": "30000"])))
        XCTAssertTrue(CodexDesktopVersionPrecheck.refuses(infoPlist: try plist([
            "CFBundleShortVersionString": "26.1021.31345", "CFBundleVersion": "21829"])))
        // What cannot be read is left to the full check, which fails closed.
        XCTAssertFalse(CodexDesktopVersionPrecheck.refuses(infoPlist: folder.appendingPathComponent("missing.plist")))
        XCTAssertFalse(CodexDesktopVersionPrecheck.refuses(infoPlist: try plist([
            "CFBundleShortVersionString": 26, "CFBundleVersion": "21828"])))
    }

    func testFixtureConnectionDoesNotGainReviewedReplyCapability() async throws {
        let (connection, peer) = try await connected()
        defer { peer.close() }
        XCTAssertEqual(connection.desktopVersion, "fixture")
        XCTAssertFalse(connection.supportsAsynchronousQuestions)
        XCTAssertFalse(connection.supportsExactRequestActions)
        await connection.close()
    }

    func testFramesSupportFragmentationAndCoalescing() throws {
        let first: CodexIPCValue = .object(["value": .string("中文🙂")])
        let second: CodexIPCValue = .object(["value": .integer(42)])
        let encoded = try CodexDesktopFrameCodec.encode(first) + CodexDesktopFrameCodec.encode(second)
        var codec = CodexDesktopFrameCodec()
        var decoded: [CodexIPCValue] = []
        for byte in encoded {
            for frame in try codec.append(Data([byte])) {
                decoded.append(try JSONDecoder().decode(CodexIPCValue.self, from: frame))
            }
        }
        XCTAssertEqual(decoded, [first, second])
        var coalesced = CodexDesktopFrameCodec()
        XCTAssertEqual(try coalesced.append(encoded).count, 2)
    }

    func testFramesRejectZeroAndOversizeBeforeBodyArrives() {
        for size in [UInt32(0), UInt32(CodexDesktopFrameCodec.maximumBytes + 1)] {
            var codec = CodexDesktopFrameCodec()
            let header = Data((0..<4).map { UInt8(truncatingIfNeeded: size >> ($0 * 8)) })
            XCTAssertThrowsError(try codec.append(header)) {
                XCTAssertEqual($0 as? CodexDesktopConnectionError, .invalidFrame)
            }
        }
    }

    func testIndependentIdentityAndRequestCorrelation() async throws {
        let (connection, peer) = try await connected()
        defer { peer.close() }
        let pending = Task {
            try await connection.request(method: "thread-owner-discovery", version: 1,
                                         params: .object(["hostId": .string("local")]))
        }
        let request = try await peer.receive()
        XCTAssertEqual(request["sourceClientId"], .string("fixture-client"))
        XCTAssertEqual(request["timeoutMs"], .integer(5_000))
        var unrelated = response(to: request)
        unrelated["requestId"] = .string("unrelated")
        try await peer.send(.object(unrelated))
        try await peer.send(.object(response(to: request)))
        let result = try await pending.value
        XCTAssertEqual(result["handledByClientId"], .string("owner"))
        await connection.close()
        let eof = try await peer.reachedEOF()
        XCTAssertTrue(eof)
    }

    func testFollowAndUnfollowTargetTheOwner() async throws {
        let (connection, peer) = try await connected()
        defer { peer.close() }
        for following in [true, false] {
            try await connection.follow(conversationID: "conversation", ownerClientID: "owner", following: following)
            let message = try await peer.receive()
            XCTAssertEqual(message["type"], .string("broadcast"))
            XCTAssertEqual(message["targetClientIds"], .array([.string("owner")]))
            XCTAssertEqual(message["params"]?["hostId"], .string("local"))
            XCTAssertEqual(message["params"]?["following"], .bool(following))
        }
        await connection.close()
    }

    func testDiscoveryDeclinesOwnershipAndOnlyMatchingBroadcastsAreYielded() async throws {
        let (connection, peer) = try await connected()
        defer { peer.close() }
        try await peer.send(.object(["type": .string("client-discovery-request"), "requestId": .string("discovery")]))
        let answer = try await peer.receive()
        XCTAssertEqual(answer["type"], .string("client-discovery-response"))
        XCTAssertEqual(answer["response"]?["canHandle"], .bool(false))
        try await peer.send(.object(["type": .string("broadcast"), "targetClientIds": .array([.string("someone-else")])]))
        let expected: CodexIPCValue = .object([
            "type": .string("broadcast"), "targetClientIds": .array([.string("fixture-client")]),
            "method": .string("thread-stream-state-changed"), "version": .integer(11),
        ])
        try await peer.send(expected)
        var iterator = connection.messages.makeAsyncIterator()
        let received = await iterator.next()
        XCTAssertEqual(received, expected)
        await connection.close()
        let end = await iterator.next()
        XCTAssertNil(end)
    }

    func testBurstOfSmallPatchesRemainsConnected() async throws {
        let (connection, peer) = try await connected()
        defer { peer.close() }
        for index in 0..<8 {
            try await peer.send(.object(["type": .string("broadcast"), "sequence": .integer(Int64(index))]))
        }
        var iterator = connection.messages.makeAsyncIterator()
        for index in 0..<8 {
            let value = await iterator.next()
            XCTAssertEqual(value?["sequence"], .integer(Int64(index)))
        }
        try await connection.follow(conversationID: "conversation", ownerClientID: "owner", following: false)
        let unfollow = try await peer.receive()
        XCTAssertEqual(unfollow["params"]?["following"], .bool(false))
        await connection.close()
    }

    func testQueuedMessageLimitClosesAndDiscardsStaleBroadcasts() async throws {
        let (connection, peer) = try await connected()
        defer { peer.close() }
        for index in 0..<65 {
            try await peer.send(.object(["type": .string("broadcast"), "sequence": .integer(Int64(index))]))
        }
        let eof = try await peer.reachedEOF()
        XCTAssertTrue(eof)
        var iterator = connection.messages.makeAsyncIterator()
        let value = await iterator.next()
        XCTAssertNil(value, "overflow must discard stale state rather than replay it after disconnect")
        await connection.close()
    }

    func testQueuedByteBudgetClosesBeforeTheMessageCountLimit() async throws {
        let (connection, peer) = try await connected(maximumQueuedBytes: 4_096)
        defer { peer.close() }
        for _ in 0..<3 {
            try await peer.send(.object(["type": .string("broadcast"), "padding": .string(String(repeating: "x", count: 1_800))]))
        }
        let eof = try await peer.reachedEOF()
        XCTAssertTrue(eof)
        await connection.close()
    }

    func testWrongResponseMethodOrOwnerClosesConnection() async throws {
        for mismatch in ["method", "handledByClientId"] {
            let (connection, peer) = try await connected()
            let pending = Task {
                try await connection.request(method: "thread-follower-submit-user-input", version: 1,
                                             params: .object([:]), targetClientID: "owner")
            }
            let request = try await peer.receive()
            var invalid = response(to: request)
            invalid[mismatch] = .string("wrong")
            try await peer.send(.object(invalid))
            await expectError(pending, .connectionClosed)
            await connection.close()
            peer.close()
        }
    }

    func testTimeoutDoesNotRetryAndLateResponseCannotCompleteAnotherRequest() async throws {
        let (connection, peer) = try await connected(timeoutNanoseconds: 120_000_000)
        defer { peer.close() }
        let pending = Task { try await connection.request(method: "thread-owner-discovery", version: 1, params: .object([:])) }
        let expired = try await peer.receive()
        await expectError(pending, .deadlineExceeded)
        let unexpectedTraffic = try await peer.isReadable(milliseconds: 80)
        XCTAssertFalse(unexpectedTraffic)
        try await peer.send(.object(response(to: expired)))
        let next = Task { try await connection.request(method: "thread-owner-discovery", version: 1, params: .object([:])) }
        let request = try await peer.receive()
        XCTAssertNotEqual(request["requestId"], expired["requestId"])
        try await peer.send(.object(response(to: request)))
        _ = try await next.value
        await connection.close()
    }

    func testCancellationOfQueuedWritePreventsItsTransmission() async throws {
        let (connection, peer) = try await connected()
        defer { peer.close() }
        let large = Task {
            try await connection.request(method: "thread-owner-discovery", version: 1,
                params: .object(["padding": .string(String(repeating: "x", count: 2 * 1024 * 1024))]))
        }
        let readable = try await peer.isReadable(milliseconds: 2_000)
        XCTAssertTrue(readable)
        let cancelled = Task {
            try await connection.request(method: "thread-owner-discovery", version: 1, params: .object(["cancelled": .bool(true)]))
        }
        try await Task.sleep(for: .milliseconds(30))
        cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("cancelled request completed") }
        catch { XCTAssertTrue(error is CancellationError) }
        let first = try await peer.receive()
        XCTAssertNotNil(first["params"]?["padding"])
        try await peer.send(.object(response(to: first)))
        _ = try await large.value
        let unexpectedTraffic = try await peer.isReadable(milliseconds: 100)
        XCTAssertFalse(unexpectedTraffic, "the cancelled queued frame must never be sent")
        await connection.close()
    }

    func testPendingLimitAndCloseReleaseEveryWaiter() async throws {
        let (connection, peer) = try await connected()
        defer { peer.close() }
        var requests: [Task<CodexIPCValue, Error>] = []
        for _ in 0..<16 {
            requests.append(Task { try await connection.request(method: "thread-owner-discovery", version: 1, params: .object([:])) })
            _ = try await peer.receive()
        }
        let overflow = Task { try await connection.request(method: "thread-owner-discovery", version: 1, params: .object([:])) }
        await expectError(overflow, .requestLimit)
        await connection.close()
        for request in requests { await expectError(request, .connectionClosed) }
        let eof = try await peer.reachedEOF()
        XCTAssertTrue(eof)
    }

    func testPeerCloseFinishesStreamAndPendingRequest() async throws {
        let (connection, peer) = try await connected()
        let pending = Task { try await connection.request(method: "thread-owner-discovery", version: 1, params: .object([:])) }
        _ = try await peer.receive()
        peer.close()
        await expectError(pending, .connectionClosed)
        var iterator = connection.messages.makeAsyncIterator()
        let end = await iterator.next()
        XCTAssertNil(end)
        await connection.close()
    }

    func testInvalidWireFrameClosesConnectionAndPendingRequest() async throws {
        let (connection, peer) = try await connected()
        defer { peer.close() }
        let pending = Task { try await connection.request(method: "thread-owner-discovery", version: 1, params: .object([:])) }
        _ = try await peer.receive()
        try await peer.sendBytes(Data([0, 0, 0, 0]))
        await expectError(pending, .connectionClosed)
        await connection.close()
        let eof = try await peer.reachedEOF()
        XCTAssertTrue(eof)
    }

    func testDroppingConnectionClosesItsDescriptor() async throws {
        var pair: (CodexDesktopConnection, DesktopFixturePeer)? = try await connected()
        weak var weakConnection = pair?.0
        let peer = pair!.1
        defer { peer.close() }
        pair = nil
        XCTAssertNil(weakConnection)
        let eof = try await peer.reachedEOF()
        XCTAssertTrue(eof)
    }

    func testUnsupportedMethodAndVersionProduceNoTraffic() async throws {
        let (connection, peer) = try await connected()
        defer { peer.close() }
        for (method, version) in [("turn/start", 1), ("thread-owner-discovery", 2)] {
            let request = Task { try await connection.request(method: method, version: version, params: .object([:])) }
            await expectError(request, .unsupportedMethod)
        }
        let unexpectedTraffic = try await peer.isReadable(milliseconds: 50)
        XCTAssertFalse(unexpectedTraffic)
        await connection.close()
    }

    func testInvalidInitializationCannotExposeAConnection() async throws {
        let (descriptor, peer) = try DesktopFixturePeer.pair()
        defer { peer.close() }
        let connecting = Task { try await CodexDesktopConnection.fixtureConnection(descriptor: descriptor) }
        let initial = try await peer.receive()
        var invalid = response(to: initial, owner: "different")
        invalid["result"] = .object(["clientId": .string("fixture-client")])
        try await peer.send(.object(invalid))
        do { _ = try await connecting.value; XCTFail("invalid initialization completed") }
        catch { XCTAssertEqual(error as? CodexDesktopConnectionError, .initializationFailed) }
        let eof = try await peer.reachedEOF()
        XCTAssertTrue(eof)
    }

    func testStaleOrTimedOutEndpointFallsBackAndClosesOnlyFailedDescriptor() throws {
        for failure in [CodexDesktopConnectionError.endpointUnavailable, .deadlineExceeded] {
            var next: Int32 = 10
            var steps: [String] = []
            var closed: [Int32] = []
            let accepted = try CodexDesktopEndpointSelection.open(candidates: ["old", "live"],
                exists: { _ in true }, validatePath: { steps.append("validate:\($0)") },
                makeDescriptor: { next += 1; return next },
                connect: { descriptor, path in
                    steps.append("connect:\(path)")
                    if path == "old" { throw failure }
                    XCTAssertEqual(descriptor, 12)
                }, complete: { descriptor in
                    steps.append("verify:\(descriptor)")
                    return descriptor
                }, close: { closed.append($0) })
            XCTAssertEqual(accepted, 12)
            XCTAssertEqual(closed, [11], "The successful wire owns its descriptor")
            XCTAssertEqual(steps, ["validate:old", "connect:old", "validate:live", "connect:live", "verify:12"])
        }
    }

    func testUnavailableEndpointsCloseEveryDescriptorAndReportFinalFailure() {
        var next: Int32 = 10
        var closed: [Int32] = []
        XCTAssertThrowsError(try CodexDesktopEndpointSelection.open(candidates: ["first", "second"],
            exists: { _ in true }, validatePath: { _ in },
            makeDescriptor: { next += 1; return next },
            connect: { _, path in
                throw path == "first" ? CodexDesktopConnectionError.endpointUnavailable : .deadlineExceeded
            }, complete: { _ -> Int in XCTFail("An unconnected endpoint cannot verify"); return 0 },
            close: { closed.append($0) })) {
                XCTAssertEqual($0 as? CodexDesktopConnectionError, .deadlineExceeded)
            }
        XCTAssertEqual(closed, [11, 12])
    }

    func testUnsafeEndpointPathCannotFallBackOrAllocateDescriptor() {
        var visited: [String] = []
        XCTAssertThrowsError(try CodexDesktopEndpointSelection.open(candidates: ["unsafe", "live"],
            exists: { visited.append($0); return true },
            validatePath: { _ in throw CodexDesktopConnectionError.unsafeEndpoint },
            makeDescriptor: { XCTFail("Validate before allocating"); return 11 },
            connect: { _, _ in XCTFail("Unsafe path must not connect") },
            complete: { _ -> Int in XCTFail("Unsafe path must not verify"); return 0 },
            close: { _ in XCTFail("No descriptor was allocated") })) {
                XCTAssertEqual($0 as? CodexDesktopConnectionError, .unsafeEndpoint)
            }
        XCTAssertEqual(visited, ["unsafe"])
    }

    func testPeerOrWireFailureCannotBeBypassedUsingFallback() {
        for failure in [CodexDesktopConnectionError.untrustedPeer, .unsupportedDesktopVersion,
                        .unsafeEndpoint, .connectionClosed, .endpointUnavailable, .deadlineExceeded] {
            var visited: [String] = []
            var closed: [Int32] = []
            XCTAssertThrowsError(try CodexDesktopEndpointSelection.open(candidates: ["first", "second"],
                exists: { visited.append($0); return true }, validatePath: { _ in },
                makeDescriptor: { 11 }, connect: { _, _ in },
                complete: { _ -> Int in throw failure }, close: { closed.append($0) })) {
                    XCTAssertEqual($0 as? CodexDesktopConnectionError, failure)
                }
            XCTAssertEqual(visited, ["first"], "Fallback is confined to the connect stage")
            XCTAssertEqual(closed, [11])
        }
    }

    func testNonAvailabilityConnectionFailureClosesButDoesNotFallBack() {
        var visited: [String] = []
        var closed: [Int32] = []
        XCTAssertThrowsError(try CodexDesktopEndpointSelection.open(candidates: ["first", "second"],
            exists: { visited.append($0); return true }, validatePath: { _ in },
            makeDescriptor: { 11 },
            connect: { _, _ in throw CodexDesktopConnectionError.unsafeEndpoint },
            complete: { _ -> Int in XCTFail("Failed connection must not verify"); return 0 },
            close: { closed.append($0) })) {
                XCTAssertEqual($0 as? CodexDesktopConnectionError, .unsafeEndpoint)
            }
        XCTAssertEqual(visited, ["first"])
        XCTAssertEqual(closed, [11])
    }

    func testMissingPrimaryEndpointUsesFallbackAndSuccessfulPrimaryStopsSearch() throws {
        for firstExists in [false, true] {
            var visited: [String] = []
            var connected: [String] = []
            let result = try CodexDesktopEndpointSelection.open(candidates: ["first", "second"],
                exists: { visited.append($0); return $0 != "first" || firstExists },
                validatePath: { _ in }, makeDescriptor: { 11 },
                connect: { _, path in connected.append(path) }, complete: { $0 },
                close: { _ in XCTFail("Success transfers descriptor ownership") })
            XCTAssertEqual(result, 11)
            XCTAssertEqual(visited, firstExists ? ["first"] : ["first", "second"])
            XCTAssertEqual(connected, [firstExists ? "first" : "second"])
        }
    }

    private func connected(timeoutNanoseconds: UInt64 = 5_000_000_000,
                           maximumQueuedBytes: Int = 64 * 1024 * 1024) async throws -> (CodexDesktopConnection, DesktopFixturePeer) {
        let (descriptor, peer) = try DesktopFixturePeer.pair()
        let connecting = Task { try await CodexDesktopConnection.fixtureConnection(descriptor: descriptor,
            timeoutNanoseconds: timeoutNanoseconds, maximumQueuedBytes: maximumQueuedBytes) }
        do {
            let initial = try await peer.receive()
            XCTAssertEqual(initial["method"], .string("initialize"))
            XCTAssertEqual(initial["version"], .integer(0))
            XCTAssertEqual(initial["sourceClientId"], .string("initializing-client"))
            XCTAssertEqual(initial["params"]?["clientType"], .string("dev-island"))
            var reply = response(to: initial, owner: "fixture-client")
            reply["result"] = .object(["clientId": .string("fixture-client")])
            try await peer.send(.object(reply))
            return (try await connecting.value, peer)
        } catch {
            connecting.cancel()
            peer.close()
            throw error
        }
    }

    private func response(to request: CodexIPCValue, owner: String = "owner") -> [String: CodexIPCValue] {
        ["type": .string("response"), "requestId": request["requestId"] ?? .null,
         "method": request["method"] ?? .null, "handledByClientId": .string(owner),
         "resultType": .string("success"), "result": .object([:])]
    }

    private func expectError(_ task: Task<CodexIPCValue, Error>, _ expected: CodexDesktopConnectionError,
                             file: StaticString = #filePath, line: UInt = #line) async {
        do { _ = try await task.value; XCTFail("request unexpectedly completed", file: file, line: line) }
        catch { XCTAssertEqual(error as? CodexDesktopConnectionError, expected, file: file, line: line) }
    }
}

/// Socketpair fixtures never discover or connect to the user's Desktop endpoint.
final class DesktopFixturePeer: @unchecked Sendable {
    private let descriptor: Int32
    private let queue = DispatchQueue(label: "dev.island.codex-fixture-peer")
    private var closed = false

    private init(descriptor: Int32) { self.descriptor = descriptor }

    static func pair() throws -> (Int32, DesktopFixturePeer) {
        var descriptors: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors) == 0 else { throw FixtureError.socket }
        var enabled: Int32 = 1
        for descriptor in descriptors {
            guard setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout.size(ofValue: enabled))) == 0 else {
                descriptors.forEach { Darwin.close($0) }
                throw FixtureError.socket
            }
        }
        return (descriptors[0], DesktopFixturePeer(descriptor: descriptors[1]))
    }

    deinit { close() }

    func close() {
        queue.sync {
            guard !closed else { return }
            closed = true
            shutdown(descriptor, SHUT_RDWR)
            Darwin.close(descriptor)
        }
    }

    func send(_ value: CodexIPCValue) async throws {
        try await sendBytes(CodexDesktopFrameCodec.encode(value))
    }

    func sendBytes(_ frame: Data) async throws {
        try await run {
            try frame.withUnsafeBytes { bytes in
                var sent = 0
                while sent < bytes.count {
                    let count = Darwin.send(self.descriptor, bytes.baseAddress!.advanced(by: sent), bytes.count - sent, 0)
                    guard count > 0 else { throw FixtureError.socket }
                    sent += count
                }
            }
        }
    }

    func receive() async throws -> CodexIPCValue {
        try await run {
            let header = try self.readExactly(4)
            let size = (0..<4).reduce(UInt32(0)) { $0 | UInt32(header[$1]) << ($1 * 8) }
            guard size > 0, size <= CodexDesktopFrameCodec.maximumBytes else { throw FixtureError.frame }
            return try JSONDecoder().decode(CodexIPCValue.self, from: self.readExactly(Int(size)))
        }
    }

    func isReadable(milliseconds: Int32) async throws -> Bool {
        try await run { try self.pollReadable(milliseconds: milliseconds) }
    }

    func reachedEOF() async throws -> Bool {
        try await run {
            guard try self.pollReadable(milliseconds: 2_000) else { throw FixtureError.timeout }
            var byte: UInt8 = 0
            return recv(self.descriptor, &byte, 1, 0) == 0
        }
    }

    private func readExactly(_ size: Int) throws -> Data {
        var result = Data()
        let deadline = DispatchTime.now().uptimeNanoseconds + 2_000_000_000
        while result.count < size {
            guard DispatchTime.now().uptimeNanoseconds < deadline,
                  try pollReadable(milliseconds: 2_000) else { throw FixtureError.timeout }
            var bytes = [UInt8](repeating: 0, count: min(65_536, size - result.count))
            let count = recv(descriptor, &bytes, bytes.count, 0)
            guard count > 0 else { throw FixtureError.socket }
            result.append(contentsOf: bytes.prefix(count))
        }
        return result
    }

    private func pollReadable(milliseconds: Int32) throws -> Bool {
        var fd = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        let result = poll(&fd, 1, milliseconds)
        guard result >= 0 else { throw FixtureError.socket }
        return result > 0
    }

    private func run<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { completion in
            queue.async {
                do { completion.resume(returning: try body()) }
                catch { completion.resume(throwing: error) }
            }
        }
    }

    enum FixtureError: Error { case socket, timeout, frame }
}
