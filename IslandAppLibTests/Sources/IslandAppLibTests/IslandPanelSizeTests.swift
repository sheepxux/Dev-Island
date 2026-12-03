import AppKit
import SwiftUI
import XCTest
@testable import IslandAppLib
import IslandCore

/// Display › Panel Size (contract v7.2.99): the open island's greatest
/// height and its width are the owner's to set. Left alone, the panel is
/// exactly what it was.
@MainActor
final class IslandPanelSizeTests: XCTestCase {
    private let plain = NotchMetrics.Layout(hasNotch: false, barHeight: 30, notchHeight: 0, menuBarHeight: 30,
                                            notchWidth: NotchMetrics.fallbackWidth, topMargin: 0)
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() {
        super.setUp()
        suite = "IslandPanelSizeTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    private var everySize: [IslandPanelSize] {
        stride(from: IslandPanelSize.heightRange.lowerBound, through: IslandPanelSize.heightRange.upperBound,
               by: IslandPanelSize.step).flatMap { height in
            stride(from: IslandPanelSize.widthRange.lowerBound, through: IslandPanelSize.widthRange.upperBound,
                   by: IslandPanelSize.step).map { IslandPanelSize(maxHeight: height, maxWidth: $0) }
        }
    }

    // MARK: - Untouched, nothing changes

    func testUnsetThePanelIsWhatItWas() {
        let size = IslandPanelSize.stored(in: defaults)
        XCTAssertEqual(size, .standard)
        XCTAssertEqual(size.maxHeight, 560)
        XCTAssertEqual(size.maxWidth, 640)
        XCTAssertEqual(size.panelWidth(for: plain), NotchMetrics.panelWidth(for: plain))
        XCTAssertEqual(size.panelWidth(for: plain), 648, "Vibe Island's panel at its \"640\"")
        XCTAssertEqual(size.listMaxHeight, NotchMetrics.panelTaskListMaxHeight)
        XCTAssertEqual(size.panelHeight(forContentHeight: 10_000), NotchMetrics.panelMaxHeight)
        XCTAssertEqual(size.panelHeight(forContentHeight: 0), NotchMetrics.panelMinHeight)
        XCTAssertEqual(size.panelHeight(forContentHeight: 300), 300)
        // The island's window is the size it has always been.
        XCTAssertEqual(size.containerSize.width, NotchMetrics.panelMaxWidth + 2 * NotchMetrics.shadowPadding)
        XCTAssertEqual(size.containerSize.height, NotchMetrics.panelMaxHeight + NotchMetrics.shadowPadding)
    }

    // MARK: - What is stored

    func testAStoredSizeIsRead() {
        defaults.set(700.0, forKey: IslandPanelSize.maxHeightKey)
        defaults.set(480.0, forKey: IslandPanelSize.maxWidthKey)
        let size = IslandPanelSize.stored(in: defaults)
        XCTAssertEqual(size.maxHeight, 700)
        XCTAssertEqual(size.maxWidth, 480)
        XCTAssertEqual(size.panelWidth(for: plain), 488)
        XCTAssertEqual(size.listMaxHeight, 700 - 72)
        XCTAssertEqual(size.panelHeight(forContentHeight: 10_000), 700)
    }

    func testWhatIsStoredIsKeptInRangeAndOnAStep() {
        XCTAssertEqual(IslandPanelSize(maxHeight: 0, maxWidth: 0).maxHeight, 400)
        XCTAssertEqual(IslandPanelSize(maxHeight: 0, maxWidth: 0).maxWidth, 440)
        XCTAssertEqual(IslandPanelSize(maxHeight: 5_000, maxWidth: 5_000).maxHeight, 800)
        XCTAssertEqual(IslandPanelSize(maxHeight: 5_000, maxWidth: 5_000).maxWidth, 800)
        XCTAssertEqual(IslandPanelSize(maxHeight: 571, maxWidth: 649).maxHeight, 580)
        XCTAssertEqual(IslandPanelSize(maxHeight: 571, maxWidth: 649).maxWidth, 640)
        XCTAssertEqual(IslandPanelSize(maxHeight: .nan, maxWidth: .infinity), .standard)
        // Something that is not a number at all.
        defaults.set("tall", forKey: IslandPanelSize.maxHeightKey)
        XCTAssertEqual(IslandPanelSize.stored(in: defaults).maxHeight, 560)
    }

    // MARK: - Every size the sliders can reach

    func testTheListAndItsChromeAlwaysFitThePanel() {
        // `PanelGeometryTests.chromeBudget`: header, the gap above the list
        // and the padding below it.
        let chrome: CGFloat = 40 + 8 + 10
        for size in everySize {
            XCTAssertGreaterThanOrEqual(size.maxHeight, size.listMaxHeight + chrome, "\(size)")
            // A request card keeps a reading area even with the fixed line
            // taking its share of the shortest panel.
            XCTAssertGreaterThan(size.listMaxHeight - IslandPanelFooterMetrics.height,
                                 ActionRequestReadingMetrics.minimumHeight + 100, "\(size)")
        }
    }

    func testTheWindowHoldsThePanelAndItsShadowAtTheFarEndOfTheSpring() {
        typealias Surface = IslandMorphSurface<EmptyView, EmptyView>
        let overshoot = (stride(from: 0.0, through: 1.5, by: 1.0 / 240)
            .map { Motion.islandMorphSpring.value(target: 1.0, initialVelocity: 0.0, time: $0) }
            .max() ?? 1) - 1
        XCTAssertGreaterThan(overshoot, 0.02)
        for size in everySize {
            let below = overshoot * Double(size.maxHeight - 28)
                + Double(Surface.shadowRadius + Surface.shadowOffset)
            let beside = overshoot * Double(size.widestPanel - NotchMetrics.defaultNotchWidth) / 2
                + Double(Surface.shadowRadius)
            XCTAssertLessThan(below, Double(size.roomBelow), "\(size)")
            XCTAssertLessThan(beside, Double(NotchMetrics.shadowPadding), "\(size)")
            XCTAssertEqual(size.containerSize.height, size.maxHeight + size.roomBelow)
            XCTAssertGreaterThanOrEqual(size.containerSize.width,
                                        size.panelWidth(for: plain) + 2 * NotchMetrics.shadowPadding)
            // The shoulders lie outside the panel's rectangle.
            XCTAssertLessThan(NotchMetrics.panelShoulderRadius, NotchMetrics.shadowPadding)
        }
    }

    func testBesideAHardwareNotchThePanelKeepsItsOwnWidth() {
        // No notched Mac was there to measure, so the setting leaves that
        // panel alone; the window still has room for it.
        for size in everySize {
            for notch in [185, 200, 220] as [CGFloat] {
                let layout = NotchMetrics.Layout(hasNotch: true, barHeight: 32, notchHeight: 32,
                                                 menuBarHeight: 32, notchWidth: notch, topMargin: 0)
                XCTAssertEqual(size.panelWidth(for: layout), min(440, notch + 240), "\(size)")
                XCTAssertLessThanOrEqual(size.panelWidth(for: layout), size.widestPanel)
            }
        }
    }

    func testTheBarNeverGrowsWiderThanThePanel() {
        let narrow = IslandPanelSize(maxHeight: 560, maxWidth: 440)
        let width = IslandBarMetrics.width(leading: 400, center: 300, trailing: 400, for: plain, panelSize: narrow)
        XCTAssertEqual(width, narrow.panelWidth(for: plain))
        XCTAssertEqual(IslandBarMetrics.width(leading: 400, center: 300, trailing: 400, for: plain),
                       NotchMetrics.panelWidth(for: plain))
    }

    // MARK: - A display too short for the setting

    func testThePanelStaysOnAShortScreen() {
        let tall = IslandPanelSize(maxHeight: 800, maxWidth: 640)
        XCTAssertEqual(tall.fitted(toAvailableHeight: 1_019), tall, "this Mac: 1080 less the menu bar")
        XCTAssertEqual(tall.fitted(toAvailableHeight: 739).maxHeight, 720)
        XCTAssertEqual(tall.fitted(toAvailableHeight: 739).maxWidth, 640)
        XCTAssertEqual(tall.fitted(toAvailableHeight: 100).maxHeight, 400, "never under the shortest setting")
        XCTAssertEqual(IslandPanelSize.standard.fitted(toAvailableHeight: 739), .standard)
    }

    // MARK: - The panel really is that size

    func testThePanelIsDrawnAtTheWidthAndUnderTheHeightItIsGiven() throws {
        for size in [IslandPanelSize(maxHeight: 400, maxWidth: 440), .standard,
                     IslandPanelSize(maxHeight: 800, maxWidth: 800)] {
            let measured = try measure(size, sessions: 30)
            XCTAssertEqual(measured.width, size.panelWidth(for: plain), accuracy: 0.5, "\(size)")
            // Thirty sessions never fit: the list stops at its share and
            // scrolls, so the panel ends exactly at the setting or under it.
            XCTAssertLessThanOrEqual(measured.height, size.maxHeight + 0.5, "\(size)")
            XCTAssertGreaterThan(measured.height, size.maxHeight - 72, "\(size): the list uses its share")
        }
        // A short list is as tall as it needs, whatever the ceiling.
        let few = try measure(IslandPanelSize(maxHeight: 800, maxWidth: 640), sessions: 2)
        XCTAssertEqual(few.height, try measure(.standard, sessions: 2).height, accuracy: 0.5)
    }

    // MARK: - Wiring

    func testTheIslandIsBuiltFromTheStoredSize() throws {
        let window = try source("IslandAppLib/Windows/IslandWindow.swift")
        XCTAssertFalse(window.contains("NotchMetrics.panelMaxHeight"), "the window is sized from the setting")
        XCTAssertFalse(window.contains("NotchMetrics.panelMaxWidth"))
        XCTAssertTrue(window.contains("panelSize: panelSize"), "the root view is told the size")
        XCTAssertTrue(window.contains("self?.applyPanelSize()"), "a change takes effect at once")
        let root = try source("IslandAppLib/Views/Island/IslandRootView.swift")
        XCTAssertFalse(root.contains("NotchMetrics.panelHeight(forContentHeight"))
        XCTAssertFalse(root.contains("NotchMetrics.panelWidth(for"))
        XCTAssertTrue(root.contains(".environment(\\.islandPanelSize, panelSize)"))
        let panel = try source("IslandAppLib/Views/NotchPanel/NotchPanelView.swift")
        XCTAssertFalse(panel.contains("NotchMetrics.panelTaskListMaxHeight"))
        XCTAssertFalse(panel.contains("NotchMetrics.panelWidth(for"))
    }

    func testTheIslandsWindowFollowsTheSettingAtOnce() throws {
        let standard = UserDefaults.standard
        let keys = [IslandPanelSize.maxHeightKey, IslandPanelSize.maxWidthKey]
        let before = keys.map { standard.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, before) {
                if let value { standard.set(value, forKey: key) } else { standard.removeObject(forKey: key) }
            }
        }
        keys.forEach { standard.removeObject(forKey: $0) }
        let screen = try XCTUnwrap(NSScreen.main, "needs a display")

        // Never ordered in: nothing appears on the screen.
        let window = IslandWindow()
        defer { window.close() }
        XCTAssertEqual(window.frame.size, IslandPanelSize.standard.containerSize)
        let top = window.frame.maxY
        let middle = window.frame.midX

        standard.set(700.0, forKey: IslandPanelSize.maxHeightKey)
        standard.set(800.0, forKey: IslandPanelSize.maxWidthKey)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let asked = IslandPanelSize(maxHeight: 700, maxWidth: 800)
        let fitted = asked.fitted(toAvailableHeight: screen.frame.height - window.layout.topMargin - 24)
        XCTAssertEqual(window.frame.size, fitted.containerSize)
        XCTAssertEqual(window.frame.size.width, 808 + 2 * NotchMetrics.shadowPadding)
        XCTAssertEqual(window.frame.maxY, top, "it stays under the menu bar")
        XCTAssertEqual(window.frame.midX, middle, accuracy: 0.5, "and centred")

        keys.forEach { standard.removeObject(forKey: $0) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(window.frame.size, IslandPanelSize.standard.containerSize, "and goes back")
    }

    /// Opt-in: the Display pane with the Panel Size rows, written to
    /// `DEV_ISLAND_PANEL_SIZE_PANE_PATH`; and the shortest, narrowest panel
    /// with a full list, written to `DEV_ISLAND_PANEL_SIZE_PANEL_PATH`.
    func testWriteThePicturesWhenAsked() throws {
        let environment = ProcessInfo.processInfo.environment
        let pane = environment["DEV_ISLAND_PANEL_SIZE_PANE_PATH"] ?? ""
        let panel = environment["DEV_ISLAND_PANEL_SIZE_PANEL_PATH"] ?? ""
        guard !pane.isEmpty || !panel.isEmpty else {
            throw XCTSkip("Set DEV_ISLAND_PANEL_SIZE_PANE_PATH or DEV_ISLAND_PANEL_SIZE_PANEL_PATH.")
        }
        if !pane.isEmpty {
            let size = NSSize(width: 720, height: 1_060)
            defaults.set(700.0, forKey: IslandPanelSize.maxHeightKey)
            let host = NSHostingView(rootView: LocalizedAppRoot(language: .simplifiedChinese) {
                SettingsView(previewStore: TaskStore.presentationFixture(), initialPane: .display)
                    .frame(width: size.width, height: size.height)
                    .defaultAppStorage(defaults)
            })
            try write(host, size: size, to: pane, titled: true)
        }
        if !panel.isEmpty {
            let small = IslandPanelSize(maxHeight: 400, maxWidth: 440)
            let size = NSSize(width: small.panelWidth(for: plain), height: small.maxHeight)
            let host = NSHostingView(rootView: LocalizedAppRoot(language: .simplifiedChinese) {
                ZStack(alignment: .top) {
                    Color.black
                    self.panelView(sessions: 30).environment(\.islandPanelSize, small)
                }
            })
            try write(host, size: size, to: panel, titled: false)
        }
    }

    // MARK: - Helpers

    private func panelView(sessions: Int) -> some View {
        let now = Date.now
        let tasks = TaskPresentationPolicy.ordered((0..<sessions).map { index in
            AgentTask(id: "panel-size-\(index)", source: "claude-code", title: "project-\(index)",
                      status: index == 0 ? .running : .completed,
                      createdAt: now.addingTimeInterval(-600), updatedAt: now.addingTimeInterval(-Double(index)),
                      taskURL: "https://devisland.app/test/\(index)")
        })
        let presentation = IslandPresentationSnapshot(tasks: tasks, pendingActionRequests: [], now: now)
        return NotchPanelView(
            tasks: tasks, manusConnectionStatus: .disconnected, localAgentStatus: .listening,
            apiKeyStatus: .notConfigured, layout: plain, highlightedTask: nil, pendingActionRequests: [],
            onTaskTap: { _ in }, onSettingsTap: {}, onConnectTap: {}, drawsBackdrop: false,
            presentationState: presentation.state, presentationSummary: presentation.summary,
            presentationFamilies: presentation.families, isLive: false)
    }

    private func measure(_ size: IslandPanelSize, sessions: Int) throws -> CGSize {
        final class Measured { var size: CGSize = .zero }
        let measured = Measured()
        let host = NSHostingView(rootView: LocalizedAppRoot(language: .english) {
            self.panelView(sessions: sessions)
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { measured.size = proxy.size }
                            .onChange(of: proxy.size) { _, new in measured.size = new }
                    }
                }
                .environment(\.islandPanelSize, size)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        })
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 900)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()
        window.contentView = nil
        window.close()
        return measured.size
    }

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
