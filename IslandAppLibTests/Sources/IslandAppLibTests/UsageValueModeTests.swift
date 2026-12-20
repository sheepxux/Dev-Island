import IslandCore
import XCTest
@testable import IslandAppLib

/// Usage & Limits › "Show Percent As" (contract v7.2.112): the number a
/// usage window shows is how much is used, or how much is left.
@MainActor
final class UsageValueModeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func window(_ kind: AgentUsageWindow.Kind = .primary, _ used: Double, minutes: Int = 300,
                        resetsIn: TimeInterval? = 3_600) throws -> AgentUsageWindow {
        try XCTUnwrap(AgentUsageWindow(kind: kind, usedPercent: used, durationMinutes: minutes,
                                       resetsAt: resetsIn.map { now.addingTimeInterval($0) }))
    }

    private func snapshot(_ windows: [AgentUsageWindow],
                          provider: AgentUsageSnapshot.Provider = .codex) throws -> AgentUsageSnapshot {
        try XCTUnwrap(AgentUsageSnapshot(provider: provider, observedAt: now.addingTimeInterval(-60),
                                         windows: windows))
    }

    private func reading(_ provider: AgentUsageSnapshot.Provider,
                         _ windows: [AgentUsageWindow]) throws -> IslandBarUsage.Reading {
        IslandBarUsage.Reading(source: provider.rawValue, name: provider == .codex ? "Codex" : "Claude Code",
                               snapshot: try snapshot(windows, provider: provider), referenceDate: now)
    }

    // MARK: - The preference

    func testUsedIsTheDefaultAndAnUnknownValueReadsAsIt() throws {
        XCTAssertEqual(UsageValueMode.defaultValue, .used)
        XCTAssertEqual(UsageValueMode.preferenceKey, "devIsland.usage.valueMode")
        XCTAssertEqual(UsageValueMode.allCases, [.used, .remaining])
        XCTAssertEqual(UsageValueMode.stored(nil), .used)
        XCTAssertEqual(UsageValueMode.stored("nonsense"), .used)
        XCTAssertEqual(UsageValueMode.stored("remaining"), .remaining)

        let suite = "UsageValueModeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(UsageValueMode.current(in: defaults), .used, "nothing stored")
        UsagePreferences.registerDefaults(in: defaults)
        XCTAssertEqual(UsageValueMode.current(in: defaults), .used, "the registered default")
        defaults.set(UsageValueMode.remaining.rawValue, forKey: UsageValueMode.preferenceKey)
        XCTAssertEqual(UsageValueMode.current(in: defaults), .remaining)
        defaults.set(7, forKey: UsageValueMode.preferenceKey)
        XCTAssertEqual(UsageValueMode.current(in: defaults), .used, "a value of the wrong kind")
    }

    // MARK: - The number

    func testWhatIsLeftIsWhatTheUsedNumberLeavesOfOneHundred() {
        for used in stride(from: 0.0, through: 100.0, by: 0.37) {
            XCTAssertEqual(UsageValueMode.used.wholePercent(used: used)
                           + UsageValueMode.remaining.wholePercent(used: used), 100, "\(used)")
        }
        XCTAssertEqual(UsageStripPresentation.percentLabel(5.4, mode: .remaining), "95%")
        XCTAssertEqual(UsageStripPresentation.percentLabel(43.9, mode: .remaining), "57%")
        XCTAssertEqual(UsageStripPresentation.percentLabel(0, mode: .remaining), "100%")
        XCTAssertEqual(UsageStripPresentation.percentLabel(100, mode: .remaining), "0%")
        // Out of range, as a corrupt reading might be: still a percent.
        XCTAssertEqual(UsageStripPresentation.percentLabel(140, mode: .remaining), "0%")
        XCTAssertEqual(UsageStripPresentation.percentLabel(-3, mode: .remaining), "100%")
        // Asking for the used number is asking for what was always shown.
        for used in [0, 5.4, 43.9, 99.96, 100] {
            XCTAssertEqual(UsageStripPresentation.percentLabel(used, mode: .used),
                           UsageStripPresentation.percentLabel(used))
        }
    }

    func testNothingLeftIsOnlySaidOfAWindowThatIsUsedUp() {
        for (used, left) in [(99.5, "0.5% left"), (99.6, "0.4% left"), (99.96, "0.1% left"),
                             (99.999_999, "0.1% left")] {
            XCTAssertEqual(UsageStripPresentation.percentLabel(used, mode: .remaining), "1%", "\(used)")
            XCTAssertEqual(UsageSnapshotPresentation.valueLabel(used, mode: .remaining, language: .english),
                           left, "\(used)")
        }
        XCTAssertEqual(UsageSnapshotPresentation.valueLabel(100, mode: .remaining, language: .english), "0% left")
        XCTAssertEqual(UsageSnapshotPresentation.valueLabel(0, mode: .remaining, language: .english), "100% left")
    }

    func testTheLongLabelSaysWhichNumberItIs() {
        XCTAssertEqual(UsageSnapshotPresentation.valueLabel(35.5, mode: .used, language: .english), "35.5% used")
        XCTAssertEqual(UsageSnapshotPresentation.valueLabel(35.5, mode: .remaining, language: .english), "64.5% left")
        XCTAssertEqual(UsageSnapshotPresentation.valueLabel(81.9, mode: .remaining, language: .english), "18.1% left",
                       "one decimal place, without the noise of subtracting in binary")
        XCTAssertEqual(UsageSnapshotPresentation.valueLabel(12, mode: .remaining, language: .english), "88% left")
        XCTAssertEqual(UsageSnapshotPresentation.valueLabel(12, mode: .remaining, language: .simplifiedChinese),
                       "剩余 88%")
        XCTAssertEqual(UsageSnapshotPresentation.valueLabel(12, mode: .used, language: .simplifiedChinese),
                       "已使用 12%")
    }

    func testAWindowsSummaryFollowsTheChoiceAndItsOtherPartsDoNot() throws {
        let weekly = try window(.secondary, 12, minutes: 10_080, resetsIn: 3 * 86_400 + 4 * 3_600 + 59)
        let current = try snapshot([weekly])
        XCTAssertEqual(
            UsageSnapshotPresentation.windowSummary(weekly, snapshot: current, at: now, mode: .remaining,
                                                    language: .english),
            "Weekly window · 88% left · resets in 3d 4h")
        XCTAssertEqual(
            UsageSnapshotPresentation.windowSummary(weekly, snapshot: current, at: now, language: .english),
            "Weekly window · 12% used · resets in 3d 4h", "used unless asked otherwise")
        // A window that has reset since shows no number in either mode.
        let expired = try window(.primary, 88, resetsIn: 0)
        XCTAssertEqual(
            UsageSnapshotPresentation.windowSummary(expired, snapshot: try snapshot([expired]), at: now,
                                                    mode: .remaining, language: .english),
            "5-hour window · Awaiting fresh data")
    }

    func testTheBarInSettingsIsAsFullAsTheNumberSays() {
        XCTAssertEqual(UsageValueMode.used.fraction(used: 35.5), 35.5)
        XCTAssertEqual(UsageValueMode.remaining.fraction(used: 35.5), 64.5)
        XCTAssertEqual(UsageValueMode.remaining.fraction(used: 140), 0)
        XCTAssertEqual(UsageValueMode.remaining.fraction(used: -3), 100)
    }

    // MARK: - What does not change

    func testTheWarningComesAtTheSameMomentInEitherMode() throws {
        for used in [0, 49.9, 50, 79.9, 80, 99.6, 100] {
            let reading = try snapshot([try window(.primary, used)])
            for threshold in UsagePreferences.allowedThresholds {
                let asUsed = UsageStripPresentation.segments(reading, at: now, threshold: threshold, mode: .used)
                let asLeft = UsageStripPresentation.segments(reading, at: now, threshold: threshold, mode: .remaining)
                XCTAssertEqual(asUsed.map(\.level), asLeft.map(\.level), "\(used) at \(threshold)")
                XCTAssertEqual(asUsed.map(\.label), asLeft.map(\.label))
                XCTAssertEqual(asUsed.map(\.reset), asLeft.map(\.reset))
            }
        }
        let tight = try snapshot([try window(.primary, 85)])
        XCTAssertEqual(UsageStripPresentation.segments(tight, at: now, threshold: 80, mode: .remaining),
                       [.init(label: "5h", percent: "15%", level: .high, reset: "1h0m")])
    }

    func testAReadingThatIsNotCurrentShowsNoNumberInEitherMode() throws {
        let expired = try snapshot([try window(.primary, 88, resetsIn: 0)])
        XCTAssertEqual(UsageStripPresentation.segments(expired, at: now, threshold: 80, mode: .remaining),
                       [.init(label: "5h", percent: nil, level: .normal, reset: nil)])
    }

    // MARK: - The collapsed island and the menu bar

    func testTheCollapsedIslandPicksTheSameWindowAndShowsWhatIsLeftOfIt() throws {
        let codex = try reading(.codex, [try window(.primary, 61), try window(.secondary, 43, minutes: 10_080)])
        let claude = try reading(.claudeCode, [try window(.primary, 3), try window(.secondary, 14, minutes: 10_080)])
        func shown(_ mode: UsageValueMode, active: String? = nil) -> IslandBarUsage? {
            IslandBarUsage.shown(isOn: true, state: .running, readings: [codex, claude], threshold: 80,
                                 activeSource: active, mode: mode)
        }
        let used = try XCTUnwrap(shown(.used))
        let left = try XCTUnwrap(shown(.remaining))
        XCTAssertEqual([used.source, used.label, used.percent], ["codex", "5h", "61%"])
        XCTAssertEqual([left.source, left.label, left.percent], ["codex", "5h", "39%"],
                       "the fullest window, not the one with the largest number left")
        XCTAssertEqual(left.level, used.level)
        XCTAssertFalse(used.showsRemaining)
        XCTAssertTrue(left.showsRemaining)
        XCTAssertEqual(used.accessibilityLabel, "Codex 5h 61%")
        XCTAssertEqual(left.accessibilityLabel, "Codex 5h 39% left")
        XCTAssertEqual(shown(.remaining, active: "claude-code")?.percent, "86%")
        XCTAssertEqual(shown(.remaining, active: "claude-code")?.label, "7d")
    }

    func testTheMenuBarShowsWhatIsLeftOfEachWindow() throws {
        let codex = try reading(.codex, [try window(.primary, 61), try window(.secondary, 85, minutes: 10_080)])
        let item = try XCTUnwrap(MenuBarUsage.items(isOn: true, readings: [codex], threshold: 80,
                                                    mode: .remaining).first)
        XCTAssertEqual(item.quotas.map(\.percent), ["39%", "15%"])
        XCTAssertEqual(item.quotas.map(\.level), [.normal, .high])
        XCTAssertEqual(item.summary, "5h 39% left, 7d 15% left")
        let used = try XCTUnwrap(MenuBarUsage.items(isOn: true, readings: [codex], threshold: 80).first)
        XCTAssertEqual(used.summary, "5h 61%, 7d 85%")
        XCTAssertNotEqual(item, used, "changing the choice redraws the item")

        guard case .item(let row) = MenuBarUsageSettings.rowState(source: "codex", isEnabled: true,
                                                                  readings: [codex], threshold: 80,
                                                                  mode: .remaining) else {
            return XCTFail("the preview in Settings has an item")
        }
        XCTAssertEqual(row, item, "Settings previews what the menu bar shows")
    }

    // MARK: - Alerts

    func testAnAlertStillSaysHowMuchIsUsed() throws {
        // The threshold is a used percent, so the alert names that number
        // whatever the island shows: it has no mode to follow.
        let suite = UserDefaults.standard
        let before = suite.string(forKey: UsageValueMode.preferenceKey)
        suite.set(UsageValueMode.remaining.rawValue, forKey: UsageValueMode.preferenceKey)
        defer {
            if let before { suite.set(before, forKey: UsageValueMode.preferenceKey) }
            else { suite.removeObject(forKey: UsageValueMode.preferenceKey) }
        }
        let alert = UsageAlertPolicy.Alert(kind: .approachingLimit, window: try window(.primary, 80),
                                           observedAt: now, threshold: 80)
        XCTAssertEqual(UsageNotificationPresentation.body(for: alert, language: .english),
                       "5-hour window · 80% used. Open Usage & Limits for details.")
    }
}
