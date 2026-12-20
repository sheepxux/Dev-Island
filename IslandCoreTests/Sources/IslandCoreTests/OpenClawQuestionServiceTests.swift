import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class OpenClawQuestionServiceTests: XCTestCase {
    private func service(_ gateway: QuestionServiceGateway) -> OpenClawQuestionService {
        .init(makeClient: { OpenClawQuestionClient(call: { try await gateway.call($0, $1) },
                                                 now: { Date(timeIntervalSince1970: 1_800_000_000) }) })
    }

    func testSharedEditorSendsAndShowsOnlyConfirmedAnswer() async throws {
        let gateway = QuestionServiceGateway(), service = service(gateway)
        let refreshed = await service.refresh()
        XCTAssertTrue(refreshed)
        let entry = try XCTUnwrap(service.questions.entries.first)
        service.questions.setPresentationRetention(groupIDs: [entry.id], owner: UUID())
        service.questions.selectOption(groupID: entry.id, questionID: "theme", optionID: "option-0")
        XCTAssertTrue(service.questions.canSubmit(groupID: entry.id))
        await service.questions.submit(groupID: entry.id)
        XCTAssertEqual(service.questions.entry(id: entry.id)?.currentState, .answered)
        let writes = await gateway.writes
        XCTAssertEqual(writes, 1)
    }

    func testUnconfirmedWriteRemainsLockedAndIsNeverRetried() async throws {
        let gateway = QuestionServiceGateway(confirm: false), service = service(gateway)
        _ = await service.refresh()
        let entry = try XCTUnwrap(service.questions.entries.first)
        service.questions.selectOption(groupID: entry.id, questionID: "theme", optionID: "option-0")
        await service.questions.submit(groupID: entry.id)
        XCTAssertEqual(service.questions.entry(id: entry.id)?.currentState, .outcomeUnknown)
        await service.questions.submit(groupID: entry.id)
        let writes = await gateway.writes
        XCTAssertEqual(writes, 1)
    }

    func testDisappearingQuestionIsWithdrawnWithoutAnswerReceipt() async throws {
        let gateway = QuestionServiceGateway(), service = service(gateway)
        _ = await service.refresh()
        let entry = try XCTUnwrap(service.questions.entries.first)
        service.questions.setPresentationRetention(groupIDs: [entry.id], owner: UUID())
        await gateway.removeQuestion()
        _ = await service.refresh()
        XCTAssertEqual(service.questions.entry(id: entry.id)?.currentState, .withdrawn)
    }

    func testFailedReadLocksDraftAndNextFreshReadRestoresIt() async throws {
        let gateway = QuestionServiceGateway(), service = service(gateway)
        _ = await service.refresh()
        let entry = try XCTUnwrap(service.questions.entries.first)
        service.questions.selectOption(groupID: entry.id, questionID: "theme", optionID: "option-0")
        await gateway.setAvailable(false)
        _ = await service.refresh()
        XCTAssertFalse(service.questions.canSubmit(groupID: entry.id))
        await gateway.setAvailable(true)
        _ = await service.refresh()
        XCTAssertTrue(service.questions.canSubmit(groupID: entry.id))
        XCTAssertEqual(service.questions.entry(id: entry.id)?.currentDraft?.selectedOptionIDs, ["option-0"])
    }

    func testStopMakesExistingDraftUnsendable() async throws {
        let gateway = QuestionServiceGateway(), service = service(gateway)
        _ = await service.refresh()
        let entry = try XCTUnwrap(service.questions.entries.first)
        service.questions.selectOption(groupID: entry.id, questionID: "theme", optionID: "option-0")
        service.stop()
        XCTAssertFalse(service.questions.canSubmit(groupID: entry.id))
        await service.questions.submit(groupID: entry.id)
        let writes = await gateway.writes
        XCTAssertEqual(writes, 0)
    }

    func testRetiredSessionsDoNotExhaustQuestionCapacity() async throws {
        let gateway = QuestionServiceGateway(), service = service(gateway)
        for index in 0..<40 {
            await gateway.showQuestion(index: index)
            _ = await service.refresh()
            let id = "openclaw:ask_fixture_\(index)"
            XCTAssertEqual(service.questions.entry(id: id)?.availability, .ready)
            await gateway.removeQuestion()
            _ = await service.refresh()
        }
    }

    func testSamePromptWithNewNativeLifetimeCannotReceiveOldSubmission() async throws {
        let gateway = QuestionServiceGateway(), service = service(gateway)
        _ = await service.refresh()
        let entry = try XCTUnwrap(service.questions.entries.first)
        service.questions.selectOption(groupID: entry.id, questionID: "theme", optionID: "option-0")
        await gateway.changeLifetime()
        await service.questions.submit(groupID: entry.id)
        let writes = await gateway.writes
        XCTAssertEqual(writes, 0)
        XCTAssertNotEqual(service.questions.entry(id: entry.id)?.group, entry.group)
    }

    func testWakeWithdrawsQuestionsThatDisappearedWhileStopped() async throws {
        let gateway = QuestionServiceGateway(), service = service(gateway)
        _ = await service.refresh()
        let entry = try XCTUnwrap(service.questions.entries.first)
        service.questions.setPresentationRetention(groupIDs: [entry.id], owner: UUID())
        service.stop()
        await gateway.removeQuestion()
        _ = await service.refresh()
        XCTAssertEqual(service.questions.entry(id: entry.id)?.currentState, .withdrawn)
    }

    func testExplicitRefreshCanRecoverAfterInstallationBindingChanges() async {
        let gateway = QuestionServiceGateway()
        var clients = 0
        let service = OpenClawQuestionService(makeClient: {
            clients += 1
            if clients == 1 {
                return OpenClawQuestionClient(call: { _, _ in throw OpenClawQuestionFailure.installationUnavailable })
            }
            return OpenClawQuestionClient(call: { try await gateway.call($0, $1) },
                now: { Date(timeIntervalSince1970: 1_800_000_000) })
        })
        defer { service.stop() }
        service.start()
        for _ in 0..<500 where clients < 2 { await Task.yield() }
        XCTAssertEqual(clients, 2)
        XCTAssertEqual(service.questions.desktopConnectionState, .notRunning)
        service.start()
        for _ in 0..<500 where service.questions.entries.isEmpty { await Task.yield() }
        XCTAssertEqual(service.questions.entries.first?.availability, .ready)
    }
}

private actor QuestionServiceGateway {
    private let record = #"{"id":"ask_fixture","sessionKey":"agent:main:fixture","runId":"run-fixture","createdAtMs":1799999999000,"expiresAtMs":1800000030000,"status":"pending","questions":[{"questionId":"theme","header":"Theme","question":"Choose","options":[{"label":"Light"},{"label":"Dark"}]}]}"#
    private var available = true
    private var pending = true
    private let confirm: Bool
    private var resolutionID = ""
    private var index: Int?
    private var changedLifetime = false
    private(set) var writes = 0
    init(confirm: Bool = true) { self.confirm = confirm }
    func setAvailable(_ value: Bool) { available = value }
    func removeQuestion() { pending = false }
    func showQuestion(index: Int) { self.index = index; pending = true }
    func changeLifetime() { changedLifetime = true }
    func call(_ method: OpenClawQuestionMethod, _ params: Data) throws -> Data {
        guard available else { throw OpenClawQuestionFailure.unavailable }
        var record = index.map { value in
            self.record.replacingOccurrences(of: "ask_fixture", with: "ask_fixture_\(value)")
                .replacingOccurrences(of: "agent:main:fixture", with: "agent:main:fixture_\(value)")
        } ?? self.record
        if changedLifetime { record = record.replacingOccurrences(of: "1800000030000", with: "1800000040000") }
        switch method {
        case .list: return Data("{\"questions\":[\(pending ? record : "")]}".utf8)
        case .get: return Data("{\"question\":\(record)}".utf8)
        case .resolve:
            writes += 1
            resolutionID = (try OpenClawQuestionProtocol.object(params))["resolutionId"] as? String ?? ""
            return Data("{}".utf8)
        case .waitAnswer:
            return Data("{\"status\":\"answered\",\"resolutionId\":\"\(confirm ? resolutionID : "other")\",\"answers\":{\"answers\":{\"theme\":[\"Light\"]}}}".utf8)
        }
    }
}
