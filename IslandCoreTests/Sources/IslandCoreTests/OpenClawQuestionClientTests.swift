import Foundation
import XCTest
@testable import IslandCore

final class OpenClawQuestionClientTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let record = #"{"id":"ask_fixture","sessionKey":"agent:main:fixture","runId":"run-fixture","createdAtMs":1799999999000,"expiresAtMs":1800000030000,"status":"pending","questions":[{"questionId":"theme","header":"Theme","question":"Choose","options":[{"label":"Light"},{"label":"Dark"}]}]}"#

    private func request() throws -> OpenClawNativeQuestionRequest {
        try OpenClawQuestionProtocol.get(Data("{\"question\":\(record)}".utf8), now: now)
    }

    func testUsesFullIDAndConfirmsOnlyNativeSubmissionReceipt() async throws {
        let resolutionID = UUID(), request = try request()
        let calls = QuestionCalls(steps: [
            .success(Data("{\"question\":\(record)}".utf8)),
            .success(Data(#"{"status":"answered","answers":{"answers":{"theme":["Light"]}}}"#.utf8)),
            .success(Data("{\"status\":\"answered\",\"resolutionId\":\"\(resolutionID.uuidString)\",\"answers\":{\"answers\":{\"theme\":[\"Light\"]}}}".utf8)),
        ])
        let now = now
        let client = OpenClawQuestionClient(call: { try await calls.call($0, $1) }, now: { now })
        let result = await client.submit(request, answers: ["theme": ["Light"]], resolutionID: resolutionID)
        XCTAssertEqual(result, .confirmed)
        let requests = await calls.requests
        XCTAssertEqual(requests.map(\.0), [.get, .resolve, .waitAnswer])
        let resolve = try OpenClawQuestionProtocol.object(requests[1].1)
        XCTAssertEqual(resolve["id"] as? String, request.id)
        XCTAssertEqual(resolve["resolutionId"] as? String, resolutionID.uuidString)
        let second = await client.submit(request, answers: ["theme": ["Dark"]])
        XCTAssertEqual(second, .unconfirmed)
        let total = await calls.requests.count
        XCTAssertEqual(total, 3)
    }

    func testLostResolveAcknowledgementCanBeRecoveredByOwnReceiptWithoutResending() async throws {
        let resolutionID = UUID(), request = try request(), now = now
        let calls = QuestionCalls(steps: [
            .success(Data("{\"question\":\(record)}".utf8)), .failure(.unavailable),
            .success(Data("{\"status\":\"answered\",\"resolutionId\":\"\(resolutionID.uuidString)\",\"answers\":{\"answers\":{\"theme\":[\"Light\"]}}}".utf8)),
        ])
        let client = OpenClawQuestionClient(call: { try await calls.call($0, $1) }, now: { now })
        let result = await client.submit(request, answers: ["theme": ["Light"]], resolutionID: resolutionID)
        XCTAssertEqual(result, .confirmed)
        let methods = await calls.requests.map(\.0)
        XCTAssertEqual(methods.filter { $0 == .resolve }.count, 1)
    }

    func testAnsweredWithoutOurResolutionIDRemainsUnconfirmedAndNeverRetries() async throws {
        let request = try request(), now = now
        let calls = QuestionCalls(steps: [
            .success(Data("{\"question\":\(record)}".utf8)),
            .success(Data(#"{"status":"answered","answers":{"answers":{"theme":["Light"]}}}"#.utf8)),
            .success(Data(#"{"status":"answered","answers":{"answers":{"theme":["Light"]}}}"#.utf8)),
        ])
        let client = OpenClawQuestionClient(call: { try await calls.call($0, $1) }, now: { now })
        let result = await client.submit(request, answers: ["theme": ["Light"]])
        XCTAssertEqual(result, .unconfirmed)
        let repeated = await client.submit(request, answers: ["theme": ["Light"]])
        XCTAssertEqual(repeated, .unconfirmed)
        let total = await calls.requests.count
        XCTAssertEqual(total, 3)
    }

    func testChangedOrTerminalNativeRequestCannotReceiveStaleAnswer() async throws {
        let request = try request(), now = now
        let changed = record.replacingOccurrences(of: "Choose", with: "Changed prompt")
        for (step, expected) in [
            (QuestionCalls.Step.success(Data("{\"question\":\(changed)}".utf8)), OpenClawQuestionSendResult.changed),
            (.failure(.notFound), .handledElsewhere), (.failure(.alreadyTerminal), .handledElsewhere),
        ] {
            let calls = QuestionCalls(steps: [step])
            let client = OpenClawQuestionClient(call: { try await calls.call($0, $1) }, now: { now })
            let result = await client.submit(request, answers: ["theme": ["Light"]])
            XCTAssertEqual(result, expected)
            let methods = await calls.requests.map(\.0)
            XCTAssertEqual(methods, [.get])
        }
    }

    func testStopWhileRefreshingDiscardsSuspendedRead() async throws {
        let gate = QuestionReadGate(), now = now
        let client = OpenClawQuestionClient(call: { _, _ in await gate.read() }, now: { now })
        let read = Task { try await client.refresh() }
        await gate.waitUntilReading()
        await client.stop()
        await gate.release(Data(#"{"questions":[]}"#.utf8))
        do { _ = try await read.value; XCTFail("Retired read must not publish") }
        catch { XCTAssertEqual(error as? OpenClawQuestionFailure, .unavailable) }
        let result = await client.submit(try request(), answers: ["theme": ["Light"]])
        XCTAssertEqual(result, .unavailable)
    }

    func testInvalidAnswerDoesNotEvenReadNativeState() async throws {
        let calls = QuestionCalls(steps: []), now = now
        let client = OpenClawQuestionClient(call: { try await calls.call($0, $1) }, now: { now })
        let result = await client.submit(try request(), answers: ["theme": ["Unknown option"]])
        XCTAssertEqual(result, .unavailable)
        let total = await calls.requests.count
        XCTAssertEqual(total, 0)
    }
}

private actor QuestionCalls {
    enum Step { case success(Data), failure(OpenClawQuestionFailure) }
    private var steps: [Step]
    private(set) var requests: [(OpenClawQuestionMethod, Data)] = []
    init(steps: [Step]) { self.steps = steps }
    func call(_ method: OpenClawQuestionMethod, _ params: Data) throws -> Data {
        requests.append((method, params))
        guard !steps.isEmpty else { throw OpenClawQuestionFailure.unavailable }
        switch steps.removeFirst() {
        case .success(let data): return data
        case .failure(let error): throw error
        }
    }
}

private actor QuestionReadGate {
    private var readContinuation: CheckedContinuation<Data, Never>?
    private var waiting: CheckedContinuation<Void, Never>?
    func read() async -> Data {
        await withCheckedContinuation { readContinuation = $0; waiting?.resume(); waiting = nil }
    }
    func waitUntilReading() async {
        if readContinuation != nil { return }
        await withCheckedContinuation { waiting = $0 }
    }
    func release(_ data: Data) { readContinuation?.resume(returning: data); readContinuation = nil }
}
