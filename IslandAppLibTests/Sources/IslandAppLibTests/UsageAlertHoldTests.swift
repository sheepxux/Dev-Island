import Foundation
import IslandCore
import XCTest
@testable import IslandAppLib

/// Usage alerts that come while the person is away wait for them, as Vibe
/// Island's do, without loosening any rule an alert is shown by.
final class UsageAlertHoldTests: XCTestCase {
    private let origin = Date(timeIntervalSince1970: 1_800_000_000)
    private var reset: Date { origin.addingTimeInterval(5 * 3600) }

    private func window(_ percent: Double, _ kind: AgentUsageWindow.Kind = .primary,
                        minutes: Int = 300, resetsAt: Date? = nil) -> AgentUsageWindow {
        AgentUsageWindow(kind: kind, usedPercent: percent, durationMinutes: minutes,
                         resetsAt: resetsAt ?? reset)!
    }

    private func alert(_ kind: UsageAlertPolicy.Alert.Kind, _ percent: Double, at seconds: TimeInterval,
                       provider: AgentUsageSnapshot.Provider = .codex,
                       window: AgentUsageWindow? = nil) -> UsageAlertPolicy.Alert {
        UsageAlertPolicy.Alert(provider: provider, kind: kind, window: window ?? self.window(percent),
                               observedAt: origin.addingTimeInterval(seconds), threshold: 80)
    }

    private func reading(_ windows: [AgentUsageWindow], at seconds: TimeInterval,
                         provider: AgentUsageSnapshot.Provider = .codex) -> AgentUsageSnapshot {
        AgentUsageSnapshot(provider: provider, observedAt: origin.addingTimeInterval(seconds), windows: windows)!
    }

    private func at(_ seconds: TimeInterval) -> Date { origin.addingTimeInterval(seconds) }

    func testAnAlertShownOnReturnWithinTheFreshnessWindowIsUnchanged() {
        var hold = UsageAlertHold()
        let held = alert(.approachingLimit, 82, at: 0)
        hold.hold(held)
        XCTAssertEqual(hold.release(now: at(10 * 60)), [held])
        XCTAssertTrue(hold.isEmpty)
    }

    func testANewerReadingOfTheSameWindowBringsTheNumbersUpToDate() {
        var hold = UsageAlertHold()
        hold.hold(alert(.approachingLimit, 82, at: 0))
        hold.observe(reading([window(91)], at: 40 * 60), provider: .codex)
        let shown = hold.release(now: at(45 * 60))
        XCTAssertEqual(shown.map(\.kind), [.approachingLimit])
        XCTAssertEqual(shown.first?.window.usedPercent, 91)
        XCTAssertEqual(shown.first?.observedAt, at(40 * 60))
    }

    func testAStaleAlertWaitsForAFreshReadingInsteadOfShowingOldNumbers() {
        var hold = UsageAlertHold()
        hold.hold(alert(.approachingLimit, 82, at: 0))
        // Back after an hour, with nothing newer: the reading is too old.
        XCTAssertTrue(hold.release(now: at(60 * 60)).isEmpty)
        XCTAssertEqual(hold.count, 1, "it keeps waiting")
        // The next reading of the same window confirms it.
        hold.observe(reading([window(84)], at: 70 * 60), provider: .codex)
        XCTAssertEqual(hold.release(now: at(70 * 60 + 5)).first?.window.usedPercent, 84)
    }

    func testAnAlertWhoseWindowEndedIsDropped() {
        var hold = UsageAlertHold()
        hold.hold(alert(.exhausted, 100, at: 0))
        XCTAssertTrue(hold.release(now: reset).isEmpty)
        XCTAssertTrue(hold.isEmpty)

        // A newer reading in a new cycle says the same.
        hold.hold(alert(.approachingLimit, 85, at: 0))
        let next = window(3, resetsAt: reset.addingTimeInterval(5 * 3600))
        hold.observe(reading([next], at: 60), provider: .codex)
        XCTAssertTrue(hold.release(now: at(120)).isEmpty)
        XCTAssertTrue(hold.isEmpty)
    }

    func testTheLatestAlertForAWindowIsTheOneThatWaits() {
        var hold = UsageAlertHold()
        hold.hold(alert(.approachingLimit, 81, at: 0))
        hold.hold(alert(.exhausted, 100, at: 60))
        // An out-of-order earlier one cannot replace it.
        hold.hold(alert(.approachingLimit, 81, at: 30))
        XCTAssertEqual(hold.count, 1)
        XCTAssertEqual(hold.release(now: at(120)).map(\.kind), [.exhausted])
    }

    func testWindowsAndProvidersWaitSeparatelyAndComeOutInAStableOrder() {
        var hold = UsageAlertHold()
        let weekly = window(81, .secondary, minutes: 10080, resetsAt: origin.addingTimeInterval(86400))
        hold.hold(alert(.approachingLimit, 81, at: 0, window: weekly))
        hold.hold(alert(.approachingLimit, 82, at: 0, provider: .claudeCode))
        hold.hold(alert(.approachingLimit, 83, at: 0))
        let shown = hold.release(now: at(60))
        XCTAssertEqual(shown.map(\.provider), [.claudeCode, .codex, .codex])
        XCTAssertEqual(shown.map(\.window.kind), [.primary, .primary, .secondary])
    }

    func testAReadingThatFellBelowWhatTheAlertSaysDropsIt() {
        var hold = UsageAlertHold()
        hold.hold(alert(.approachingLimit, 82, at: 0))
        hold.observe(reading([window(40)], at: 60), provider: .codex)
        XCTAssertTrue(hold.release(now: at(90)).isEmpty)
        XCTAssertTrue(hold.isEmpty)
    }

    func testAnotherProvidersReadingDoesNotTouchTheAlert() {
        var hold = UsageAlertHold()
        let held = alert(.approachingLimit, 82, at: 0)
        hold.hold(held)
        hold.observe(reading([window(10)], at: 60, provider: .claudeCode), provider: .codex)
        hold.observe(reading([window(12)], at: 60, provider: .claudeCode), provider: .claudeCode)
        XCTAssertEqual(hold.release(now: at(90)), [held])
    }

    func testDroppingOneProviderKeepsTheOther() {
        var hold = UsageAlertHold()
        hold.hold(alert(.approachingLimit, 82, at: 0))
        hold.hold(alert(.approachingLimit, 82, at: 0, provider: .claudeCode))
        hold.drop(provider: .codex)
        XCTAssertEqual(hold.release(now: at(60)).map(\.provider), [.claudeCode])
        hold.hold(alert(.approachingLimit, 82, at: 0))
        hold.drop()
        XCTAssertTrue(hold.isEmpty)
    }

    func testAnAlertFromTheFutureIsNotShown() {
        var hold = UsageAlertHold()
        hold.hold(alert(.approachingLimit, 82, at: 600))
        XCTAssertTrue(hold.release(now: at(0)).isEmpty)
    }
}

/// Away is the displays asleep, the screen locked, another user switched in,
/// or two minutes without input; back is back for a second.
final class UserPresenceTests: XCTestCase {
    func testEachSignalAloneMeansAway() {
        XCTAssertFalse(UserPresenceSignals().isAway)
        XCTAssertTrue(UserPresenceSignals(displaysAsleep: true).isAway)
        XCTAssertTrue(UserPresenceSignals(screenLocked: true).isAway)
        XCTAssertTrue(UserPresenceSignals(onConsole: false).isAway)
        XCTAssertTrue(UserPresenceSignals(idleSeconds: UserPresence.idleLimit).isAway)
        XCTAssertFalse(UserPresenceSignals(idleSeconds: UserPresence.idleLimit - 1).isAway)
        // An unreadable idle time is not taken as away.
        XCTAssertFalse(UserPresenceSignals(idleSeconds: .nan).isAway)
        XCTAssertFalse(UserPresenceSignals(idleSeconds: .infinity).isAway)
    }

    func testTheLimitsAreShortEnoughToMatter() {
        XCTAssertEqual(UserPresence.idleLimit, 120)
        XCTAssertLessThanOrEqual(UserPresence.settle, 2)
        XCTAssertLessThanOrEqual(UserPresence.pollInterval, 1)
    }

    func testBackMeansBackForTheSettleTime() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var comeback = UserPresenceReturn()
        XCTAssertFalse(comeback.update(away: true, now: start))
        XCTAssertFalse(comeback.update(away: false, now: start.addingTimeInterval(1)))
        XCTAssertFalse(comeback.update(away: false, now: start.addingTimeInterval(1.5)))
        // Gone again before it settled: starts over.
        XCTAssertFalse(comeback.update(away: true, now: start.addingTimeInterval(1.8)))
        XCTAssertFalse(comeback.update(away: false, now: start.addingTimeInterval(2)))
        XCTAssertTrue(comeback.update(away: false, now: start.addingTimeInterval(2 + UserPresence.settle)))
    }

    func testAClockThatWentBackStartsTheSettleOver() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var comeback = UserPresenceReturn()
        _ = comeback.update(away: false, now: start)
        XCTAssertFalse(comeback.update(away: false, now: start.addingTimeInterval(-30)))
        XCTAssertTrue(comeback.update(away: false, now: start.addingTimeInterval(-30 + UserPresence.settle)))
    }
}
