import XCTest
@testable import IslandAppLib
import IslandCore

final class UsageNotificationLedgerTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testOldCompletionCannotRetireNewCycleInTheSameSlot() {
        var ledger = UsageNotificationLedger()
        let first = ledger.begin(alert(observedAt: now.addingTimeInterval(-901))).emission
        let next = ledger.begin(alert())

        XCTAssertEqual(next.replacedIdentifier, first.identifier)
        XCTAssertNotEqual(next.emission.identifier, first.identifier)
        XCTAssertFalse(ledger.retire(first), "An expired add completion must not retire the newer same-slot alert")
        XCTAssertTrue(ledger.isCurrent(next.emission))
        XCTAssertEqual(ledger.count, 1)
        XCTAssertFalse(ledger.permitsPresentation(identifier: first.identifier, enabled: true, threshold: 80, at: now))
        XCTAssertTrue(ledger.permitsPresentation(identifier: next.emission.identifier, enabled: true, threshold: 80, at: now))
    }

    func testDisableOrSleepClearInvalidatesLateCallbacksAcrossReenable() {
        var ledger = UsageNotificationLedger()
        let old = ledger.begin(alert()).emission
        XCTAssertEqual(ledger.clear(), [old.identifier])
        XCTAssertFalse(ledger.permitsPresentation(identifier: old.identifier, enabled: true, threshold: 80, at: now))

        let current = ledger.begin(alert()).emission
        XCTAssertFalse(ledger.retire(old))
        XCTAssertNotEqual(current.identifier, old.identifier)
        XCTAssertTrue(ledger.isCurrent(current))
        XCTAssertTrue(ledger.contains(identifier: current.identifier))
    }

    func testLiveTrackingAndRemovalRemainBoundedAcrossRepeatedQuotaCycles() {
        var ledger = UsageNotificationLedger()
        var posted: Set<String> = []
        var removed: Set<String> = []
        for cycle in 0..<12 {
            for window in [AgentUsageWindow.Kind.primary, .secondary] {
                for event in [UsageAlertPolicy.Alert.Kind.approachingLimit, .exhausted, .resetConfirmed] {
                    let result = ledger.begin(alert(window: window, event: event,
                        observedAt: now.addingTimeInterval(Double(cycle))))
                    XCTAssertTrue(posted.insert(result.emission.identifier).inserted)
                    if let obsolete = result.replacedIdentifier { removed.insert(obsolete) }
                    XCTAssertLessThanOrEqual(ledger.count, 6)
                }
            }
            XCTAssertEqual(ledger.count, 6)
            XCTAssertEqual(posted.subtracting(removed).count, 6)
        }
        XCTAssertEqual(Set(ledger.clear()), posted.subtracting(removed))
        XCTAssertEqual(ledger.count, 0)
    }

    func testForegroundGateRechecksOptInAndFreshnessAfterScheduling() {
        var ledger = UsageNotificationLedger()
        let emission = ledger.begin(alert()).emission
        XCTAssertTrue(ledger.permitsPresentation(identifier: emission.identifier, enabled: true, threshold: 80, at: now))
        XCTAssertFalse(ledger.permitsPresentation(identifier: emission.identifier, enabled: false, threshold: 80, at: now))
        XCTAssertFalse(ledger.permitsPresentation(identifier: emission.identifier, enabled: true, threshold: 80,
            at: now.addingTimeInterval(901)))
        XCTAssertFalse(ledger.permitsPresentation(identifier: "untracked", enabled: true, threshold: 80, at: now))
    }

    func testThresholdChangeBeforeObserverCleanupRejectsQueuedOldThreshold() {
        var ledger = UsageNotificationLedger()
        let emission = ledger.begin(alert(used: 85)).emission
        XCTAssertTrue(ledger.permitsPresentation(identifier: emission.identifier,
            enabled: true, threshold: 80, at: now))

        // Simulate reading the new preference before the defaults observer has
        // cleared the ledger. The queued 85% / threshold-80 banner must not show.
        XCTAssertEqual(ledger.count, 1)
        XCTAssertTrue(ledger.isCurrent(emission))
        XCTAssertFalse(ledger.permitsPresentation(identifier: emission.identifier,
            enabled: true, threshold: 90, at: now))
        XCTAssertFalse(ledger.permitsPresentation(identifier: emission.identifier,
            enabled: true, threshold: 50, at: now), "Every preference change starts a new quiet baseline")
        XCTAssertTrue(ledger.permitsPresentation(identifier: emission.identifier,
            enabled: true, threshold: 0, at: now), "Unsupported preferences normalize to the default threshold")
    }

    func testForegroundGateRejectsAWindowThatExpiredAfterScheduling() {
        var ledger = UsageNotificationLedger()
        let emission = ledger.begin(alert(reset: now.addingTimeInterval(30))).emission
        XCTAssertTrue(ledger.permitsPresentation(identifier: emission.identifier, enabled: true, threshold: 80, at: now))
        XCTAssertFalse(ledger.permitsPresentation(identifier: emission.identifier, enabled: true, threshold: 80,
            at: now.addingTimeInterval(30)))
    }

    func testFailedCurrentEmissionRetiresItsOwnSlotOnly() {
        var ledger = UsageNotificationLedger()
        let first = ledger.begin(alert()).emission
        let otherWindow = ledger.begin(alert(window: .secondary)).emission

        XCTAssertTrue(ledger.retire(first))
        XCTAssertFalse(ledger.contains(identifier: first.identifier))
        XCTAssertTrue(ledger.isCurrent(otherWindow))
        XCTAssertEqual(ledger.count, 1)
    }

    func testEachProviderHasItsOwnEmissionsAndIsClearedAlone() {
        var ledger = UsageNotificationLedger()
        let codex = ledger.begin(alert()).emission
        let claude = ledger.begin(alert(provider: .claudeCode))
        XCTAssertNil(claude.replacedIdentifier, "the same window and event of another provider is another alert")
        XCTAssertEqual(ledger.count, 2)
        XCTAssertEqual(ledger.provider(ofIdentifier: codex.identifier), .codex)
        XCTAssertEqual(ledger.provider(ofIdentifier: claude.emission.identifier), .claudeCode)
        XCTAssertNil(ledger.provider(ofIdentifier: "usage-alert-unknown"))

        XCTAssertEqual(ledger.clear(provider: .claudeCode), [claude.emission.identifier])
        XCTAssertTrue(ledger.isCurrent(codex))
        XCTAssertFalse(ledger.isCurrent(claude.emission))
        XCTAssertEqual(ledger.clear(), [codex.identifier])
        XCTAssertEqual(ledger.count, 0)
    }

    private func alert(provider: AgentUsageSnapshot.Provider = .codex,
                       window: AgentUsageWindow.Kind = .primary,
                       event: UsageAlertPolicy.Alert.Kind = .approachingLimit,
                       observedAt: Date? = nil, reset: Date? = nil, used: Double = 81) -> UsageAlertPolicy.Alert {
        .init(provider: provider, kind: event,
            window: AgentUsageWindow(kind: window, usedPercent: used, durationMinutes: 300,
                resetsAt: reset ?? now.addingTimeInterval(3_600))!,
            observedAt: observedAt ?? now, threshold: 80)
    }
}
