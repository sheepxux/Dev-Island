import Foundation
import IslandCore
import XCTest
@testable import IslandAppLib

final class UsageAlertPolicyTests: XCTestCase {
    private let origin = Date(timeIntervalSince1970: 1_800_000_000)

    func testThresholdChoicesAndDefault() {
        XCTAssertEqual(UsageAlertPolicy.allowedThresholds, [50, 80, 90])
        for value in UsageAlertPolicy.allowedThresholds {
            XCTAssertEqual(UsageAlertPolicy.normalizedThreshold(value), value)
        }
        for value in [-1, 0, 79, 100, Int.max] {
            XCTAssertEqual(UsageAlertPolicy.normalizedThreshold(value), 80)
        }
    }

    func testFirstFreshReadingOnlyEstablishesBaselineAtEveryLevel() {
        for percent in [0.0, 80, 99.6, 100] {
            var policy = UsageAlertPolicy()
            XCTAssertTrue(consume(&policy, percent, at: 0).isEmpty)
            XCTAssertTrue(consume(&policy, percent, at: 1).isEmpty)
        }
    }

    func testThresholdCrossingThenExhaustionEachEmitOncePerCycle() {
        var policy = UsageAlertPolicy()
        XCTAssertTrue(consume(&policy, 79, at: 0).isEmpty)
        let approaching = consume(&policy, 80, at: 1)
        XCTAssertEqual(approaching.map(\.kind), [.approachingLimit])
        XCTAssertEqual(approaching.first?.threshold, 80)
        XCTAssertEqual(approaching.first?.window.usedPercent, 80)
        XCTAssertEqual(approaching.first?.observedAt, origin.addingTimeInterval(1))
        XCTAssertTrue(consume(&policy, 95, at: 2).isEmpty)
        XCTAssertEqual(consume(&policy, 100, at: 3).map(\.kind), [.exhausted])
        XCTAssertTrue(consume(&policy, 100, at: 4).isEmpty)
    }

    func testAResetNamedAFewSecondsApartIsTheSameCycle() {
        let first = window(.primary, 70)
        XCTAssertTrue(UsageAlertPolicy.isSameCycle(first, window(.primary, 85, reset: 10_003)))
        XCTAssertTrue(UsageAlertPolicy.isSameCycle(first, window(.primary, 85, reset: 9_940)))
        XCTAssertFalse(UsageAlertPolicy.isSameCycle(first, window(.primary, 85, reset: 10_061)))
        XCTAssertFalse(UsageAlertPolicy.isSameCycle(first, window(.primary, 85, duration: 10_080)))
        var policy = UsageAlertPolicy()
        XCTAssertTrue(consume(&policy, 70, at: 0).isEmpty)
        XCTAssertEqual(consume(&policy, 85, at: 1, reset: 10_002).map(\.kind), [.approachingLimit])
        XCTAssertTrue(consume(&policy, 90, at: 2, reset: 9_999).isEmpty, "still once per cycle")
    }

    func testDirectExhaustionDoesNotAlsoEmitThresholdAndRoundingDoesNotExhaust() {
        var policy = UsageAlertPolicy()
        _ = consume(&policy, 50, at: 0)
        XCTAssertEqual(consume(&policy, 99.6, at: 1).map(\.kind), [.approachingLimit])
        XCTAssertEqual(consume(&policy, 100, at: 2).map(\.kind), [.exhausted])
        policy.reset()
        _ = consume(&policy, 0, at: 3)
        XCTAssertEqual(consume(&policy, 100, at: 4).map(\.kind), [.exhausted])
    }

    func testPercentageDropWithinSameCycleDoesNotResetOrRepeatAlerts() {
        var policy = UsageAlertPolicy()
        _ = consume(&policy, 70, at: 0)
        XCTAssertEqual(consume(&policy, 100, at: 1).map(\.kind), [.exhausted])
        XCTAssertTrue(consume(&policy, 20, at: 2).isEmpty)
        XCTAssertTrue(consume(&policy, 90, at: 3).isEmpty)
        XCTAssertTrue(consume(&policy, 100, at: 4).isEmpty)
    }

    func testWindowEventsAreIndependentAndHaveStableOrder() {
        var policy = UsageAlertPolicy()
        _ = policy.reconcile(snapshot(at: 0, windows: [window(.secondary, 75), window(.primary, 60)]),
                             enabled: true, now: origin)
        let events = policy.reconcile(snapshot(at: 1, windows: [window(.secondary, 100), window(.primary, 85)]),
                                      enabled: true, now: origin.addingTimeInterval(1))
        XCTAssertEqual(events.map { $0.window.kind }, [.primary, .secondary])
        XCTAssertEqual(events.map(\.kind), [.approachingLimit, .exhausted])
    }

    func testElapsedResetTimeAndExpiredSnapshotCannotDeclareRecovery() {
        var policy = UsageAlertPolicy()
        let old = snapshot(at: 0, windows: [window(.primary, 100, reset: 100)])
        _ = policy.reconcile(old, enabled: true, now: origin)
        XCTAssertTrue(policy.reconcile(old, enabled: true, now: origin.addingTimeInterval(101)).isEmpty)
        XCTAssertTrue(policy.reconcile(nil, enabled: true, now: origin.addingTimeInterval(102)).isEmpty)
        let expiredWindow = snapshot(at: 103, windows: [window(.primary, 0, reset: 100)])
        XCTAssertTrue(policy.reconcile(expiredWindow, enabled: true,
                                       now: origin.addingTimeInterval(103)).isEmpty)
    }

    func testFreshNewProviderCycleConfirmsResetAndAllowsLaterThresholdAgain() {
        var policy = UsageAlertPolicy()
        _ = consume(&policy, 100, at: 0, reset: 100)
        let reset = consume(&policy, 10, at: 101, reset: 1_000)
        XCTAssertEqual(reset.map(\.kind), [.resetConfirmed])
        XCTAssertEqual(reset.first?.window.resetsAt, origin.addingTimeInterval(1_000))
        XCTAssertTrue(consume(&policy, 20, at: 102, reset: 1_000).isEmpty)
        XCTAssertEqual(consume(&policy, 80, at: 103, reset: 1_000).map(\.kind), [.approachingLimit])
    }

    func testChangedResetBeforePriorDeadlineAndChangedDurationOnlySeedNewBaseline() {
        var policy = UsageAlertPolicy()
        _ = consume(&policy, 100, at: 0, reset: 100)
        XCTAssertTrue(consume(&policy, 0, at: 10, reset: 1_000).isEmpty)
        let changedDuration = snapshot(at: 1_001,
                                      windows: [window(.primary, 0, reset: 2_000, duration: 60)])
        XCTAssertTrue(policy.reconcile(changedDuration, enabled: true,
                                       now: origin.addingTimeInterval(1_001)).isEmpty)
    }

    func testChangedCycleWithoutPriorHighUsageOrWithoutDecreaseDoesNotClaimReset() {
        for (before, after) in [(10.0, 0.0), (80, 85), (100, 100)] {
            var policy = UsageAlertPolicy()
            _ = consume(&policy, before, at: 0, reset: 100)
            XCTAssertTrue(consume(&policy, after, at: 101, reset: 1_000).isEmpty)
        }
    }

    func testDisableAndReenableDoNotReplayOldHighUsageButFutureEscalationWorks() {
        var policy = UsageAlertPolicy()
        _ = consume(&policy, 70, at: 0)
        XCTAssertEqual(consume(&policy, 85, at: 1).map(\.kind), [.approachingLimit])
        XCTAssertTrue(policy.reconcile(nil, enabled: false, now: origin.addingTimeInterval(2)).isEmpty)
        XCTAssertTrue(consume(&policy, 90, at: 3).isEmpty)
        XCTAssertTrue(consume(&policy, 95, at: 4).isEmpty)
        XCTAssertEqual(consume(&policy, 100, at: 5).map(\.kind), [.exhausted])
    }

    func testThresholdChangeEstablishesBaselineWithoutCatchUp() {
        var policy = UsageAlertPolicy()
        _ = consume(&policy, 60, at: 0)
        XCTAssertTrue(consume(&policy, 65, at: 1, threshold: 50).isEmpty)
        XCTAssertTrue(consume(&policy, 70, at: 2, threshold: 50).isEmpty)
        XCTAssertTrue(consume(&policy, 75, at: 3, threshold: 90).isEmpty)
        XCTAssertEqual(consume(&policy, 90, at: 4, threshold: 90).map(\.kind), [.approachingLimit])
    }

    func testOlderOrSameTimestampCannotUpgradeAlertOrReplaceCycle() {
        var policy = UsageAlertPolicy()
        _ = consume(&policy, 20, at: 10)
        for timestamp in [9.0, 10] {
            let old = snapshot(at: timestamp, windows: [window(.primary, 100, reset: 2_000)])
            XCTAssertTrue(policy.reconcile(old, enabled: true,
                                           now: origin.addingTimeInterval(11)).isEmpty)
        }
        XCTAssertEqual(consume(&policy, 80, at: 12).map(\.kind), [.approachingLimit])
    }

    func testStaleFutureUnknownAndInvalidClockReadingsNeverAlert() {
        var policy = UsageAlertPolicy()
        _ = consume(&policy, 20, at: 0)
        let high = snapshot(at: 1, windows: [window(.primary, 100)])
        for now in [origin, origin.addingTimeInterval(902), Date(timeIntervalSince1970: .nan)] {
            XCTAssertTrue(policy.reconcile(high, enabled: true, now: now).isEmpty)
        }
        XCTAssertTrue(policy.reconcile(nil, enabled: true, now: origin.addingTimeInterval(2)).isEmpty)
        XCTAssertEqual(consume(&policy, 80, at: 2).map(\.kind), [.approachingLimit])
    }

    func testFreshnessBoundaryAndMissingInvalidExpiredReset() {
        for reset in [nil, Date(timeIntervalSince1970: .infinity), origin.addingTimeInterval(1)] {
            var policy = UsageAlertPolicy()
            _ = consume(&policy, 20, at: 0)
            let invalid = AgentUsageWindow(kind: .primary, usedPercent: 100,
                                           durationMinutes: 300, resetsAt: reset)!
            XCTAssertTrue(policy.reconcile(snapshot(at: 1, windows: [invalid]), enabled: true,
                                           now: origin.addingTimeInterval(1)).isEmpty)
        }
        var policy = UsageAlertPolicy()
        _ = consume(&policy, 20, at: 0)
        let high = snapshot(at: 2, windows: [window(.primary, 80)])
        XCTAssertEqual(policy.reconcile(high, enabled: true,
                                        now: origin.addingTimeInterval(902)).map(\.kind), [.approachingLimit])
    }

    func testNewlyObservedWindowSeedsWithoutDisturbingExistingWindow() {
        var policy = UsageAlertPolicy()
        _ = consume(&policy, 20, at: 0)
        let events = policy.reconcile(snapshot(at: 1,
                                              windows: [window(.secondary, 100), window(.primary, 80)]),
                                      enabled: true, now: origin.addingTimeInterval(1))
        XCTAssertEqual(events.map { $0.window.kind }, [.primary])
        XCTAssertEqual(events.map(\.kind), [.approachingLimit])
    }

    private func consume(_ policy: inout UsageAlertPolicy, _ percent: Double,
                         at seconds: TimeInterval, reset: TimeInterval = 10_000,
                         threshold: Int = 80) -> [UsageAlertPolicy.Alert] {
        policy.reconcile(snapshot(at: seconds, windows: [window(.primary, percent, reset: reset)]),
                         enabled: true, threshold: threshold, now: origin.addingTimeInterval(seconds))
    }

    private func snapshot(at seconds: TimeInterval, windows: [AgentUsageWindow]) -> AgentUsageSnapshot {
        AgentUsageSnapshot(provider: .codex, observedAt: origin.addingTimeInterval(seconds), windows: windows)!
    }

    private func window(_ kind: AgentUsageWindow.Kind, _ percent: Double,
                        reset: TimeInterval = 10_000, duration: Int = 300) -> AgentUsageWindow {
        AgentUsageWindow(kind: kind, usedPercent: percent, durationMinutes: duration,
                         resetsAt: origin.addingTimeInterval(reset))!
    }
}
