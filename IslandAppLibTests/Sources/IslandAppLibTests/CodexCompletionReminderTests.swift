import XCTest
import UserNotifications
@testable import IslandCore
@testable import IslandAppLib

@MainActor
final class CodexCompletionReminderTests: XCTestCase {
    func testSeparatePreferenceDefaultsOffAndIntervalsAreBounded() {
        let suite = "CodexCompletionReminderTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        TaskNotificationPreferences.registerDefaults(in: defaults)
        defaults.set(true, forKey: TaskNotificationPreferences.followUpRemindersKey)
        XCTAssertFalse(defaults.bool(forKey: TaskNotificationPreferences.codexCompletionRemindersKey))
        XCTAssertEqual(defaults.integer(forKey: TaskNotificationPreferences.codexCompletionReminderMinutesKey), 1)
        for minutes in [1, 2, 3, 5] {
            XCTAssertEqual(CodexCompletionReminderSchedule.deadline(candidate(), minutes: minutes), 1_000 + Double(minutes * 60))
        }
        for minutes in [-1, 0, 4, Int.max] {
            XCTAssertEqual(CodexCompletionReminderSchedule.normalizedMinutes(minutes), 1)
        }
    }

    func testNoCandidatesOrDisabledFeatureSchedulesNoPolling() {
        let harness = CompletionReminderHarness()
        let delivery = harness.delivery()
        delivery.refresh(enabled: true, minutes: 1)
        XCTAssertFalse(delivery.hasScheduledWorkForTesting)
        harness.candidates = [candidate()]
        delivery.refresh(enabled: false, minutes: 1)
        XCTAssertFalse(delivery.hasScheduledWorkForTesting)
        XCTAssertTrue(harness.confirmations.isEmpty)
        XCTAssertTrue(harness.sleeps.isEmpty)
    }

    func testDueBatchIsConfirmedAndClaimedBeforeOneContentFreeEmission() async {
        let first = candidate()
        let second = candidate(turn: "other")
        let later = candidate(turn: "later", at: 1_050)
        let harness = CompletionReminderHarness(candidates: [first, second, later])
        let delivery = harness.delivery()
        delivery.refresh(enabled: true, minutes: 1)
        await waitUntil { harness.sleeps.count == 1 }
        XCTAssertEqual(harness.sleeps, [60])
        harness.advance(to: 1_060)
        await waitUntil { harness.posts.count == 1 }
        XCTAssertEqual(Set(harness.confirmations), Set([first.id, second.id]))
        XCTAssertEqual(Set(harness.claimed), Set([first.id, second.id]))
        XCTAssertEqual(harness.posts[0].claims.count, 2)
        XCTAssertEqual(harness.candidates, [later])
        delivery.refresh(enabled: false, minutes: 1)
    }

    func testOwnerCompletionCanWaitForLocalTaskPublicationButDueGateIsRequired() async {
        let candidate = candidate()
        let harness = CompletionReminderHarness(candidates: [candidate])
        harness.ineligible.insert(candidate.id)
        let delivery = harness.delivery()
        delivery.refresh(enabled: true, minutes: 1)
        await waitUntil { harness.sleeps.count == 1 }
        XCTAssertTrue(harness.retired.isEmpty, "Local log status can briefly trail the native owner")
        harness.advance(to: 1_060)
        await waitUntil { harness.retired == [candidate.id] }
        XCTAssertTrue(harness.confirmations.isEmpty)
        XCTAssertTrue(harness.posts.isEmpty)
        XCTAssertFalse(delivery.hasScheduledWorkForTesting)
    }

    func testUnavailableConfirmationOrFailedClaimRetiresWithoutRetryLoop() async {
        for failConfirmation in [true, false] {
            let candidate = candidate()
            let harness = CompletionReminderHarness(candidates: [candidate])
            harness.now = 1_060
            harness.confirmSucceeds = !failConfirmation
            harness.claimSucceeds = failConfirmation
            let delivery = harness.delivery()
            delivery.refresh(enabled: true, minutes: 1)
            await waitUntil { harness.retired == [candidate.id] }
            XCTAssertEqual(harness.confirmations, [candidate.id])
            XCTAssertTrue(harness.posts.isEmpty)
            XCTAssertFalse(delivery.hasScheduledWorkForTesting)
        }
    }

    func testIntervalChangeConsumesInFlightConfirmationAndRejectsItsLateResult() async {
        let candidate = candidate()
        let harness = CompletionReminderHarness(candidates: [candidate])
        harness.now = 1_060
        harness.holdConfirmation = true
        let delivery = harness.delivery()
        delivery.refresh(enabled: true, minutes: 1)
        await waitUntil { harness.pendingConfirmation != nil }
        delivery.refresh(enabled: true, minutes: 5)
        XCTAssertEqual(harness.retired, [candidate.id])
        harness.releaseConfirmation(candidate)
        await waitUntil { harness.confirmationReturns == 1 && !delivery.hasScheduledWorkForTesting }
        XCTAssertTrue(harness.posts.isEmpty)
        XCTAssertEqual(harness.confirmations, [candidate.id])
    }

    func testSourceWithdrawalCancelsDeadlineWithoutNativeRead() async {
        let harness = CompletionReminderHarness(candidates: [candidate()])
        let delivery = harness.delivery()
        delivery.refresh(enabled: true, minutes: 1)
        await waitUntil { harness.sleeps.count == 1 }
        harness.candidates = []
        delivery.refresh(enabled: true, minutes: 1)
        harness.advance(to: 1_200)
        XCTAssertFalse(delivery.hasScheduledWorkForTesting)
        XCTAssertTrue(harness.confirmations.isEmpty)
        XCTAssertTrue(harness.posts.isEmpty)
    }

    func testDeadlineReadsChangedPreferenceWithoutWaitingForUIRefresh() async {
        for enabled in [false, true] {
            let harness = CompletionReminderHarness(candidates: [candidate()])
            harness.liveConfiguration = .init(enabled: true, minutes: 1)
            let delivery = harness.delivery()
            delivery.refresh(enabled: true, minutes: 1)
            await waitUntil { harness.sleeps.count == 1 }
            harness.liveConfiguration = .init(enabled: enabled, minutes: enabled ? 5 : 1)
            harness.advance(to: 1_060)
            await waitUntil { enabled ? harness.sleeps.count == 2 : !delivery.hasScheduledWorkForTesting }
            XCTAssertTrue(harness.confirmations.isEmpty)
            XCTAssertTrue(harness.posts.isEmpty)
            if enabled { XCTAssertEqual(harness.sleeps, [60, 240]) }
            else {
                XCTAssertEqual(harness.trackingChanges.last, false)
                XCTAssertTrue(harness.candidates.isEmpty, "Fresh opt-out must reach the source ledger too")
            }
            harness.liveConfiguration = .init(enabled: false, minutes: 1)
            delivery.refresh(enabled: false, minutes: 1)
        }
    }

    func testConfirmationRechecksChangedPreferenceAfterAwaitWithoutUIRefresh() async {
        for enabled in [false, true] {
            let candidate = candidate()
            let harness = CompletionReminderHarness(candidates: [candidate])
            harness.now = 1_060
            harness.holdConfirmation = true
            harness.liveConfiguration = .init(enabled: true, minutes: 1)
            let delivery = harness.delivery()
            delivery.refresh(enabled: true, minutes: 1)
            await waitUntil { harness.pendingConfirmation != nil }
            harness.liveConfiguration = .init(enabled: enabled, minutes: enabled ? 5 : 1)
            harness.releaseConfirmation(candidate)
            await waitUntil { harness.confirmationReturns == 1 && !delivery.hasScheduledWorkForTesting }
            XCTAssertEqual(harness.retired, [candidate.id])
            XCTAssertTrue(harness.posts.isEmpty)
            XCTAssertEqual(harness.confirmations, [candidate.id])
            if !enabled { XCTAssertEqual(harness.trackingChanges.last, false) }
        }
    }

    func testSleepWakeOldDaemonCallbackRemovesOnlyOldNotification() async {
        let first = candidate()
        let harness = CompletionReminderHarness(candidates: [first])
        harness.now = 1_060
        let delivery = harness.delivery()
        delivery.refresh(enabled: true, minutes: 1)
        await waitUntil { harness.posts.count == 1 }
        let old = harness.posts[0]
        delivery.refresh(enabled: false, minutes: 1)
        harness.candidates = [candidate(turn: "second")]
        delivery.refresh(enabled: true, minutes: 1)
        await waitUntil { harness.posts.count == 2 }
        let newer = harness.posts[1]
        XCTAssertNotEqual(old.notificationID, newer.notificationID)
        harness.complete(old.notificationID, succeeded: true)
        await waitUntil { harness.removed.filter { $0 == old.notificationID }.count == 2 }
        XCTAssertFalse(harness.removed.contains(newer.notificationID))
        delivery.refresh(enabled: false, minutes: 1)
    }

    func testWithdrawnEmissionCannotReturnWhenTemporaryReadDirtinessClearsBeforeLateAdd() async {
        let harness = CompletionReminderHarness(candidates: [candidate()])
        harness.now = 1_060
        let delivery = harness.delivery()
        delivery.refresh(enabled: true, minutes: 1)
        await waitUntil { harness.posts.count == 1 }
        let emission = harness.posts[0]
        let originalValidity = harness.validClaims
        harness.validClaims = []
        delivery.refresh(enabled: true, minutes: 1)
        XCTAssertEqual(harness.removed, [emission.notificationID])
        harness.validClaims = originalValidity
        delivery.refresh(enabled: true, minutes: 1)
        harness.complete(emission.notificationID, succeeded: true)
        await waitUntil { harness.removed.count == 2 }
        XCTAssertEqual(harness.removed, [emission.notificationID, emission.notificationID])
        XCTAssertFalse(delivery.hasScheduledWorkForTesting)
    }

    func testGenericBatchSurvivesOneInvalidMemberButNotItsLastMember() async {
        let harness = CompletionReminderHarness(candidates: [candidate(), candidate(turn: "second")])
        harness.now = 1_060
        let delivery = harness.delivery()
        delivery.refresh(enabled: true, minutes: 1)
        await waitUntil { harness.posts.count == 1 }
        let emission = harness.posts[0]
        harness.validClaims.remove(emission.claims[0].id)
        delivery.refresh(enabled: true, minutes: 1)
        XCTAssertTrue(harness.removed.isEmpty)
        harness.validClaims = []
        delivery.refresh(enabled: true, minutes: 1)
        XCTAssertEqual(harness.removed, [emission.notificationID])
    }

    func testDaemonFailureDoesNotRestoreSourceCandidateOrRetry() async {
        let harness = CompletionReminderHarness(candidates: [candidate()])
        harness.now = 1_060
        let delivery = harness.delivery()
        delivery.refresh(enabled: true, minutes: 1)
        await waitUntil { harness.posts.count == 1 }
        harness.complete(harness.posts[0].notificationID, succeeded: false)
        await waitUntil { harness.removed.count == 1 }
        XCTAssertEqual(harness.posts.count, 1)
        XCTAssertEqual(harness.confirmations.count, 1)
        XCTAssertTrue(harness.candidates.isEmpty)
        XCTAssertFalse(delivery.hasScheduledWorkForTesting)
    }

    func testStartupCleanupRequiresExactOwnedNamespaceAndMarker() {
        func request(_ id: String, marker: Bool?) -> UNNotificationRequest {
            let content = UNMutableNotificationContent()
            if let marker { content.userInfo = ["codexCompletionReminder": marker] }
            return UNNotificationRequest(identifier: id, content: content, trigger: nil)
        }
        let requests = [request("completion-reminder-old", marker: true),
                        request("completion-reminder-false", marker: false),
                        request("completion-reminder-unmarked", marker: nil),
                        request("pending-reminder-other", marker: true),
                        request("task-codex-completed", marker: true)]
        XCTAssertEqual(CodexCompletionReminderNotificationCleanup.identifiers(in: requests), ["completion-reminder-old"])
    }

    private func candidate(turn: String = "turn", at uptime: TimeInterval = 1_000) -> CodexUnreadCompletionCandidate {
        .init(taskIdentity: .init(source: "codex", id: UUID().uuidString), turnID: turn,
              binding: .init(epoch: UUID(), ownerClientID: "owner"), firstEligibleUptime: uptime)
    }

    private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
        let deadline = Date.now.addingTimeInterval(2)
        while !condition() {
            guard Date.now < deadline else { XCTFail("Completion reminder fixture did not settle"); return }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

@MainActor
private final class CompletionReminderHarness {
    var now: TimeInterval = 1_000
    var liveConfiguration: CodexCompletionReminderConfiguration?
    var trackingChanges: [Bool] = []
    var candidates: [CodexUnreadCompletionCandidate]
    var ineligible: Set<UUID> = []
    var confirmSucceeds = true
    var claimSucceeds = true
    var holdConfirmation = false
    var pendingConfirmation: CheckedContinuation<CodexUnreadCompletionCandidate?, Never>?
    var confirmations: [UUID] = []
    var confirmationReturns = 0
    var claimed: [UUID] = []
    var retired: [UUID] = []
    var posts: [CodexCompletionReminderEmission] = []
    var removed: [String] = []
    var validClaims: Set<UUID> = []
    var sleeps: [TimeInterval] = []
    private var completions: [String: @Sendable (Bool) -> Void] = [:]
    private var claims: [CodexCompletionEmissionClaim] = []
    private var sleepers: [UUID: (TimeInterval, CheckedContinuation<Void, Error>)] = [:]

    init(candidates: [CodexUnreadCompletionCandidate] = []) { self.candidates = candidates }

    func delivery() -> CodexCompletionReminderDelivery {
        .init(dependencies: .init(now: { self.now }, currentConfiguration: { self.liveConfiguration },
            synchronizeTracking: { enabled in
                self.trackingChanges.append(enabled)
                if !enabled { self.candidates = []; self.validClaims = [] }
            },
            sleep: { try await self.sleep($0) },
            candidates: { self.candidates }, isEligible: { !self.ineligible.contains($0.id) },
            retire: { self.retire($0) }, confirm: { candidate in
                self.confirmations.append(candidate.id)
                if self.holdConfirmation {
                    let result: CodexUnreadCompletionCandidate? = await withCheckedContinuation {
                        self.pendingConfirmation = $0
                    }
                    self.confirmationReturns += 1
                    return result
                }
                self.confirmationReturns += 1
                return self.confirmSucceeds ? candidate : nil
            }, claim: { candidate in
                guard self.claimSucceeds else { return nil }
                self.claimed.append(candidate.id)
                self.candidates.removeAll { $0.id == candidate.id }
                let claim = CodexCompletionEmissionClaim(candidate: candidate)
                self.claims.append(claim)
                self.validClaims.insert(claim.id)
                return claim
            }, isClaimCurrent: { self.validClaims.contains($0.id) }, post: { emission, completion in
                self.posts.append(emission)
                self.completions[emission.notificationID] = completion
            }, remove: { self.removed += $0 }))
    }

    func retire(_ candidate: CodexUnreadCompletionCandidate) {
        retired.append(candidate.id)
        candidates.removeAll { $0.id == candidate.id }
        for claim in claims where claim.candidate.id == candidate.id { validClaims.remove(claim.id) }
    }

    func advance(to uptime: TimeInterval) {
        now = uptime
        let due = sleepers.filter { $0.value.0 <= uptime }
        for (id, sleeper) in due {
            sleepers.removeValue(forKey: id)
            sleeper.1.resume()
        }
    }

    func releaseConfirmation(_ candidate: CodexUnreadCompletionCandidate?) {
        pendingConfirmation?.resume(returning: candidate)
        pendingConfirmation = nil
    }

    func complete(_ id: String, succeeded: Bool) { completions.removeValue(forKey: id)?(succeeded) }

    private func sleep(_ delay: TimeInterval) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled { continuation.resume(throwing: CancellationError()); return }
                sleeps.append(delay)
                sleepers[id] = (now + delay, continuation)
            }
        } onCancel: {
            Task { @MainActor in self.sleepers.removeValue(forKey: id)?.1.resume(throwing: CancellationError()) }
        }
    }
}
