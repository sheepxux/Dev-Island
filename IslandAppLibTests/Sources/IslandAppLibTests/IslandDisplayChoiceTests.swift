import AppKit
import SwiftUI
import XCTest
@testable import IslandAppLib
import IslandCore

/// Display › Display (contract v7.2.110): the island sits on the display
/// the owner chose, and on the main display while that one is unplugged.
/// Left alone, it is on the main display.
/// Render-only hosts: no window is shown.
@MainActor
final class IslandDisplayChoiceTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private var defaults: UserDefaults!
    private var suite = ""

    private let builtIn = "37D8832A-2D66-02CA-B9F7-8F30A301B230"
    private let external = "5B1E5C0A-7F0C-4B5E-9D0F-0A1B2C3D4E5F"
    private let other = "00000000-0000-4000-8000-000000000001"

    override func setUp() {
        super.setUp()
        suite = "IslandDisplayChoiceTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    // MARK: - The setting

    func testUnsetTheIslandIsOnTheMainDisplay() {
        XCTAssertEqual(IslandDisplayChoice.stored(in: defaults), .main)
        XCTAssertEqual(IslandDisplayChoice.main.index(among: [builtIn, external]), 0)
        XCTAssertEqual(IslandDisplayChoice.main.storedValue, "main")
    }

    func testAStoredDisplayIsReadAndAnythingElseMeansTheMainDisplay() {
        defaults.set(external, forKey: IslandDisplayChoice.key)
        XCTAssertEqual(IslandDisplayChoice.stored(in: defaults), .display(uuid: external))
        defaults.set(external.lowercased() + " \n", forKey: IslandDisplayChoice.key)
        XCTAssertEqual(IslandDisplayChoice.stored(in: defaults), .display(uuid: external),
                       "one display has one spelling")
        for junk in ["", "main", "Main", "2", "built-in", "../../etc"] {
            XCTAssertEqual(IslandDisplayChoice(storedValue: junk), .main, junk)
        }
        defaults.set(7, forKey: IslandDisplayChoice.key)
        XCTAssertEqual(IslandDisplayChoice.stored(in: defaults), .main)
        XCTAssertEqual(IslandDisplayChoice(storedValue: IslandDisplayChoice.display(uuid: external).storedValue),
                       .display(uuid: external))
    }

    // MARK: - Where the island goes

    func testTheChosenDisplayIsUsedWhileItIsConnected() {
        let choice = IslandDisplayChoice.display(uuid: external)
        XCTAssertEqual(choice.index(among: [builtIn, external]), 1)
        XCTAssertEqual(choice.index(among: [external, builtIn]), 0)
        XCTAssertEqual(IslandDisplayChoice.display(uuid: builtIn).index(among: [external, builtIn]), 1,
                       "a chosen display stays chosen when another becomes the main one")
    }

    func testUnpluggedTheIslandIsOnTheMainDisplayAndGoesBackWhenItReturns() {
        let choice = IslandDisplayChoice.display(uuid: external)
        XCTAssertEqual(choice.index(among: [builtIn]), 0)
        XCTAssertEqual(choice.index(among: [builtIn, nil]), 0, "a display macOS cannot name is not the chosen one")
        XCTAssertEqual(choice.index(among: [builtIn, external]), 1)
        XCTAssertNil(choice.index(among: []))
        XCTAssertNil(IslandDisplayChoice.main.index(among: []))
    }

    func testOnThisMacTheMainDisplayIsTheFirstScreen() throws {
        let screens = NSScreen.screens
        try XCTSkipIf(screens.isEmpty, "no display")
        XCTAssertTrue(IslandDisplays.screen(for: .main, among: screens) === screens[0])
        XCTAssertTrue(IslandDisplays.screen(for: .display(uuid: other), among: screens) === screens[0])
        let connected = IslandDisplays.connected(screens)
        XCTAssertEqual(connected.count, screens.count, "every display has an identifier to remember it by")
        XCTAssertEqual(Set(connected.map(\.uuid)).count, connected.count)
        for (index, display) in connected.enumerated() {
            XCTAssertNotNil(UUID(uuidString: display.uuid))
            XCTAssertFalse(display.name.isEmpty)
            XCTAssertTrue(IslandDisplays.screen(for: .display(uuid: display.uuid), among: screens) === screens[index])
            XCTAssertEqual(IslandDisplayChoice(storedValue: display.uuid), .display(uuid: display.uuid),
                           "what the menu stores is read back as the same display")
        }
    }

    // MARK: - The menu

    func testTheMenuListsTheMainDisplayThenEveryConnectedOne() {
        let connected = IslandDisplay.named([(builtIn, "Built-in Retina Display"), (external, "H27P6")])
        let options = IslandDisplayOption.all(connected: connected, choice: .main, storedName: nil)
        XCTAssertEqual(options.map(\.value), ["main", builtIn, external])
        XCTAssertEqual(options.map(\.title), [.main, .named("Built-in Retina Display"), .named("H27P6")])
    }

    func testTwoDisplaysOfOneModelReadDifferently() {
        let connected = IslandDisplay.named([(builtIn, "H27P6"), (external, "H27P6"), (other, "H27P6")])
        XCTAssertEqual(connected.map(\.name), ["H27P6", "H27P6 (2)", "H27P6 (3)"])
    }

    func testAnUnpluggedChoiceKeepsARowWithItsName() {
        let connected = IslandDisplay.named([(builtIn, "Built-in Retina Display")])
        let choice = IslandDisplayChoice.display(uuid: external)
        let options = IslandDisplayOption.all(connected: connected, choice: choice, storedName: "H27P6")
        XCTAssertEqual(options.map(\.value), ["main", builtIn, external])
        XCTAssertEqual(options.last?.title, .notConnected("H27P6"))
        XCTAssertTrue(options.contains { $0.value == choice.storedValue }, "the menu shows what is stored")
        let unnamed = IslandDisplayOption.all(connected: connected, choice: choice, storedName: "  ")
        XCTAssertEqual(unnamed.last?.title, .notConnected(nil))
        // Plugged back in, it is an ordinary row again.
        let back = IslandDisplayOption.all(connected: IslandDisplay.named([(builtIn, "A"), (external, "H27P6")]),
                                           choice: choice, storedName: "H27P6")
        XCTAssertEqual(back.map(\.title), [.main, .named("A"), .named("H27P6")])
    }

    func testTheRowsAreWrittenInBothLanguages() {
        XCTAssertEqual(IslandDisplayPicker.title(.main, language: .simplifiedChinese), "主显示器")
        XCTAssertEqual(IslandDisplayPicker.title(.main, language: .english), "Main Display")
        XCTAssertEqual(IslandDisplayPicker.title(.named("H27P6"), language: .simplifiedChinese), "H27P6",
                       "a display's own name is not translated")
        XCTAssertEqual(IslandDisplayPicker.title(.notConnected("H27P6"), language: .simplifiedChinese),
                       "H27P6（未连接）")
        XCTAssertEqual(IslandDisplayPicker.title(.notConnected("H27P6"), language: .english),
                       "H27P6 (not connected)")
        XCTAssertEqual(IslandDisplayPicker.title(.notConnected(nil), language: .simplifiedChinese),
                       "选定的显示器（未连接）")
        XCTAssertEqual(L10n.string("Show on Display", language: .simplifiedChinese), "显示器")
    }

    // MARK: - Where it is set and where it goes

    func testThePickerSitsBetweenTheTwoUsageSwitches() throws {
        let settings = try String(contentsOf: root.appendingPathComponent(
            "IslandAppLib/Views/Settings/SettingsView.swift"), encoding: .utf8)
        let barUsage = try XCTUnwrap(settings.range(of: "isOn: $showsBarUsage"))
        let picker = try XCTUnwrap(settings.range(of: "IslandDisplayPicker()"))
        let menuBar = try XCTUnwrap(settings.range(of: "MenuBarUsageSettings()"))
        XCTAssertLessThan(barUsage.lowerBound, picker.lowerBound)
        XCTAssertLessThan(picker.lowerBound, menuBar.lowerBound)
        XCTAssertEqual(settings.components(separatedBy: "IslandDisplayPicker()").count - 1, 1)
        XCTAssertTrue(settings.contains("NSApplication.didChangeScreenParametersNotification"),
                      "the menu is read again when a display is plugged in or out")
    }

    func testTheIslandsWindowAndThePreviewFollowTheChoice() throws {
        let window = try String(contentsOf: root.appendingPathComponent(
            "IslandAppLib/Windows/IslandWindow.swift"), encoding: .utf8)
        XCTAssertTrue(window.contains("IslandDisplays.screen() ?? NSScreen.main"))
        XCTAssertTrue(window.contains("guard let screen = Self.targetScreen() else { return }"))
        XCTAssertTrue(window.contains("self?.applyDisplayChoice()"), "a change takes effect at once")
        XCTAssertEqual(window.components(separatedBy: "NSScreen.main").count - 1, 2,
                       "only the fallbacks still ask for the screen with the keyboard")
        let metrics = try String(contentsOf: root.appendingPathComponent(
            "IslandAppLib/Theme/NotchMetrics.swift"), encoding: .utf8)
        XCTAssertTrue(metrics.contains("guard let screen = IslandDisplays.screen() ?? NSScreen.main else {"))
        let preview = try String(contentsOf: root.appendingPathComponent(
            "IslandAppLib/Views/Settings/IslandLivePreview.swift"), encoding: .utf8)
        XCTAssertTrue(preview.contains("IslandDisplays.screen() ?? NSScreen.main"))
        XCTAssertTrue(preview.contains(".task(id: displayChoice)"))
    }

    func testThePickerShowsWhatIsStored() throws {
        let both = IslandDisplay.named([(builtIn, "Built-in Retina Display"), (external, "H27P6")])
        let one = IslandDisplay.named([(builtIn, "Built-in Retina Display")])
        let onMain = try picture(connected: both)
        defaults.set(external, forKey: IslandDisplayChoice.key)
        defaults.set("H27P6", forKey: IslandDisplayChoice.nameKey)
        let onExternal = try picture(connected: both)
        let unplugged = try picture(connected: one)
        XCTAssertNotEqual(onMain, onExternal)
        XCTAssertNotEqual(onExternal, unplugged, "an unplugged display is marked as such")
        XCTAssertNotEqual(onMain, unplugged, "and is still shown as the choice")
        XCTAssertEqual(try picture(connected: one), unplugged, "the same state draws the same row")
    }

    private func picture(connected: [IslandDisplay]) throws -> Data {
        let size = NSSize(width: 560, height: 120)
        let host = NSHostingView(rootView: LocalizedAppRoot(language: .simplifiedChinese) {
            Form { IslandDisplayPicker(connectedOverride: connected) }
                .formStyle(.grouped)
                .frame(width: size.width, height: size.height)
                .defaultAppStorage(defaults)
        })
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }

    // MARK: - The pane, on demand

    func testWriteThePaneWhenAsked() throws {
        guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_DISPLAY_CHOICE_PANE_PATH"],
              !path.isEmpty else {
            throw XCTSkip("Set DEV_ISLAND_DISPLAY_CHOICE_PANE_PATH to write the pane.")
        }
        let size = NSSize(width: 720, height: 900)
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
