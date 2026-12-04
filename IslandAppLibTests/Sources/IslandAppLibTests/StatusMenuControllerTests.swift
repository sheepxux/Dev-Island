import AppKit
import XCTest
@testable import IslandAppLib

/// No Dev Island logo in the menu bar (the owner's decision, 2026-12-04;
/// contract v7.2.106). The status menu stays, without an item of its own.
@MainActor
final class StatusMenuControllerTests: XCTestCase {
    func testTheOnlyMenuBarItemsAreTheUsageItems() throws {
        var creators: [String] = []
        for directory in ["IslandAppLib", "IslandApp"] {
            let files = try XCTUnwrap(FileManager.default.enumerator(at: root.appendingPathComponent(directory),
                                                                     includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                let text = try String(contentsOf: file, encoding: .utf8)
                if text.contains("NSStatusBar.system.statusItem(") { creators.append(file.lastPathComponent) }
                XCTAssertFalse(text.contains("\"MenuBarIcon\""), "\(file.lastPathComponent) draws the logo for the menu bar")
            }
        }
        XCTAssertEqual(creators, ["MenuBarUsageController.swift"])
    }

    func testTheStatusMenuHasNoItemOfItsOwnAndFillsInWhenItOpens() throws {
        let controller = StatusMenuController()
        XCTAssertTrue(controller.menu.delegate === controller)
        XCTAssertEqual(controller.menu.numberOfItems, 0, "built when it is about to open")

        let menu = try source("IslandAppLib/StatusBar/StatusMenuController.swift")
        for title in ["Open Island", "Settings…", "Welcome Tour…", "Check for Updates…", "Quit Dev Island"] {
            XCTAssertTrue(menu.contains("L10n.string(\"\(title)\", language: language)"), title)
        }
        let usage = try source("IslandAppLib/StatusBar/MenuBarUsageController.swift")
        XCTAssertTrue(usage.contains("item.menu = statusMenu"), "a usage item's secondary click opens it")
    }

    func testEverythingInTheMenuIsStillReachableFromTheIsland() throws {
        let panel = try source("IslandAppLib/Views/NotchPanel/NotchPanelView.swift")
        XCTAssertTrue(panel.contains("L10n.string(\"Open Settings\", language: language)"), "the panel's gear")
        let settings = try source("IslandAppLib/Views/Settings/SettingsView.swift")
        XCTAssertTrue(settings.contains("L10n.string(\"Welcome Tour\", language: language)"))
        XCTAssertTrue(settings.contains("L10n.string(\"Quit Dev Island\", language: language)"))
        XCTAssertTrue(settings.contains("updates.checkForUpdates()"))
    }

    func testTheTourNoLongerPointsAtTheMenuBar() throws {
        XCTAssertEqual(WelcomeTutorialCanvas.Step.allCases, [.island, .panel, .request, .connect])
        let canvas = try source("IslandAppLib/Views/Onboarding/WelcomeTutorialCanvas.swift")
        XCTAssertFalse(canvas.contains("statusItemRect"))
        XCTAssertTrue(canvas.contains("if step.showsExample, !(step == .request && demoBeat == .resumed)"),
                      "the last \"Continue\" goes to setup; no second button beside it")
        for language in ["en", "zh-Hans"] {
            let strings = try source("IslandAppLib/Resources/\(language).lproj/Localizable.strings")
            for key in ["The menu bar", "Always one click away.", "Start setup"] {
                XCTAssertFalse(strings.contains("\"\(key)\" = "), "\(key) in \(language)")
            }
        }
    }

    private var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }
}
