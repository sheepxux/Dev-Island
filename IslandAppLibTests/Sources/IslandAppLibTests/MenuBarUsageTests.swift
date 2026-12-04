import AppKit
import IslandCore
import SwiftUI
import XCTest
@testable import IslandAppLib

/// Display › "Show Usage in the Menu Bar" (contract v7.2.105).
@MainActor
final class MenuBarUsageTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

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

    private func codex(_ short: Double = 61, _ long: Double = 43, age: TimeInterval = 60) throws -> IslandBarUsage.Reading {
        try reading(.codex, age: age, [window(.primary, short, minutes: 300), window(.secondary, long, minutes: 10_080)])
    }

    private func claude() throws -> IslandBarUsage.Reading {
        try reading(.claudeCode, [window(.secondary, 14, minutes: 10_080)])
    }

    private func items(_ readings: [IslandBarUsage.Reading], isOn: Bool = true, threshold: Int = 80,
                       showsProvider: (String) -> Bool = { _ in true }) -> [MenuBarUsage] {
        MenuBarUsage.items(isOn: isOn, readings: readings, threshold: threshold, showsProvider: showsProvider)
    }

    // MARK: - What is shown

    func testItIsOffByDefaultAndThenShowsNothing() throws {
        XCTAssertFalse(MenuBarUsage.defaultValue)
        XCTAssertEqual(MenuBarUsage.preferenceKey, "island.appearance.menuBarUsage")
        XCTAssertEqual(items([try codex(), try claude()], isOn: false), [])
    }

    func testEachProviderHasOneItemWithItsWindowsInOrder() throws {
        let shown = items([try codex(), try claude()])
        XCTAssertEqual(shown.map(\.source), ["codex", "claude-code"])
        XCTAssertEqual(shown[0].quotas.map(\.label), ["5h", "7d"], "the short window above the long one")
        XCTAssertEqual(shown[0].quotas.map(\.percent), ["61%", "43%"])
        XCTAssertEqual(shown[0].summary, "5h 61%, 7d 43%")
        XCTAssertEqual(shown[1].quotas.map(\.label), ["7d"], "one quota is one line, as in the owner's capture")
        XCTAssertEqual(shown[1].summary, "7d 14%")
    }

    func testAProviderWhoseTickIsOffHasNoItem() throws {
        let shown = items([try codex(), try claude()], showsProvider: { $0 != "codex" })
        XCTAssertEqual(shown.map(\.source), ["claude-code"])
    }

    func testTheTickIsOnUntilTheUserTakesItOff() throws {
        let suite = "MenuBarUsageTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(MenuBarUsage.providerKey("codex"), "island.appearance.menuBarUsage.codex")
        XCTAssertTrue(MenuBarUsage.showsProvider("codex", in: defaults))
        defaults.set(false, forKey: MenuBarUsage.providerKey("codex"))
        XCTAssertFalse(MenuBarUsage.showsProvider("codex", in: defaults))
        XCTAssertTrue(MenuBarUsage.showsProvider("claude-code", in: defaults))
    }

    func testAWindowThatHasResetIsLeftOutAndAProviderWithNoneHasNoItem() throws {
        let oneLeft = try reading(.codex, [window(.primary, 61, minutes: 300, resetsIn: -60),
                                           window(.secondary, 43, minutes: 10_080)])
        XCTAssertEqual(items([oneLeft]).first?.quotas.map(\.label), ["7d"])
        let noneLeft = try reading(.codex, [window(.primary, 61, minutes: 300, resetsIn: -60)])
        XCTAssertEqual(items([noneLeft]), [])
        let future = try reading(.codex, age: -120, [window(.primary, 61, minutes: 300)])
        XCTAssertEqual(items([future]), [])
        let nothing = IslandBarUsage.Reading(source: "codex", name: "Codex", snapshot: nil, referenceDate: now)
        XCTAssertEqual(items([nothing]), [])
    }

    func testThePercentIsRedFromTheAlertThresholdAndAnOldReadingIsQuiet() throws {
        let tight = try XCTUnwrap(items([try codex(92, 43)]).first)
        XCTAssertEqual(tight.quotas.map(\.level), [.high, .normal])
        XCTAssertEqual(MenuBarUsageLabel.percentInk(tight.quotas[0], isFresh: true), .alert)
        XCTAssertEqual(MenuBarUsageLabel.percentInk(tight.quotas[1], isFresh: true), .primary)
        XCTAssertEqual(try XCTUnwrap(items([try codex(61, 43)], threshold: 50).first).quotas.map(\.level),
                       [.high, .normal], "the threshold is the user's")

        let old = try XCTUnwrap(items([try codex(92, 43, age: 16 * 60)]).first)
        XCTAssertFalse(old.isFresh)
        XCTAssertEqual(old.quotas.count, 2, "an old reading stays")
        XCTAssertEqual(MenuBarUsageLabel.percentInk(old.quotas[0], isFresh: old.isFresh), .quiet)
    }

    // MARK: - The item

    func testTheItemIsAsWideAsItsLabelAndFitsTheMenuBar() throws {
        let previous = AgentBrand.resourceDirectoryOverride
        AgentBrand.resourceDirectoryOverride = root.appendingPathComponent("IslandApp/Resources")
        defer { AgentBrand.resourceDirectoryOverride = previous }

        let stacked = try XCTUnwrap(items([try codex()]).first)
        let line = try XCTUnwrap(items([try claude()]).first)
        let stackedSize = NSHostingView(rootView: MenuBarUsageLabel(usage: stacked)).fittingSize
        let lineSize = NSHostingView(rootView: MenuBarUsageLabel(usage: line)).fittingSize
        XCTAssertEqual(MenuBarUsageController.length(for: stacked), ceil(stackedSize.width))
        XCTAssertLessThanOrEqual(stackedSize.height, 22, "two rows fit the menu bar")
        XCTAssertLessThanOrEqual(lineSize.height, 22)
        XCTAssertLessThan(stackedSize.width, lineSize.width, "stacked is the narrow way to show two")
        XCTAssertGreaterThan(stackedSize.width, MenuBarUsageLabel.logoSize + 2 * MenuBarUsageLabel.sidePadding)
    }

    func testTheLabelNeverTakesTheClick() {
        let usage = MenuBarUsage(source: "codex", name: "Codex",
                                 quotas: [.init(label: "5h", percent: "61%", level: .normal)], isFresh: true)
        let host = MenuBarUsageHostingView(rootView: MenuBarUsageLabel(usage: usage))
        host.frame = NSRect(x: 0, y: 0, width: 80, height: 22)
        XCTAssertNil(host.hitTest(NSPoint(x: 40, y: 11)), "the button under it opens the island")
    }

    // MARK: - Settings

    func testSettingsSaysWhyAProviderHasNoPreview() throws {
        let readings = [try codex()]
        XCTAssertEqual(MenuBarUsageSettings.rowState(source: "claude-code", isEnabled: false,
                                                     readings: readings, threshold: 80), .providerOff)
        XCTAssertEqual(MenuBarUsageSettings.rowState(source: "claude-code", isEnabled: true,
                                                     readings: readings, threshold: 80), .noReading)
        guard case .item(let usage) = MenuBarUsageSettings.rowState(source: "codex", isEnabled: true,
                                                                   readings: readings, threshold: 80) else {
            return XCTFail("the row previews the item")
        }
        XCTAssertEqual(usage.summary, "5h 61%, 7d 43%")
    }

    // MARK: - Wiring

    func testTheAppSettingsAndTheItemsAreWired() throws {
        let app = try source("IslandApp/IslandApp.swift")
        let logo = try XCTUnwrap(app.range(of: "statusItemController = StatusItemController()"))
        let usage = try XCTUnwrap(app.range(of: "menuBarUsageController = MenuBarUsageController()"))
        XCTAssertLessThan(logo.lowerBound, usage.lowerBound)

        let settings = try source("IslandAppLib/Views/Settings/SettingsView.swift")
        let island = try XCTUnwrap(settings.range(of: "title: \"Show Usage on the Collapsed Island\""))
        let menuBar = try XCTUnwrap(settings.range(of: "MenuBarUsageSettings()"))
        let appearance = try XCTUnwrap(settings.range(of: "Section(L10n.string(\"Appearance\", language: language))",
                                                      range: island.upperBound..<settings.endIndex))
        XCTAssertLessThan(island.lowerBound, menuBar.lowerBound)
        XCTAssertLessThan(menuBar.lowerBound, appearance.lowerBound)

        let controller = try source("IslandAppLib/StatusBar/MenuBarUsageController.swift")
        XCTAssertTrue(controller.contains("IslandCoordinator.shared.expand()"), "a click opens the island")
        XCTAssertTrue(controller.contains("guard usages != shown else { return }"))
        XCTAssertTrue(controller.contains("item.autosaveName = \"DevIslandUsage-\\(usage.source)\""))
        XCTAssertFalse(controller.contains("Timer"), "no clock of its own")
        XCTAssertTrue(controller.contains("userInfo: [\"showUsage\": true]"))

        for language in ["en", "zh-Hans"] {
            let strings = try source("IslandAppLib/Resources/\(language).lproj/Localizable.strings")
            for key in ["Show Usage in the Menu Bar", "Off in Usage & Limits", "No reading yet",
                        "Usage & Limits…", "%@ usage", "Opens the island"] {
                XCTAssertTrue(strings.contains("\"\(key)\" = "), "\(key) in \(language)")
            }
        }
    }

    /// Writes the items when asked, for looking at; otherwise skipped.
    func testWriteThePictureWhenAsked() throws {
        guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_MENU_BAR_USAGE_PATH"], !path.isEmpty else {
            throw XCTSkip("Set DEV_ISLAND_MENU_BAR_USAGE_PATH.")
        }
        let previous = AgentBrand.resourceDirectoryOverride
        AgentBrand.resourceDirectoryOverride = root.appendingPathComponent("IslandApp/Resources")
        defer { AgentBrand.resourceDirectoryOverride = previous }

        let usages = items([try codex(), try claude()]) + items([try codex(92, 43)])
            + items([try codex(92, 43, age: 16 * 60)])
        func strip(_ scheme: ColorScheme, _ fill: Color) -> some View {
            HStack(spacing: 10) {
                ForEach(Array(usages.enumerated()), id: \.offset) { _, usage in
                    MenuBarUsageLabel(usage: usage).frame(height: 24)
                }
            }
            .padding(.horizontal, 12)
            .background(fill)
            .environment(\.colorScheme, scheme)
        }
        let sheet = VStack(spacing: 12) {
            strip(.dark, Color(white: 0.22))
            strip(.light, Color(white: 0.86))
        }
        .padding(16)
        let host = NSHostingView(rootView: sheet)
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

    /// Writes the Settings rows when asked, for looking at; otherwise skipped.
    func testWriteTheSettingsPictureWhenAsked() throws {
        guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_MENU_BAR_USAGE_SETTINGS_PATH"],
              !path.isEmpty else {
            throw XCTSkip("Set DEV_ISLAND_MENU_BAR_USAGE_SETTINGS_PATH.")
        }
        let previous = AgentBrand.resourceDirectoryOverride
        AgentBrand.resourceDirectoryOverride = root.appendingPathComponent("IslandApp/Resources")
        let defaults = UserDefaults.standard
        let wasOn = defaults.object(forKey: MenuBarUsage.preferenceKey)
        defaults.set(true, forKey: MenuBarUsage.preferenceKey)
        defer {
            AgentBrand.resourceDirectoryOverride = previous
            defaults.set(wasOn, forKey: MenuBarUsage.preferenceKey)
        }

        let stacked = try XCTUnwrap(items([try codex()]).first)
        let line = try XCTUnwrap(items([try claude()]).first)
        let sheet = VStack(spacing: 0) {
            Form { Section { MenuBarUsageSettings(rowStatesOverride: ["codex": .item(stacked), "claude-code": .item(line)]) } }
                .formStyle(.grouped)
            Form { Section { MenuBarUsageSettings(rowStatesOverride: ["codex": .noReading, "claude-code": .providerOff]) } }
                .formStyle(.grouped)
        }
        .frame(width: 600, height: 420)
        let host = NSHostingView(rootView: LocalizedAppRoot(language: .simplifiedChinese) { sheet })
        host.frame = NSRect(x: 0, y: 0, width: 600, height: 420)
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
