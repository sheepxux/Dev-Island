import AppKit
import SwiftUI
import XCTest
@testable import IslandAppLib
@testable import IslandCore

/// Display › Layout (contract v7.2.101): Clean keeps the 194 pt island,
/// Detailed is the 328 pt one with the longer centre line and the waiting
/// capsule.
@MainActor
final class IslandBarLayoutStyleTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() async throws {
        suite = "IslandBarLayoutStyleTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
    }

    private func plain(detailed: Bool) -> NotchMetrics.Layout {
        NotchMetrics.Layout(hasNotch: false, barHeight: 30, notchHeight: 0, menuBarHeight: 30,
                            notchWidth: NotchMetrics.defaultNotchWidth, topMargin: 0, isDetailed: detailed)
    }

    private func notched(detailed: Bool) -> NotchMetrics.Layout {
        NotchMetrics.Layout(hasNotch: true, barHeight: 32, notchHeight: 32, menuBarHeight: 32,
                            notchWidth: NotchMetrics.defaultNotchWidth, topMargin: 0, isDetailed: detailed)
    }

    func testTheIslandIsCleanUntilDetailedIsChosen() {
        XCTAssertEqual(IslandBarLayoutStyle.stored(in: defaults), .clean)
        defaults.set("detailed", forKey: IslandBarLayoutStyle.preferenceKey)
        XCTAssertEqual(IslandBarLayoutStyle.stored(in: defaults), .detailed)
        defaults.set("something else", forKey: IslandBarLayoutStyle.preferenceKey)
        XCTAssertEqual(IslandBarLayoutStyle.stored(in: defaults), .clean)
    }

    func testDetailedIsVibeIslandsMeasuredWidthAndCleanIsUnchanged() {
        XCTAssertEqual(plain(detailed: false).totalWidth, 194)
        XCTAssertEqual(plain(detailed: true).totalWidth, 328)
        XCTAssertEqual(IslandBarMetrics.maxCenterWidth(for: plain(detailed: false)), 86)
        XCTAssertEqual(IslandBarMetrics.maxCenterWidth(for: plain(detailed: true)), 168)
        XCTAssertEqual(plain(detailed: true).barHeight, plain(detailed: false).barHeight)
    }

    func testHoveringKeepsTheLayout() {
        let hovered = plain(detailed: true).hovered()
        XCTAssertTrue(hovered.showsDetail)
        XCTAssertEqual(hovered.totalWidth, 328 + NotchMetrics.hoverWidthBoostCapsule)
        XCTAssertFalse(plain(detailed: false).hovered().showsDetail)
    }

    func testBesideANotchTheSettingChangesNothing() {
        let off = notched(detailed: false), on = notched(detailed: true)
        XCTAssertFalse(on.showsDetail)
        XCTAssertEqual(on.totalWidth, off.totalWidth)
        XCTAssertEqual(on.hovered().totalWidth, off.hovered().totalWidth)
        XCTAssertEqual(IslandBarMetrics.maxCenterWidth(for: on), IslandBarMetrics.maxCenterWidth)
        XCTAssertNil(NotchBarView.waitingCapsuleCount(state: .waiting, attentionCount: 2, waitingSessions: 2, layout: on))
    }

    func testTheCapsuleSaysHowManyWaitAndOnlyInTheDetailedLayout() {
        let detailed = plain(detailed: true)
        XCTAssertNil(NotchBarView.waitingCapsuleCount(state: .waiting, attentionCount: 2, waitingSessions: 1,
                                                      layout: plain(detailed: false)), "Clean keeps its bell")
        XCTAssertNil(NotchBarView.waitingCapsuleCount(state: .running, attentionCount: 0, waitingSessions: 0,
                                                      layout: detailed), "nothing waits")
        XCTAssertEqual(NotchBarView.waitingCapsuleCount(state: .waiting, attentionCount: 2, waitingSessions: 1,
                                                        layout: detailed), 2, "the pending requests")
        XCTAssertEqual(NotchBarView.waitingCapsuleCount(state: .waiting, attentionCount: 0, waitingSessions: 3,
                                                        layout: detailed), 3, "else the waiting sessions")
        XCTAssertEqual(NotchBarView.waitingCapsuleCount(state: .waiting, attentionCount: 0, waitingSessions: 0,
                                                        layout: detailed), 1, "never 0 beside the bell")
    }

    func testTheDetailedIslandSaysWhatItCounts() {
        let detailed = plain(detailed: true)
        XCTAssertEqual(NotchBarView.countLabel(total: 4, state: .running, layout: detailed, language: .english), "sessions")
        XCTAssertEqual(NotchBarView.countLabel(total: 1, state: .running, layout: detailed, language: .english), "session")
        XCTAssertEqual(NotchBarView.countLabel(total: 4, state: .running, layout: detailed, language: .simplifiedChinese), "个会话")
        XCTAssertEqual(NotchBarView.countLabel(total: 2, state: .completed, layout: detailed, language: .english), "sessions")
        XCTAssertNil(NotchBarView.countLabel(total: 4, state: .waiting, layout: detailed, language: .english),
                     "the capsule has the room while something waits")
        XCTAssertNil(NotchBarView.countLabel(total: 0, state: .idle, layout: detailed, language: .english))
        XCTAssertNil(NotchBarView.countLabel(total: 4, state: .running, layout: plain(detailed: false), language: .english),
                     "Clean shows the count alone")
        XCTAssertNil(NotchBarView.countLabel(total: 4, state: .running, layout: notched(detailed: true), language: .english))
        XCTAssertGreaterThan(IslandBarMetrics.trailingWidth(total: 4, countLabel: "sessions"),
                             IslandBarMetrics.trailingWidth(total: 4))
    }

    func testTheCapsuleIsVibeIslandsSize() {
        XCTAssertEqual(BarAttentionCapsule.width(count: 1), 35, "35 pt with one digit, as measured")
        XCTAssertEqual(BarAttentionCapsule.height, 19)
        XCTAssertEqual(BarAttentionCapsule.spacing, 7)
        XCTAssertGreaterThan(BarAttentionCapsule.width(count: 12), BarAttentionCapsule.width(count: 1))
    }

    /// Vibe Island's detailed island was 328 pt in every capture, running
    /// and waiting: a long tool call, and the capsule with a one-digit
    /// count, must not stretch it.
    func testTheDetailedIslandKeepsOneWidthWhileItWorksAndWhileItWaits() {
        let layout = plain(detailed: true)
        let maximum = IslandBarMetrics.maxCenterWidth(for: layout)
        let call = "Bash: npm run build -- --verbose --watch --all"

        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            let label = NotchBarView.countLabel(total: 4, state: .running, layout: layout, language: language)
            XCTAssertNotNil(label)
            let running = IslandBarMetrics.width(
                leading: IslandBarMetrics.leadingWidth(showsIdentity: false, source: "codex", state: .running),
                center: IslandBarMetrics.centerWidth(call, reservesToolCallWidth: true, maximum: maximum),
                trailing: IslandBarMetrics.trailingWidth(total: 4, countLabel: label), for: layout)
            XCTAssertEqual(running, 328, "with the word after the count, in \(language)")
        }

        let waiting = IslandBarMetrics.width(
            leading: IslandBarMetrics.leadingWidth(showsIdentity: false, source: "codex", state: .waiting),
            center: IslandBarMetrics.centerWidth(call, reservesToolCallWidth: true, maximum: maximum),
            trailing: IslandBarMetrics.trailingWidth(total: 4, showsBell: true, waitingCapsuleCount: 1), for: layout)
        XCTAssertEqual(waiting, 328)

        let short = IslandBarMetrics.width(
            leading: IslandBarMetrics.leadingWidth(showsIdentity: false, source: "codex", state: .running),
            center: IslandBarMetrics.centerWidth("Thinking", maximum: maximum),
            trailing: IslandBarMetrics.trailingWidth(total: 4, countLabel: "sessions"), for: layout)
        XCTAssertEqual(short, 328, "a short status does not shrink it")
    }

    func testTheCleanIslandIsWhatItWas() {
        let layout = plain(detailed: false)
        let waiting = IslandBarMetrics.width(
            leading: IslandBarMetrics.leadingWidth(showsIdentity: false, source: "codex", state: .waiting),
            center: IslandBarMetrics.centerWidth("Bash: npm run build", reservesToolCallWidth: true,
                                                 maximum: IslandBarMetrics.maxCenterWidth(for: layout)),
            trailing: IslandBarMetrics.trailingWidth(
                total: 4, showsBell: true,
                waitingCapsuleCount: NotchBarView.waitingCapsuleCount(state: .waiting, attentionCount: 1,
                                                                      waitingSessions: 1, layout: layout)),
            for: layout)
        XCTAssertEqual(waiting, 194)
        XCTAssertEqual(IslandBarMetrics.trailingWidth(total: 4, showsBell: true),
                       IslandBarMetrics.trailingWidth(total: 4, showsBell: true, waitingCapsuleCount: nil))
    }

    /// The waiting bar is drawn with the capsule in the detailed layout
    /// and with the bell alone in the clean one: the same bar, drawn at
    /// the same size, differs only by the layout.
    func testTheWaitingBarIsDrawnWithTheCapsuleOnlyWhenDetailed() throws {
        func picture(_ layout: NotchMetrics.Layout) throws -> Data {
            let bar = NotchBarView(state: .waiting, summary: .init(running: 3, waiting: 1), attentionCount: 1,
                                   source: "codex", layout: layout, drawsBackdrop: true, bandWidth: 328,
                                   liveIsAnimated: false, centerStatus: "Bash: npm test")
                .environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: bar)
            host.frame = NSRect(x: 0, y: 0, width: 328, height: 30)
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            return try XCTUnwrap(bitmap.tiffRepresentation)
        }
        let clean = try picture(plain(detailed: false))
        XCTAssertEqual(clean, try picture(plain(detailed: false)), "the picture is repeatable")
        XCTAssertNotEqual(clean, try picture(plain(detailed: true)))
    }

    /// A real island window, never ordered in, follows the setting as soon
    /// as it is written.
    func testTheIslandsWindowFollowsTheSettingAtOnce() throws {
        let standard = UserDefaults.standard
        let before = standard.object(forKey: IslandBarLayoutStyle.preferenceKey)
        defer {
            if let before { standard.set(before, forKey: IslandBarLayoutStyle.preferenceKey) }
            else { standard.removeObject(forKey: IslandBarLayoutStyle.preferenceKey) }
        }
        standard.removeObject(forKey: IslandBarLayoutStyle.preferenceKey)
        _ = try XCTUnwrap(NSScreen.main, "needs a display")

        let window = IslandWindow()
        defer { window.close() }
        XCTAssertFalse(window.layout.isDetailed)
        let frame = window.frame

        standard.set(IslandBarLayoutStyle.detailed.rawValue, forKey: IslandBarLayoutStyle.preferenceKey)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(window.layout.isDetailed)
        if !window.layout.hasNotch { XCTAssertEqual(window.layout.totalWidth, 328) }
        XCTAssertEqual(window.frame, frame, "only the island inside the window changes")

        standard.removeObject(forKey: IslandBarLayoutStyle.preferenceKey)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertFalse(window.layout.isDetailed, "and goes back")
    }

    func testTheDisplayPaneOffersTheTwoLayoutsUnderThePreview() throws {
        let settings = try source("IslandAppLib/Views/Settings/SettingsView.swift")
        let preview = try XCTUnwrap(settings.range(of: "IslandLivePreview()"))
        let picker = try XCTUnwrap(settings.range(of: "IslandBarLayoutPicker(selection: $barLayout)"))
        let appearance = try XCTUnwrap(settings.range(of: "Section(L10n.string(\"Appearance\", language: language))",
                                                      range: preview.upperBound..<settings.endIndex))
        XCTAssertLessThan(preview.lowerBound, picker.lowerBound)
        XCTAssertLessThan(picker.lowerBound, appearance.lowerBound)
        XCTAssertEqual(IslandBarLayoutStyle.allCases, [.clean, .detailed])
        XCTAssertLessThan(IslandBarLayoutThumbnail.width(.clean), IslandBarLayoutThumbnail.width(.detailed))
    }

    /// Writes the Display pane and the two islands when asked, for looking
    /// at; otherwise skipped.
    func testWriteThePicturesWhenAsked() throws {
        let environment = ProcessInfo.processInfo.environment
        let pane = environment["DEV_ISLAND_BAR_LAYOUT_PANE_PATH"] ?? ""
        let bars = environment["DEV_ISLAND_BAR_LAYOUT_BARS_PATH"] ?? ""
        guard !pane.isEmpty || !bars.isEmpty else {
            throw XCTSkip("Set DEV_ISLAND_BAR_LAYOUT_PANE_PATH or DEV_ISLAND_BAR_LAYOUT_BARS_PATH.")
        }
        if !pane.isEmpty {
            let size = NSSize(width: 720, height: 620)
            defaults.set(IslandBarLayoutStyle.detailed.rawValue, forKey: IslandBarLayoutStyle.preferenceKey)
            let host = NSHostingView(rootView: LocalizedAppRoot(language: .simplifiedChinese) {
                SettingsView(previewStore: TaskStore.presentationFixture(), initialPane: .display)
                    .frame(width: size.width, height: size.height)
                    .defaultAppStorage(defaults)
            })
            try write(host, size: size, to: pane, titled: true)
        }
        if !bars.isEmpty {
            struct Case { let layout: NotchMetrics.Layout; let state: BarState; let summary: TaskStatusSummary
                          let attention: Int; let status: String; let tool: Bool }
            let cases = [
                Case(layout: plain(detailed: false), state: .running, summary: .init(running: 4), attention: 0,
                     status: "Bash: npm run build -- --verbose", tool: true),
                Case(layout: plain(detailed: true), state: .running, summary: .init(running: 4), attention: 0,
                     status: "Bash: npm run build -- --verbose", tool: true),
                Case(layout: plain(detailed: true), state: .running, summary: .init(running: 4), attention: 0,
                     status: "Thinking", tool: false),
                Case(layout: plain(detailed: false), state: .waiting, summary: .init(running: 3, waiting: 1), attention: 1,
                     status: "Bash: rm -rf build/cache/derived", tool: true),
                Case(layout: plain(detailed: true), state: .waiting, summary: .init(running: 3, waiting: 1), attention: 1,
                     status: "Bash: rm -rf build/cache/derived", tool: true),
                Case(layout: plain(detailed: true), state: .completed, summary: .init(completed: 2), attention: 0,
                     status: "Done", tool: false),
            ]
            let rows = VStack(spacing: 18) {
                ForEach(Array(cases.enumerated()), id: \.offset) { _, item in
                    let capsule = NotchBarView.waitingCapsuleCount(state: item.state, attentionCount: item.attention,
                                                                   waitingSessions: item.summary.waiting, layout: item.layout)
                    let width = IslandBarMetrics.width(
                        leading: IslandBarMetrics.leadingWidth(showsIdentity: false, source: "codex", state: item.state),
                        center: IslandBarMetrics.centerWidth(item.status, reservesToolCallWidth: item.tool,
                                                             maximum: IslandBarMetrics.maxCenterWidth(for: item.layout)),
                        trailing: IslandBarMetrics.trailingWidth(
                            total: item.summary.total, showsBell: NotchBarView.showsBell(state: item.state),
                            waitingCapsuleCount: capsule,
                            countLabel: NotchBarView.countLabel(total: item.summary.total, state: item.state,
                                                                layout: item.layout, language: .simplifiedChinese)),
                        for: item.layout)
                    NotchBarView(state: item.state, summary: item.summary, attentionCount: item.attention,
                                 source: "codex", layout: item.layout, drawsBackdrop: true, bandWidth: width,
                                 liveIsAnimated: false, centerStatus: item.status)
                }
            }
            .padding(20)
            .frame(width: 400)
            .background(LinearGradient(colors: [Color(red: 0.82, green: 0.86, blue: 0.80), Color(red: 0.62, green: 0.74, blue: 0.86)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
            .environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: LocalizedAppRoot(language: .simplifiedChinese) { rows })
            try write(host, size: host.fittingSize, to: bars, titled: false)
        }
    }

    // MARK: - Helpers

    private func write(_ host: NSView, size: NSSize, to path: String, titled: Bool) throws {
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: titled ? [.titled] : .borderless,
                              backing: .buffered, defer: false)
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

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }
}
