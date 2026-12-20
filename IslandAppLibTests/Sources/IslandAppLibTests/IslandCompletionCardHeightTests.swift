import AppKit
import SwiftUI
import XCTest
@testable import IslandAppLib
import IslandCore

/// Display › Panel Size › Completion card height (contract v7.2.109): how
/// tall the final reply under a finished session opens is the owner's to
/// set. Left alone, it is exactly what it was. How the reader is drawn at
/// each height is in `CodexCompletionRecapLayoutTests`.
@MainActor
final class IslandCompletionCardHeightTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() {
        super.setUp()
        suite = "IslandCompletionCardHeightTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    private let fullList = NotchMetrics.panelTaskListMaxHeight

    // MARK: - Untouched, nothing changes

    func testUnsetTheReaderIsWhatItWas() {
        XCTAssertEqual(IslandCompletionCardHeight.stored(in: defaults), 220)
        XCTAssertEqual(EnvironmentValues().islandCompletionCardHeight, 220)
        // The old rule was min(220, max(44, content)).
        for content in [0, 12, 44, 100, 219.5, 220, 221, 4_000] as [CGFloat] {
            XCTAssertEqual(
                IslandCompletionCardHeight.readerHeight(content: content, setting: 220, listHeight: fullList),
                min(220, max(44, content)), "content \(content)")
        }
    }

    func testTheDefaultPanelNeverLowersAnySetting() {
        for setting in stride(from: IslandCompletionCardHeight.range.lowerBound,
                              through: IslandCompletionCardHeight.range.upperBound,
                              by: IslandCompletionCardHeight.step) {
            XCTAssertEqual(IslandCompletionCardHeight.limit(setting: CGFloat(setting), listHeight: fullList),
                           CGFloat(setting))
        }
    }

    // MARK: - The setting

    func testAStoredHeightIsRead() {
        defaults.set(90.0, forKey: IslandCompletionCardHeight.key)
        XCTAssertEqual(IslandCompletionCardHeight.stored(in: defaults), 90,
                       "Vibe Island's own value can be set")
        defaults.set(300, forKey: IslandCompletionCardHeight.key)
        XCTAssertEqual(IslandCompletionCardHeight.stored(in: defaults), 300)
    }

    func testWhatIsStoredIsKeptInRangeAndOnAStep() {
        XCTAssertEqual(IslandCompletionCardHeight.sanitized(-5), 40)
        XCTAssertEqual(IslandCompletionCardHeight.sanitized(7), 40)
        XCTAssertEqual(IslandCompletionCardHeight.sanitized(93), 90)
        XCTAssertEqual(IslandCompletionCardHeight.sanitized(96), 100)
        XCTAssertEqual(IslandCompletionCardHeight.sanitized(9_999), 300)
        XCTAssertEqual(IslandCompletionCardHeight.sanitized(.nan), 220)
        XCTAssertEqual(IslandCompletionCardHeight.sanitized(.infinity), 220)
        defaults.set("tall", forKey: IslandCompletionCardHeight.key)
        XCTAssertEqual(IslandCompletionCardHeight.stored(in: defaults), 220)
        XCTAssertEqual(IslandCompletionCardHeight.sanitized(IslandCompletionCardHeight.defaultHeight),
                       IslandCompletionCardHeight.defaultHeight, "the default is itself a step")
        // The panel's own two sliders keep their step of 20.
        XCTAssertEqual(IslandPanelSize.sanitized(570, in: IslandPanelSize.heightRange,
                                                 fallback: IslandPanelSize.defaultMaxHeight), 580)
    }

    func testAShortReplyKeepsItsHeightAndALongOneStopsAtTheSetting() {
        for setting in [40, 90, 220, 300] as [CGFloat] {
            XCTAssertEqual(
                IslandCompletionCardHeight.readerHeight(content: 4_000, setting: setting, listHeight: fullList),
                setting)
            XCTAssertEqual(
                IslandCompletionCardHeight.readerHeight(content: 20, setting: setting, listHeight: fullList),
                min(setting, 44))
        }
        XCTAssertEqual(
            IslandCompletionCardHeight.readerHeight(content: 130, setting: 300, listHeight: fullList), 130)
    }

    // MARK: - In a low panel

    func testTheOpenReplyFitsTheListAtEveryPanelHeight() {
        let lowest = CGFloat(IslandCompletionCardHeight.range.lowerBound)
        for panelHeight in stride(from: IslandPanelSize.heightRange.lowerBound,
                                  through: IslandPanelSize.heightRange.upperBound, by: IslandPanelSize.step) {
            let list = IslandPanelSize(maxHeight: panelHeight, maxWidth: IslandPanelSize.defaultMaxWidth).listMaxHeight
            // The fixed line of Fading Glass takes up to 100 pt more.
            for listHeight in [list, list - 100] {
                for setting in [40, 90, 220, 300] as [CGFloat] {
                    let limit = IslandCompletionCardHeight.limit(setting: setting, listHeight: listHeight)
                    XCTAssertLessThanOrEqual(limit, setting)
                    XCTAssertGreaterThanOrEqual(limit, lowest)
                    if listHeight - 4 - IslandCompletionCardHeight.rest >= lowest {
                        XCTAssertLessThanOrEqual(limit + IslandCompletionCardHeight.rest, listHeight - 4,
                                                 "panel \(panelHeight), list \(listHeight), setting \(setting)")
                    }
                }
            }
        }
    }

    // MARK: - Where it is set and where it goes

    func testTheSliderIsInPanelSizeAndRestoreDefaultResetsIt() throws {
        let settings = try String(contentsOf: root.appendingPathComponent(
            "IslandAppLib/Views/Settings/SettingsView.swift"), encoding: .utf8)
        let section = try XCTUnwrap(settings.range(of: #"Section(L10n.string("Panel Size", language: language))"#))
        let next = try XCTUnwrap(settings.range(of: #"Section(L10n.string("Session Cards", language: language))"#))
        let body = String(settings[section.upperBound..<next.lowerBound])
        let width = try XCTUnwrap(body.range(of: #"title: "Maximum width""#))
        let row = try XCTUnwrap(body.range(of: #"title: "Completion card height""#))
        let restore = try XCTUnwrap(body.range(of: #""Restore Default Size""#))
        XCTAssertLessThan(width.lowerBound, row.lowerBound)
        XCTAssertLessThan(row.lowerBound, restore.lowerBound)
        XCTAssertTrue(body.contains("value: $completionCardHeight"))
        XCTAssertTrue(body.contains("range: IslandCompletionCardHeight.range"))
        XCTAssertTrue(body.contains("step: IslandCompletionCardHeight.step"))
        XCTAssertTrue(body.contains("completionCardHeight = IslandCompletionCardHeight.defaultHeight"))
        XCTAssertTrue(settings.contains(
            "IslandCompletionCardHeight.sanitized(completionCardHeight) == IslandCompletionCardHeight.defaultHeight"),
            "Restore Default Size shows when only this slider was moved")
    }

    func testTheIslandHandsTheStoredHeightToTheReader() throws {
        let rootView = try String(contentsOf: root.appendingPathComponent(
            "IslandAppLib/Views/Island/IslandRootView.swift"), encoding: .utf8)
        XCTAssertTrue(rootView.contains("@AppStorage(IslandCompletionCardHeight.key)"))
        XCTAssertTrue(rootView.contains(".environment(\\.islandCompletionCardHeight,"))
        let surface = try String(contentsOf: root.appendingPathComponent(
            "IslandAppLib/Views/NotchPanel/CodexCompletionRecapSurface.swift"), encoding: .utf8)
        XCTAssertTrue(surface.contains("@Environment(\\.islandCompletionCardHeight)"))
        XCTAssertTrue(surface.contains("@Environment(\\.islandPanelListMaxHeight)"))
        XCTAssertTrue(surface.contains(".frame(height: IslandCompletionCardHeight.readerHeight("))
        XCTAssertFalse(surface.contains("min(220,"), "no fixed height is left beside the setting")
    }

    func testTheRowIsWrittenInBothLanguages() throws {
        for language in ["en", "zh-Hans"] {
            let strings = try String(contentsOf: root.appendingPathComponent(
                "IslandAppLib/Resources/\(language).lproj/Localizable.strings"), encoding: .utf8)
            XCTAssertTrue(strings.contains(#""Completion card height" = "#), language)
            XCTAssertTrue(strings.contains(
                #""How tall the final reply under a finished session opens. A longer reply scrolls inside it." = "#),
                language)
        }
    }

    // MARK: - Pictures, on demand

    func testWriteThePaneWhenAsked() throws {
        guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_COMPLETION_CARD_PANE_PATH"],
              !path.isEmpty else {
            throw XCTSkip("Set DEV_ISLAND_COMPLETION_CARD_PANE_PATH to write the pane.")
        }
        defaults.set(90.0, forKey: IslandCompletionCardHeight.key)
        let size = NSSize(width: 720, height: 1_060)
        let host = NSHostingView(rootView: LocalizedAppRoot(language: .simplifiedChinese) {
            SettingsView(previewStore: TaskStore.presentationFixture(), initialPane: .display)
                .frame(width: size.width, height: size.height)
                .defaultAppStorage(defaults)
        })
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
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
}
