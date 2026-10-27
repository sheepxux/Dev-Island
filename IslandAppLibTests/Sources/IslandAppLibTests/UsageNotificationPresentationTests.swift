import XCTest
@testable import IslandAppLib
import IslandCore

final class UsageNotificationPresentationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func alert(kind: UsageAlertPolicy.Alert.Kind = .exhausted,
                       observedAt: Date? = nil, reset: Date? = nil,
                       used: Double = 100) -> UsageAlertPolicy.Alert {
        .init(kind: kind, window: AgentUsageWindow(kind: .primary, usedPercent: used,
            durationMinutes: 300, resetsAt: reset ?? now.addingTimeInterval(3_600))!,
            observedAt: observedAt ?? now, threshold: 80)
    }

    func testLateDeliveryRejectsStaleFutureExpiredAndInvalidClock() {
        XCTAssertTrue(UsageNotificationPresentation.isCurrent(alert(), at: now))
        XCTAssertTrue(UsageNotificationPresentation.isCurrent(alert(observedAt: now.addingTimeInterval(-900)), at: now))
        XCTAssertFalse(UsageNotificationPresentation.isCurrent(alert(observedAt: now.addingTimeInterval(-901)), at: now))
        XCTAssertFalse(UsageNotificationPresentation.isCurrent(alert(observedAt: now.addingTimeInterval(1)), at: now))
        XCTAssertFalse(UsageNotificationPresentation.isCurrent(alert(reset: now), at: now))
        XCTAssertFalse(UsageNotificationPresentation.isCurrent(alert(), at: Date(timeIntervalSince1970: .infinity)))
    }

    func testLocalizedNewCycleDoesNotPromiseRestoredAccountCapacity() {
        let value = alert(kind: .resetConfirmed, used: 1.2)
        XCTAssertEqual(UsageNotificationPresentation.title(for: value, language: .simplifiedChinese), "检测到新的 Codex 额度周期")
        XCTAssertEqual(UsageNotificationPresentation.title(for: value, language: .english), "New Codex quota window detected")
        XCTAssertEqual(UsageNotificationPresentation.body(for: value, language: .english),
            "5-hour window · 1.2% used. Open Usage & Limits for details.")
    }

    func testNearingLimitBannerDoesNotRoundUpToExhaustion() {
        let value = alert(kind: .approachingLimit, used: 99.99)
        let body = UsageNotificationPresentation.body(for: value, language: .english)
        XCTAssertTrue(body.contains("99.9%"))
        XCTAssertFalse(body.contains("100%"))
        XCTAssertEqual(UsageNotificationPresentation.title(for: alert(), language: .simplifiedChinese),
            "Codex 用量已达上限")
    }
}
