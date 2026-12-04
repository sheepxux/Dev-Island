import AppKit
import SwiftUI
import XCTest
import IslandCore
@testable import IslandAppLib

/// Display › Show Usage on the Collapsed Island (contract v7.2.104).
@MainActor
final class IslandBarUsageTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func plain(detailed: Bool) -> NotchMetrics.Layout {
        NotchMetrics.Layout(hasNotch: false, barHeight: 30, notchHeight: 0, menuBarHeight: 30,
                            notchWidth: NotchMetrics.defaultNotchWidth, topMargin: 0, isDetailed: detailed)
    }

    private func window(_ kind: AgentUsageWindow.Kind, _ used: Double, minutes: Int,
                        resetsIn: TimeInterval? = 3_600) throws -> AgentUsageWindow {
        try XCTUnwrap(AgentUsageWindow(kind: kind, usedPercent: used, durationMinutes: minutes,
                                       resetsAt: resetsIn.map { now.addingTimeInterval($0) }))
    }

    private func reading(_ provider: AgentUsageSnapshot.Provider, age: TimeInterval = 60,
                         _ windows: [AgentUsageWindow]) throws -> IslandBarUsage.Reading {
        let snapshot = try XCTUnwrap(AgentUsageSnapshot(provider: provider,
                                                        observedAt: now.addingTimeInterval(-age), windows: windows))
        return IslandBarUsage.Reading(source: provider.rawValue,
                                      name: provider == .codex ? "Codex" : "Claude Code",
                                      snapshot: snapshot, referenceDate: now)
    }

    private func claude(_ short: Double = 3, _ long: Double = 14, age: TimeInterval = 60) throws -> IslandBarUsage.Reading {
        try reading(.claudeCode, age: age, [window(.primary, short, minutes: 300),
                                            window(.secondary, long, minutes: 10_080)])
    }

    private func shown(_ readings: [IslandBarUsage.Reading], state: BarState = .running,
                       isOn: Bool = true, showsIdentity: Bool = false, threshold: Int = 80,
                       active: String? = nil) -> IslandBarUsage? {
        IslandBarUsage.shown(isOn: isOn, state: state, showsIdentity: showsIdentity,
                             readings: readings, threshold: threshold, activeSource: active)
    }

    // MARK: - What is shown

    func testItIsOffUntilTurnedOn() throws {
        XCTAssertFalse(IslandBarUsage.defaultValue)
        XCTAssertEqual(IslandBarUsage.preferenceKey, "island.appearance.barUsage")
        XCTAssertNil(shown([try claude()], isOn: false))
        XCTAssertNotNil(shown([try claude()]))
    }

    func testTheOwnersReadingReadsAsItDidOnTheCapture() throws {
        let usage = try XCTUnwrap(shown([try claude(3, 14)]))
        XCTAssertEqual(usage, IslandBarUsage(source: "claude-code", name: "Claude Code", label: "7d",
                                             percent: "14%", level: .normal, isFresh: true))
        XCTAssertEqual(usage.accessibilityLabel, "Claude Code 7d 14%")
    }

    func testTheWindowNearestItsLimitIsShownAcrossProviders() throws {
        let codex = try reading(.codex, [window(.primary, 61, minutes: 300), window(.secondary, 43, minutes: 10_080)])
        let usage = try XCTUnwrap(shown([codex, try claude(3, 14)]))
        XCTAssertEqual(usage.source, "codex")
        XCTAssertEqual(usage.label, "5h")
        XCTAssertEqual(usage.percent, "61%")
    }

    func testTheAgentTheIslandReportsOnHasItsOwnUsage() throws {
        let codex = try reading(.codex, [window(.primary, 61, minutes: 300), window(.secondary, 43, minutes: 10_080)])
        let readings = [codex, try claude(3, 14)]
        let usage = try XCTUnwrap(shown(readings, active: "claude-code"))
        XCTAssertEqual(usage.source, "claude-code")
        XCTAssertEqual(usage.label, "7d", "its fullest window")
        XCTAssertEqual(shown(readings, active: "codex")?.percent, "61%")
        // An Agent whose usage is not on, or none at all: the fullest there is.
        XCTAssertEqual(shown(readings, active: "cursor")?.source, "codex")
        XCTAssertEqual(shown(readings, active: nil)?.source, "codex")
        XCTAssertEqual(shown([codex], active: "claude-code")?.source, "codex")
    }

    func testAWindowAtTheAlertThresholdComesBeforeTheAgentInFront() throws {
        let codex = try reading(.codex, [window(.primary, 12, minutes: 300), window(.secondary, 86, minutes: 10_080)])
        let usage = try XCTUnwrap(shown([codex, try claude(3, 14)], active: "claude-code"))
        XCTAssertEqual(usage.source, "codex")
        XCTAssertEqual(usage.percent, "86%")
        XCTAssertEqual(usage.level, .high)
        // Two past it: the fuller one.
        let both = try XCTUnwrap(shown([codex, try claude(95, 14)], active: "codex"))
        XCTAssertEqual(both.source, "claude-code")
        XCTAssertEqual(both.percent, "95%")
        // Below the threshold the Agent in front keeps the slot.
        XCTAssertEqual(shown([codex, try claude(3, 14)], threshold: 90, active: "claude-code")?.source, "claude-code")
    }

    func testOfTwoEquallyFullWindowsTheFirstStays() throws {
        let codex = try reading(.codex, [window(.primary, 20, minutes: 300), window(.secondary, 20, minutes: 10_080)])
        let usage = try XCTUnwrap(shown([codex, try claude(20, 20)]))
        XCTAssertEqual(usage.source, "codex")
        XCTAssertEqual(usage.label, "5h")
    }

    func testARequestComesFirst() throws {
        XCTAssertNil(shown([try claude()], state: .waiting))
        XCTAssertNil(shown([try claude()], state: .running, showsIdentity: true))
        for state in [BarState.idle, .running, .completed, .failed] {
            XCTAssertNotNil(shown([try claude()], state: state), "\(state)")
        }
    }

    func testAWindowThatHasResetIsLeftOut() throws {
        let passed = try reading(.claudeCode, [window(.primary, 90, minutes: 300, resetsIn: -60),
                                               window(.secondary, 14, minutes: 10_080)])
        XCTAssertEqual(shown([passed])?.label, "7d", "the 5h reading is from before its reset")
        let allPassed = try reading(.claudeCode, [window(.primary, 90, minutes: 300, resetsIn: -60)])
        XCTAssertNil(shown([allPassed]), "nothing current: the island is what it was")
        let future = try reading(.claudeCode, age: -120, [window(.primary, 90, minutes: 300)])
        XCTAssertNil(shown([future]))
        XCTAssertNil(shown([]))
        XCTAssertNil(shown([IslandBarUsage.Reading(source: "codex", name: "Codex", snapshot: nil, referenceDate: now)]))
    }

    func testAnOldReadingStaysAndIsDrawnQuiet() throws {
        let usage = try XCTUnwrap(shown([try claude(3, 92, age: 16 * 60)]))
        XCTAssertFalse(usage.isFresh)
        XCTAssertEqual(usage.percent, "92%")
        XCTAssertEqual(BarUsageToken.percentColor(usage), Palette.textPrimary.opacity(BarUsageToken.quietOpacity))
    }

    func testThePercentIsWhiteAndRedFromTheAlertThreshold() throws {
        let below = try XCTUnwrap(shown([try claude(3, 79)]))
        XCTAssertEqual(below.level, .normal)
        XCTAssertEqual(BarUsageToken.percentColor(below), Palette.textPrimary)
        let at = try XCTUnwrap(shown([try claude(3, 80)]))
        XCTAssertEqual(at.level, .high)
        XCTAssertEqual(BarUsageToken.percentColor(at), Palette.stateFailed)
        XCTAssertEqual(try XCTUnwrap(shown([try claude(3, 60)], threshold: 50)).level, .high)
    }

    // MARK: - The bar

    func testTheIslandIsSizedAroundTheToken() throws {
        let usage = try XCTUnwrap(shown([try claude()]))
        let leading = IslandBarMetrics.leadingWidth(showsIdentity: false, source: "claude-code", state: .running,
                                                    usage: usage)
        XCTAssertEqual(leading, ceil(BarUsageToken.width(usage)) + IslandBarMetrics.measurementSlack)
        XCTAssertGreaterThan(leading, IslandBarMetrics.leadingWidth(showsIdentity: false, source: "claude-code",
                                                                    state: .running))
        XCTAssertGreaterThan(IslandBarMetrics.leadingWidth(showsIdentity: false, source: nil, state: .idle,
                                                           usage: usage), 0,
                             "usage shows with nothing running")
        // The waiting Agent's name keeps the slot beside a notch.
        XCTAssertEqual(IslandBarMetrics.leadingWidth(showsIdentity: true, source: "codex", state: .waiting,
                                                     usage: usage),
                       IslandBarMetrics.leadingWidth(showsIdentity: true, source: "codex", state: .waiting))
        // No centre beside usage: the clean island keeps its width.
        let layout = plain(detailed: false)
        let width = IslandBarMetrics.width(leading: leading, trailing: IslandBarMetrics.trailingWidth(total: 1),
                                           for: layout)
        XCTAssertEqual(width, layout.totalWidth)
    }

    func testAnUnreadResultKeepsItsDotWhileUsageHasTheLightsPlace() {
        XCTAssertNil(NotchBarView.shownResultMark(.completed, state: .completed))
        XCTAssertEqual(NotchBarView.shownResultMark(.completed, state: .completed, usageLeads: true), .completed)
        XCTAssertEqual(NotchBarView.shownResultMark(.failed, state: .failed, usageLeads: true), .failed)
        XCTAssertNil(NotchBarView.shownResultMark(.failed, state: .waiting, usageLeads: true))
        XCTAssertNil(NotchBarView.shownResultMark(nil, state: .completed, usageLeads: true))
    }

    func testTheBarTheIslandAndSettingsAreWired() throws {
        let bar = try source("IslandAppLib/Views/NotchBar/NotchBarView.swift")
        XCTAssertTrue(bar.contains("guard !layout.hasNotch, !showsIdentity, shownUsage == nil, state != .idle"),
                      "no centred status beside usage")
        XCTAssertTrue(bar.contains("BarUsageToken(usage: shownUsage)"))
        let identity = try XCTUnwrap(bar.range(of: "BarAgentIdentity(source: source)\n"))
        let token = try XCTUnwrap(bar.range(of: "BarUsageToken(usage: shownUsage)"))
        let light = try XCTUnwrap(bar.range(of: "IslandLiveMark(state: state"))
        XCTAssertLessThan(identity.lowerBound, token.lowerBound)
        XCTAssertLessThan(token.lowerBound, light.lowerBound)

        let root = try source("IslandAppLib/Views/Island/IslandRootView.swift")
        XCTAssertTrue(root.contains("@AppStorage(IslandBarUsage.preferenceKey)"))
        XCTAssertTrue(root.contains("guard showsBarUsage, coordinator.tutorialDemo == nil else { return nil }"))
        XCTAssertTrue(root.contains("usage: barUsage(state: barState(presentation), source: barSource(for: presentation))"))

        let settings = try source("IslandAppLib/Views/Settings/SettingsView.swift")
        let picker = try XCTUnwrap(settings.range(of: "IslandBarLayoutPicker(selection: $barLayout)"))
        let toggle = try XCTUnwrap(settings.range(of: "title: \"Show Usage on the Collapsed Island\""))
        let appearance = try XCTUnwrap(settings.range(of: "Section(L10n.string(\"Appearance\", language: language))",
                                                      range: picker.upperBound..<settings.endIndex))
        XCTAssertLessThan(picker.lowerBound, toggle.lowerBound)
        XCTAssertLessThan(toggle.lowerBound, appearance.lowerBound)
        XCTAssertTrue(settings.contains("isOn: $showsBarUsage"))
    }

    func testTheSnapshotCarriesUsageToThePreview() throws {
        let usage = try XCTUnwrap(shown([try claude()]))
        var snapshot = IslandBarSnapshot.idle(layout: plain(detailed: false))
        XCTAssertNil(snapshot.usage)
        snapshot.usage = usage
        XCTAssertEqual(snapshot.bar(drawsBackdrop: true, liveIsAnimated: false).usage, usage)
    }

    /// Writes the islands when asked, for looking at; otherwise skipped.
    func testWriteThePictureWhenAsked() throws {
        guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_BAR_USAGE_BARS_PATH"], !path.isEmpty else {
            throw XCTSkip("Set DEV_ISLAND_BAR_USAGE_BARS_PATH.")
        }
        let previous = AgentBrand.resourceDirectoryOverride
        AgentBrand.resourceDirectoryOverride = root.appendingPathComponent("IslandApp/Resources")
        defer { AgentBrand.resourceDirectoryOverride = previous }

        struct Case { let layout: NotchMetrics.Layout; let state: BarState; let summary: TaskStatusSummary
                      let usage: IslandBarUsage?; let mark: ResultMark?; let status: String? }
        let codex = try reading(.codex, [window(.primary, 61, minutes: 300), window(.secondary, 43, minutes: 10_080)])
        let cases = [
            Case(layout: plain(detailed: false), state: .running, summary: .init(running: 1),
                 usage: shown([try claude()]), mark: nil, status: "Bash: npm run build"),
            Case(layout: plain(detailed: false), state: .idle, summary: .init(),
                 usage: shown([try claude()], state: .idle), mark: nil, status: nil),
            Case(layout: plain(detailed: false), state: .completed, summary: .init(completed: 2),
                 usage: shown([try claude()], state: .completed), mark: .completed, status: "Done"),
            Case(layout: plain(detailed: false), state: .running, summary: .init(running: 3),
                 usage: shown([codex, try claude()]), mark: nil, status: "Thinking"),
            Case(layout: plain(detailed: false), state: .running, summary: .init(running: 1),
                 usage: shown([try claude(3, 92)]), mark: nil, status: "Thinking"),
            Case(layout: plain(detailed: false), state: .running, summary: .init(running: 1),
                 usage: shown([try claude(3, 92, age: 16 * 60)]), mark: nil, status: "Thinking"),
            Case(layout: plain(detailed: false), state: .waiting, summary: .init(running: 1, waiting: 1),
                 usage: shown([try claude()], state: .waiting), mark: nil, status: "Bash: rm -rf build"),
            Case(layout: plain(detailed: true), state: .running, summary: .init(running: 4),
                 usage: shown([try claude()]), mark: nil, status: "Thinking"),
        ]
        let rows = VStack(spacing: 18) {
            ForEach(Array(cases.enumerated()), id: \.offset) { _, item in
                let attention = item.state == .waiting ? 1 : 0
                let status = item.usage == nil ? item.status : nil
                let width = IslandBarMetrics.width(
                    leading: IslandBarMetrics.leadingWidth(showsIdentity: false, source: "claude-code",
                                                           state: item.state, usage: item.usage),
                    center: IslandBarMetrics.centerWidth(status, maximum: IslandBarMetrics.maxCenterWidth(for: item.layout)),
                    trailing: IslandBarMetrics.trailingWidth(
                        total: item.summary.total, showsBell: NotchBarView.showsBell(state: item.state),
                        showsResultDot: NotchBarView.shownResultMark(item.mark, state: item.state,
                                                                     usageLeads: item.usage != nil) != nil,
                        waitingCapsuleCount: NotchBarView.waitingCapsuleCount(
                            state: item.state, attentionCount: attention,
                            waitingSessions: item.summary.waiting, layout: item.layout),
                        countLabel: NotchBarView.countLabel(total: item.summary.total, state: item.state,
                                                            layout: item.layout, language: .simplifiedChinese)),
                    for: item.layout)
                NotchBarView(state: item.state, summary: item.summary, attentionCount: attention,
                             source: "claude-code", layout: item.layout, drawsBackdrop: true, bandWidth: width,
                             liveIsAnimated: false, centerStatus: status, resultMark: item.mark, usage: item.usage)
            }
        }
        .padding(20)
        .frame(width: 400)
        .background(LinearGradient(colors: [Color(red: 0.82, green: 0.86, blue: 0.80), Color(red: 0.62, green: 0.74, blue: 0.86)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: LocalizedAppRoot(language: .simplifiedChinese) { rows })
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }

    // MARK: - Helpers

    private var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }
}
