import XCTest
@testable import IslandAppLib
import IslandCore

final class UsageSnapshotPresentationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    func testOnlyActualExhaustionDisplaysOneHundredPercent() {
        for value in [99.5, 99.6, 99.95, 99.999_999] {
            XCTAssertLessThan(UsageSnapshotPresentation.displayedPercent(value), 100)
            XCTAssertFalse(
                UsageSnapshotPresentation.usedLabel(value, language: .english).contains("100"),
                "\(value) is not an exhausted window"
            )
        }
        XCTAssertEqual(UsageSnapshotPresentation.usedLabel(100, language: .english), "100% used")
        XCTAssertEqual(UsageSnapshotPresentation.usedLabel(0, language: .english), "0% used")
    }

    func testFreshnessSeparatesFutureAndStaleSnapshotsAtTheBoundary() {
        XCTAssertEqual(UsageSnapshotPresentation.freshness(snapshot(observedAt: now), at: now), .fresh)
        XCTAssertEqual(
            UsageSnapshotPresentation.freshness(snapshot(observedAt: now.addingTimeInterval(-900)), at: now),
            .fresh
        )
        XCTAssertEqual(
            UsageSnapshotPresentation.freshness(snapshot(observedAt: now.addingTimeInterval(-901)), at: now),
            .stale
        )
        XCTAssertEqual(
            UsageSnapshotPresentation.freshness(snapshot(observedAt: now.addingTimeInterval(1)), at: now),
            .future
        )
    }

    func testExpiredResetNeverDisplaysTheOldPercentAsCurrentOrInventsZero() {
        let expired = window(used: 88, reset: now)
        let current = snapshot(observedAt: now, window: expired)
        let label = UsageSnapshotPresentation.windowSummary(expired, snapshot: current, at: now, language: .english)

        XCTAssertEqual(label, "5-hour window · Awaiting fresh data")
        XCTAssertFalse(label.contains("88"))
        XCTAssertFalse(label.contains("0%"))
    }

    func testFutureSnapshotSuppressesCurrentUsageEvenBeforeItsResetTime() {
        let upcoming = window(used: 100, reset: now.addingTimeInterval(3_600))
        let future = snapshot(observedAt: now.addingTimeInterval(60), window: upcoming)

        XCTAssertEqual(
            UsageSnapshotPresentation.windowSummary(upcoming, snapshot: future, at: now, language: .english),
            "5-hour window · Time unavailable"
        )
    }

    func testMissingResetDoesNotPreventDisplayingProviderUsage() {
        let noReset = window(used: 81.9, reset: nil)
        let current = snapshot(observedAt: now, window: noReset)

        XCTAssertEqual(
            UsageSnapshotPresentation.windowSummary(noReset, snapshot: current, at: now, language: .english),
            "5-hour window · 81.9% used"
        )
    }

    func testAWindowSaysWhenItResets() {
        let weekly = window(used: 12, reset: now.addingTimeInterval(3 * 86_400 + 4 * 3_600 + 59))
        let current = snapshot(observedAt: now, window: weekly)
        XCTAssertEqual(
            UsageSnapshotPresentation.windowSummary(weekly, snapshot: current, at: now, language: .english),
            "5-hour window · 12% used · resets in 3d 4h"
        )
        XCTAssertEqual(
            UsageSnapshotPresentation.windowSummary(weekly, snapshot: current, at: now, language: .simplifiedChinese),
            "5 小时窗口 · 已使用 12% · 3 天 4 小时后重置"
        )
    }

    func testTheTimeToAResetIsCoarseAndNeverRoundedUp() {
        func label(_ seconds: TimeInterval) -> String {
            UsageSnapshotPresentation.resetsInLabel(until: now.addingTimeInterval(seconds), at: now, language: .english)
        }
        XCTAssertEqual(label(3 * 86_400), "resets in 3d")
        XCTAssertEqual(label(86_400 + 3_599), "resets in 1d")
        XCTAssertEqual(label(86_400 + 3_600), "resets in 1d 1h")
        XCTAssertEqual(label(2 * 3_600 + 10 * 60 + 59), "resets in 2h 10m")
        XCTAssertEqual(label(3_600), "resets in 1h")
        XCTAssertEqual(label(59 * 60 + 59), "resets in 59m")
        XCTAssertEqual(label(60), "resets in 1m")
        XCTAssertEqual(label(59), "resets in under a minute")
        XCTAssertEqual(label(-5), "resets in under a minute")
        // A corrupt reset time is bounded, not converted into a trap.
        XCTAssertEqual(label(1e300), "resets in 999d")
        XCTAssertEqual(label(.infinity), "resets in 999d")
    }

    func testWindowNamesFollowActualDurationRatherThanPrimaryOrSecondaryKind() {
        let cases: [(Int, String)] = [
            (300, "5-hour window"),
            (10_080, "Weekly window"),
            (2_880, "2-day window"),
            (120, "2-hour window"),
            (90, "90-minute window"),
        ]
        for (minutes, expected) in cases {
            for kind in [AgentUsageWindow.Kind.primary, .secondary] {
                let value = AgentUsageWindow(kind: kind, usedPercent: 12, durationMinutes: minutes, resetsAt: nil)!
                XCTAssertEqual(UsageSnapshotPresentation.windowLabel(value, language: .english), expected)
            }
        }
    }

    func testUsageDestinationSupersedesPendingAgentAndHistoryDestinations() {
        let presentation = SettingsPresentation()
        XCTAssertTrue(presentation.requestAgent("codex"))
        presentation.showsHistory = true

        presentation.requestUsage()
        XCTAssertTrue(presentation.requestedUsage)
        XCTAssertNil(presentation.requestedAgentSource)
        XCTAssertFalse(presentation.showsHistory)
        XCTAssertEqual(presentation.usageRequestID, 1)

        presentation.requestUsage()
        XCTAssertEqual(presentation.usageRequestID, 2, "Repeated clicks must reveal Usage after manual pane changes")
        XCTAssertTrue(presentation.requestAgent("hermes"))
        XCTAssertFalse(presentation.requestedUsage)
        XCTAssertEqual(presentation.requestedAgentSource, "hermes")
    }

    func testExplicitHistoryRequestCancelsUnconsumedUsageAndAgentDestinations() {
        let presentation = SettingsPresentation()
        presentation.requestUsage()
        presentation.requestHistory()
        XCTAssertTrue(presentation.showsHistory)
        XCTAssertFalse(presentation.requestedUsage)
        XCTAssertNil(presentation.requestedAgentSource)

        XCTAssertTrue(presentation.requestAgent("codex"))
        presentation.requestHistory()
        XCTAssertTrue(presentation.showsHistory)
        XCTAssertFalse(presentation.requestedUsage)
        XCTAssertNil(presentation.requestedAgentSource)

        presentation.requestUsage()
        XCTAssertFalse(presentation.showsHistory)
        XCTAssertTrue(presentation.requestedUsage)
        XCTAssertEqual(presentation.usageRequestID, 2)
    }

    private func window(used: Double = 42, reset: Date? = nil) -> AgentUsageWindow {
        AgentUsageWindow(kind: .primary, usedPercent: used, durationMinutes: 300, resetsAt: reset)!
    }

    private func snapshot(observedAt: Date, window: AgentUsageWindow? = nil) -> AgentUsageSnapshot {
        AgentUsageSnapshot(provider: .codex, observedAt: observedAt, windows: [window ?? self.window()])!
    }
}
