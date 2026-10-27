import Foundation
import XCTest
@testable import IslandAppLib

@MainActor
final class UsageNotificationTestControllerTests: XCTestCase {
    func testUnavailableDoesNotReadAuthorizationOrPost() async {
        let harness = Harness()
        harness.available = false
        await harness.controller.send()
        XCTAssertEqual(harness.controller.state, .unavailable)
        XCTAssertFalse(harness.controller.isInFlight)
        XCTAssertEqual(harness.authorizationCount, 0)
        XCTAssertTrue(harness.posted.isEmpty)
    }

    func testDeniedAndUndeterminedOnlyExplainTheNextStep() async {
        for (authorization, expected) in [
            (UsageNotificationTestController.Authorization.denied, UsageNotificationTestController.State.needsSettings),
            (.notDetermined, .needsPermission),
        ] {
            let harness = Harness()
            let send = Task { await harness.controller.send() }
            await waitUntil { harness.authorizationCount == 1 }
            harness.resolveAuthorization(authorization)
            await send.value
            XCTAssertEqual(harness.controller.state, expected)
            XCTAssertFalse(harness.controller.isInFlight)
            XCTAssertTrue(harness.posted.isEmpty)
        }
    }

    func testRepeatedClicksCoalesceDuringAuthorizationAndPosting() async {
        let harness = Harness()
        let first = Task { await harness.controller.send() }
        await waitUntil { harness.authorizationCount == 1 }
        await harness.controller.send()
        XCTAssertEqual(harness.authorizationCount, 1)
        XCTAssertEqual(harness.controller.state, .checkingPermission)
        harness.resolveAuthorization(.allowed)
        await waitUntil { harness.posted.count == 1 }
        await harness.controller.send()
        XCTAssertEqual(harness.posted.count, 1)
        XCTAssertEqual(harness.authorizationCount, 1)
        XCTAssertEqual(harness.controller.state, .sending)
        harness.resolvePost(harness.posted[0])
        await first.value
        XCTAssertEqual(harness.controller.state, .accepted)
        XCTAssertFalse(harness.controller.isInFlight)
    }

    func testAuthorizationResultAfterWithdrawalCannotPost() async {
        let harness = Harness()
        let send = Task { await harness.controller.send() }
        await waitUntil { harness.authorizationCount == 1 }
        harness.controller.invalidate()
        harness.resolveAuthorization(.allowed)
        await send.value
        XCTAssertEqual(harness.controller.state, .idle)
        XCTAssertTrue(harness.posted.isEmpty)
        XCTAssertFalse(harness.controller.isInFlight)
    }

    func testCurrentAvailabilityIsReadBeforeObserverCleanup() async {
        let harness = Harness()
        let send = Task { await harness.controller.send() }
        await waitUntil { harness.authorizationCount == 1 }
        harness.available = false
        harness.resolveAuthorization(.allowed)
        await send.value
        XCTAssertEqual(harness.controller.state, .unavailable)
        XCTAssertTrue(harness.posted.isEmpty)
    }

    func testLateAddAfterSleepIsRemovedAndCannotRestoreAcceptedState() async {
        let harness = Harness()
        let send = Task { await harness.controller.send() }
        await waitUntil { harness.authorizationCount == 1 }
        harness.resolveAuthorization(.allowed)
        await waitUntil { harness.posted.count == 1 }
        let identifier = harness.posted[0]
        harness.controller.invalidate()
        XCTAssertFalse(harness.controller.permitsPresentation(identifier: identifier))
        harness.resolvePost(identifier)
        await send.value
        XCTAssertEqual(harness.controller.state, .idle)
        XCTAssertFalse(harness.delivered.contains(identifier))
        XCTAssertGreaterThanOrEqual(harness.removed.filter { $0 == identifier }.count, 2)
    }

    func testInvalidatedOperationDrainsBeforeAnotherTestCanStart() async {
        let harness = Harness()
        let old = Task { await harness.controller.send() }
        await waitUntil { harness.authorizationCount == 1 }
        harness.controller.invalidate()
        await harness.controller.send()
        XCTAssertEqual(harness.authorizationCount, 1, "A cancelled callback that ignores cancellation must not multiply requests")
        harness.resolveAuthorization(.allowed)
        await old.value
        XCTAssertTrue(harness.posted.isEmpty)

        let next = Task { await harness.controller.send() }
        await waitUntil { harness.authorizationCount == 2 }
        harness.resolveAuthorization(.allowed)
        await waitUntil { harness.posted.count == 1 }
        harness.resolvePost(harness.posted[0])
        await next.value
        XCTAssertEqual(harness.controller.state, .accepted)
    }

    func testNewTestReplacesOnlyPreviousTestAndOldClickCannotChangeReceipt() async {
        let harness = Harness()
        let oldIdentifier = await acceptedTest(harness)
        let newIdentifier = await acceptedTest(harness)
        XCTAssertNotEqual(oldIdentifier, newIdentifier)
        XCTAssertTrue(oldIdentifier.hasPrefix(UsageNotificationTestController.identifierPrefix))
        XCTAssertFalse(oldIdentifier.hasPrefix("usage-alert-"))
        XCTAssertFalse(harness.controller.isCurrent(identifier: oldIdentifier))
        XCTAssertTrue(harness.controller.isCurrent(identifier: newIdentifier))
        XCTAssertEqual(harness.delivered, [newIdentifier])
        XCTAssertFalse(harness.controller.recordOpened(identifier: oldIdentifier))
        XCTAssertEqual(harness.controller.state, .accepted)
        XCTAssertTrue(harness.controller.recordOpened(identifier: newIdentifier))
        XCTAssertEqual(harness.controller.state, .opened)
        XCTAssertTrue(harness.delivered.isEmpty)
        XCTAssertFalse(harness.controller.recordOpened(identifier: newIdentifier))
    }

    func testRealClickBeforeAddCompletionIsNotDowngraded() async {
        let harness = Harness()
        let send = Task { await harness.controller.send() }
        await waitUntil { harness.authorizationCount == 1 }
        harness.resolveAuthorization(.allowed)
        await waitUntil { harness.posted.count == 1 }
        let identifier = harness.posted[0]
        XCTAssertTrue(harness.controller.recordOpened(identifier: identifier))
        harness.resolvePost(identifier)
        await send.value
        XCTAssertEqual(harness.controller.state, .opened)
        XCTAssertTrue(harness.delivered.isEmpty)
        XCTAssertFalse(harness.controller.permitsPresentation(identifier: identifier))
    }

    func testRealClickBeforeAddErrorRemainsAuthoritative() async {
        let harness = Harness()
        let send = Task { await harness.controller.send() }
        await waitUntil { harness.authorizationCount == 1 }
        harness.resolveAuthorization(.allowed)
        await waitUntil { harness.posted.count == 1 }
        let identifier = harness.posted[0]
        XCTAssertTrue(harness.controller.recordOpened(identifier: identifier))
        harness.resolvePost(identifier, succeeds: false)
        await send.value
        XCTAssertEqual(harness.controller.state, .opened)
        XCTAssertFalse(harness.controller.isCurrent(identifier: identifier))
        XCTAssertFalse(harness.controller.isInFlight)
        XCTAssertTrue(harness.delivered.isEmpty)
        XCTAssertGreaterThanOrEqual(harness.removed.filter { $0 == identifier }.count, 2)
    }

    func testAvailabilityWithdrawalStopsForegroundPresentationAndCleanupIsScoped() async {
        let harness = Harness()
        let identifier = await acceptedTest(harness)
        XCTAssertTrue(harness.controller.permitsPresentation(identifier: identifier))
        XCTAssertFalse(harness.controller.permitsPresentation(identifier: "usage-alert-unrelated"))
        harness.delivered.insert("usage-alert-unrelated")
        harness.available = false
        XCTAssertFalse(harness.controller.permitsPresentation(identifier: identifier))
        harness.controller.invalidateIfUnavailable()
        XCTAssertEqual(harness.controller.state, .idle)
        XCTAssertEqual(harness.delivered, ["usage-alert-unrelated"])
        XCTAssertFalse(harness.removed.contains("usage-alert-unrelated"))
    }

    func testUnrelatedAutomaticAlertPreferenceChangeDoesNotInvalidateManualTest() async {
        let harness = Harness()
        let identifier = await acceptedTest(harness)
        harness.controller.invalidateIfUnavailable()
        XCTAssertEqual(harness.controller.state, .accepted)
        XCTAssertTrue(harness.controller.isCurrent(identifier: identifier))
        XCTAssertTrue(harness.controller.permitsPresentation(identifier: identifier))
    }

    func testAuthorizationAndPostErrorsUseGenericFailureWithoutFalseAcceptance() async {
        let authorizationFailure = Harness()
        let first = Task { await authorizationFailure.controller.send() }
        await waitUntil { authorizationFailure.authorizationCount == 1 }
        authorizationFailure.rejectAuthorization()
        await first.value
        XCTAssertEqual(authorizationFailure.controller.state, .failed)
        XCTAssertTrue(authorizationFailure.posted.isEmpty)

        let postFailure = Harness()
        let second = Task { await postFailure.controller.send() }
        await waitUntil { postFailure.authorizationCount == 1 }
        postFailure.resolveAuthorization(.allowed)
        await waitUntil { postFailure.posted.count == 1 }
        let identifier = postFailure.posted[0]
        postFailure.resolvePost(identifier, succeeds: false)
        await second.value
        XCTAssertEqual(postFailure.controller.state, .failed)
        XCTAssertFalse(postFailure.controller.isCurrent(identifier: identifier))
        XCTAssertFalse(postFailure.controller.permitsPresentation(identifier: identifier))
        XCTAssertTrue(postFailure.delivered.isEmpty)
    }

    func testCallerCancellationCannotAcceptALateDaemonResponse() async {
        let harness = Harness()
        let send = Task { await harness.controller.send() }
        await waitUntil { harness.authorizationCount == 1 }
        harness.resolveAuthorization(.allowed)
        await waitUntil { harness.posted.count == 1 }
        let identifier = harness.posted[0]
        send.cancel()
        harness.resolvePost(identifier)
        await send.value
        XCTAssertEqual(harness.controller.state, .idle)
        XCTAssertTrue(harness.delivered.isEmpty)
        XCTAssertFalse(harness.controller.isInFlight)
    }

    private func acceptedTest(_ harness: Harness) async -> String {
        let authorizationCount = harness.authorizationCount
        let postCount = harness.posted.count
        let send = Task { await harness.controller.send() }
        await waitUntil { harness.authorizationCount == authorizationCount + 1 }
        harness.resolveAuthorization(.allowed)
        await waitUntil { harness.posted.count == postCount + 1 }
        let identifier = harness.posted[postCount]
        harness.resolvePost(identifier)
        await send.value
        XCTAssertEqual(harness.controller.state, .accepted)
        return identifier
    }

    private func waitUntil(_ predicate: @MainActor () -> Bool,
                           file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<1_000 {
            if predicate() { return }
            await Task.yield()
        }
        XCTFail("Async fixture did not reach the expected boundary", file: file, line: line)
    }
}

@MainActor
private final class Harness {
    enum Failure: Error { case fixture }
    var available = true
    var authorizationCount = 0
    var posted: [String] = []
    var removed: [String] = []
    var delivered: Set<String> = []
    private var authorizations: [CheckedContinuation<UsageNotificationTestController.Authorization, Error>] = []
    private var postCompletions: [String: CheckedContinuation<Void, Error>] = [:]

    lazy var controller = UsageNotificationTestController(dependencies: .init(
        isAvailable: { [unowned self] in available },
        authorization: { [unowned self] in
            authorizationCount += 1
            return try await withCheckedThrowingContinuation { authorizations.append($0) }
        },
        post: { [unowned self] identifier in
            posted.append(identifier)
            try await withCheckedThrowingContinuation { postCompletions[identifier] = $0 }
        },
        remove: { [unowned self] identifiers in
            removed.append(contentsOf: identifiers)
            delivered.subtract(identifiers)
        }
    ))

    func resolveAuthorization(_ authorization: UsageNotificationTestController.Authorization) {
        authorizations.removeFirst().resume(returning: authorization)
    }

    func rejectAuthorization() {
        authorizations.removeFirst().resume(throwing: Failure.fixture)
    }

    func resolvePost(_ identifier: String, succeeds: Bool = true) {
        guard let continuation = postCompletions.removeValue(forKey: identifier) else {
            XCTFail("No pending notification with this identity")
            return
        }
        if succeeds {
            delivered.insert(identifier)
            continuation.resume()
        } else {
            continuation.resume(throwing: Failure.fixture)
        }
    }
}
