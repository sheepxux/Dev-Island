import AppKit
import SwiftUI
import XCTest
import IslandCore
@testable import IslandAppLib

/// Display › Session Cards: the example cards under the switches (contract
/// v7.2.108). Each switch changes what they show, and they are example
/// content only.
/// Render-only hosts: no window is shown.
@MainActor
final class SessionCardPreviewTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private var previousLogos: URL?

    override func setUp() {
        super.setUp()
        previousLogos = AgentBrand.resourceDirectoryOverride
        AgentBrand.resourceDirectoryOverride = root.appendingPathComponent("IslandApp/Resources")
        SessionHostApps.lookupOverride = { identifier in
            let icon = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
                NSColor.systemGreen.setFill()
                rect.fill()
                return true
            }
            return SessionHostApp(bundleIdentifier: identifier, name: "Terminal", icon: icon)
        }
    }

    override func tearDown() {
        SessionHostApps.lookupOverride = nil
        AgentBrand.resourceDirectoryOverride = previousLogos
        super.tearDown()
    }

    func testEverySwitchChangesThePreview() throws {
        let standard = try picture(.standard, speed: false)
        let switches: [(String, WritableKeyPath<IslandSessionCardDetails, Bool>)] = [
            ("project name", \.showsProjectName), ("branch", \.showsBranch), ("model", \.showsModel),
            ("effort", \.showsEffort), ("subagents", \.showsSubagents), ("activity", \.showsActivity),
            ("terminal", \.showsTerminal),
        ]
        var seen = [standard]
        for (name, path) in switches {
            var details = IslandSessionCardDetails.standard
            details[keyPath: path] = false
            let changed = try picture(details, speed: false)
            XCTAssertFalse(seen.contains(changed), "\(name): the preview shows what the switch does")
            seen.append(changed)
        }
        XCTAssertFalse(seen.contains(try picture(.standard, speed: true)), "output speed, when it is turned on")
    }

    func testThePreviewIsShorterWithoutTheSubagents() throws {
        var details = IslandSessionCardDetails.standard
        let with = try height(details)
        details.showsSubagents = false
        XCTAssertLessThan(try height(details), with - 50, "the heading and two rows go")
    }

    func testTheExampleIsTheAppsOwnAndCarriesEveryDetailASwitchCanHide() throws {
        let example = SessionCardPreview.Example(language: .english)
        for task in [example.working, example.finished] + example.subagents.map(\.task) {
            XCTAssertTrue(task.id.hasPrefix("preview-"), task.id)
            XCTAssertEqual(task.taskURL, "https://devisland.app/example")
        }
        XCTAssertEqual(example.working.status, .running)
        XCTAssertNotNil(example.working.currentActivity, "activity details")
        XCTAssertNotNil(example.working.sessionTitle, "a title of its own, so the project name can go")
        XCTAssertEqual(example.working.jumpContext?.terminalBundleIdentifier, "com.apple.Terminal")
        XCTAssertEqual(example.subagents.count, 2)
        XCTAssertEqual(example.finished.status, .completed)
        XCTAssertNotNil(try XCTUnwrap(example.model).effort, "model and effort")
        XCTAssertNotNil(example.speed)
        // In the user's language.
        XCTAssertEqual(SessionCardPreview.Example(language: .simplifiedChinese).working.sessionTitle?.text,
                       "修复登录页")
    }

    func testThePreviewSitsUnderTheSwitchesAndIsNotAControl() throws {
        let settings = try String(contentsOf: root.appendingPathComponent(
            "IslandAppLib/Views/Settings/SettingsView.swift"), encoding: .utf8)
        let lastSwitch = try XCTUnwrap(settings.range(of: "isOn: $cardShowsTerminal"))
        let preview = try XCTUnwrap(settings.range(of: "SessionCardPreview("))
        XCTAssertLessThan(lastSwitch.lowerBound, preview.lowerBound)
        XCTAssertEqual(settings.components(separatedBy: "SessionCardPreview(").count - 1, 1)
        let view = try String(contentsOf: root.appendingPathComponent(
            "IslandAppLib/Views/Settings/SessionCardPreview.swift"), encoding: .utf8)
        XCTAssertTrue(view.contains(".allowsHitTesting(false)"))
        XCTAssertTrue(view.contains("isLive: false"), "nothing in it animates")
    }

    // MARK: - Helpers

    private func host(_ details: IslandSessionCardDetails, speed: Bool) -> NSHostingView<some View> {
        NSHostingView(rootView: LocalizedAppRoot(language: .english) {
            SessionCardPreview(details: details, showsOutputSpeed: speed)
                .transaction { $0.animation = nil }
                .frame(width: 520)
        })
    }

    private func height(_ details: IslandSessionCardDetails) throws -> CGFloat {
        let host = host(details, speed: false)
        return host.fittingSize.height
    }

    private func picture(_ details: IslandSessionCardDetails, speed: Bool) throws -> Data {
        let host = host(details, speed: speed)
        host.frame = NSRect(origin: .zero, size: NSSize(width: 520, height: 260))
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return try XCTUnwrap(bitmap.tiffRepresentation)
    }
}
