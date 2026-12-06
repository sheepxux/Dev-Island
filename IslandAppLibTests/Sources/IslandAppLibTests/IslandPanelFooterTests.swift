import AppKit
import SwiftUI
import XCTest
@testable import IslandAppLib
@testable import IslandCore

/// Contract v7.2.93: Fading Glass ends in a fixed line. The owner asked for
/// it on 2026-12-02 ("最后底部是一个固定的信息", "可以留空多一些") and picked
/// the one-line layout from three drawn options.
@MainActor
final class IslandPanelFooterTests: XCTestCase {
    func testTheLineNamesEveryStateThatHasSessionsAttentionFirst() {
        let all = IslandPanelFooterPresentation.segments(
            TaskStatusSummary(running: 2, waiting: 1, failed: 3, completed: 4))
        XCTAssertEqual(all.map(\.status), [.waiting, .failed, .running, .completed])
        XCTAssertEqual(all.map(\.count), [1, 3, 2, 4])
        XCTAssertEqual(all.map(\.word), ["Needs you", "Failed", "Running", "Completed"])

        let some = IslandPanelFooterPresentation.segments(TaskStatusSummary(running: 5, completed: 1))
        XCTAssertEqual(some.map(\.status), [.running, .completed], "a state without sessions is left out")
        XCTAssertTrue(IslandPanelFooterPresentation.segments(TaskStatusSummary()).isEmpty)
        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            for word in all.map(\.word) + ["No sessions"] {
                XCTAssertFalse(L10n.string(word, language: language).isEmpty)
            }
        }
    }

    func testTheLineHasTheFadesHeightSoNoRowStandsOnGlass() throws {
        XCTAssertEqual(IslandPanelFooterMetrics.height, 100)
        XCTAssertGreaterThanOrEqual(IslandPanelFooterMetrics.height, CGFloat(IslandGlassStyle.fadeReach))
        let few = sessions(3)
        XCTAssertEqual(try measuredHeight(few, footer: true) - (try measuredHeight(few, footer: false)),
                       IslandPanelFooterMetrics.height, accuracy: 0.5,
                       "the line adds its own height under the list and nothing else")
        // Without sessions too: the line is fixed.
        XCTAssertEqual(try measuredHeight([], footer: true) - (try measuredHeight([], footer: false)),
                       IslandPanelFooterMetrics.height, accuracy: 0.5)
    }

    func testTheTallestPanelIsNoTallerWithTheLine() throws {
        let many = sessions(30)
        let with = try measuredHeight(many, footer: true)
        XCTAssertEqual(with, try measuredHeight(many, footer: false), accuracy: 0.5,
                       "the line's height comes out of the list's")
        XCTAssertLessThanOrEqual(with, NotchMetrics.panelMaxHeight)
    }

    func testUsageMovesFromTheHeaderDownToTheLine() throws {
        let tasks = sessions(2)
        let now = Date.now
        let reading = try XCTUnwrap(AgentUsageSnapshot(provider: .claudeCode, observedAt: now, windows: [
            try XCTUnwrap(AgentUsageWindow(kind: .primary, usedPercent: 5, durationMinutes: 300,
                                           resetsAt: now.addingTimeInterval(3_600))),
        ]))
        let strip = [UsageHeaderStrip.Provider(id: "claude-code", name: "Claude Code", snapshot: reading,
                                               referenceDate: now)]
        let height = try measuredHeight(tasks, footer: true)
        // The line's own band, and its right half, where usage stands.
        let line = CGRect(x: 0, y: height - 44, width: NotchMetrics.panelMaxWidth, height: 44)
        let right = CGRect(x: NotchMetrics.panelMaxWidth / 2, y: line.minY, width: NotchMetrics.panelMaxWidth / 2,
                           height: line.height)
        let plain = try render(tasks, footer: true, usageStrip: nil, height: height)
        let withUsage = try render(tasks, footer: true, usageStrip: strip, height: height)
        XCTAssertGreaterThan(try ink(plain, in: line), 60, "the counts are drawn on the line")
        XCTAssertEqual(try ink(plain, in: right), 0, "nothing on the right without usage")
        // Contract v7.2.95: each side stands on a dark plate, so the line
        // reads over a white page. An empty side has no plate.
        XCTAssertGreaterThan(try plate(tasks, usageStrip: nil, height: height, in: line), 1_500,
                             "the counts stand on a dark plate")
        XCTAssertEqual(try plate(tasks, usageStrip: nil, height: height, in: right), 0,
                       "no plate where nothing stands")
        XCTAssertGreaterThan(try plate(tasks, usageStrip: strip, height: height, in: right), 1_500,
                             "usage stands on a plate of its own")
        XCTAssertGreaterThan(try ink(withUsage, in: right), 60, "usage stands on the right of the line")

        // The header keeps the state word: its left part reads the same
        // with usage on, where without the line the strip takes its place.
        let headerLeft = CGRect(x: 0, y: 0, width: 220, height: 34)
        XCTAssertEqual(try ink(withUsage, in: headerLeft), try ink(plain, in: headerLeft))
        let stripInHeader = try render(tasks, footer: false, usageStrip: strip, height: height)
        XCTAssertNotEqual(try ink(stripInHeader, in: headerLeft), try ink(plain, in: headerLeft))
    }

    /// Contract v7.2.114 (the owner's pick of three drawn options): three
    /// providers with two windows and their countdowns do not fit beside
    /// the counts, so all three stand without the countdowns. Two providers
    /// keep theirs.
    func testThreeProvidersAllStandWithoutTheirCountdowns() throws {
        let tasks = sessions(2)
        let now = Date.now
        func provider(_ id: String, _ name: String, _ kind: AgentUsageSnapshot.Provider, _ used: Double,
                      countdown: Bool = true) throws -> UsageHeaderStrip.Provider {
            let snapshot = try XCTUnwrap(AgentUsageSnapshot(provider: kind, observedAt: now, windows: [
                try XCTUnwrap(AgentUsageWindow(kind: .primary, usedPercent: used, durationMinutes: 300,
                                               resetsAt: countdown ? now.addingTimeInterval(3_600) : nil)),
                try XCTUnwrap(AgentUsageWindow(kind: .secondary, usedPercent: used + 10, durationMinutes: 10_080,
                                               resetsAt: countdown ? now.addingTimeInterval(86_400) : nil)),
            ]))
            return UsageHeaderStrip.Provider(id: id, name: name, snapshot: snapshot, referenceDate: now)
        }
        func providers(countdown: Bool) throws -> [UsageHeaderStrip.Provider] {
            [try provider("codex", "Codex", .codex, 31, countdown: countdown),
             try provider("claude-code", "Claude Code", .claudeCode, 14, countdown: countdown),
             try provider("antigravity", "Antigravity", .antigravity, 3, countdown: countdown)]
        }
        let three = try providers(countdown: true)
        // The same three as they are drawn when their windows give no reset
        // time: the numbers alone.
        let bare = try providers(countdown: false)
        let height = try measuredHeight(tasks, footer: true)
        let line = CGRect(x: 0, y: height - 44, width: NotchMetrics.panelMaxWidth, height: 44)
        let header = CGRect(x: 0, y: 0, width: NotchMetrics.panelMaxWidth, height: 34)
        for (footer, band) in [(true, line), (false, header)] {
            let place = footer ? "on the line" : "in the header"
            let all = try render(tasks, footer: footer, usageStrip: three, height: height)
            let numbersOnly = try render(tasks, footer: footer, usageStrip: bare, height: height)
            let two = try render(tasks, footer: footer, usageStrip: Array(three.prefix(2)), height: height)
            let twoBare = try render(tasks, footer: footer, usageStrip: Array(bare.prefix(2)), height: height)
            XCTAssertEqual(try ink(all, in: band), try ink(numbersOnly, in: band),
                           "three stand as their numbers alone \(place)")
            XCTAssertGreaterThan(try ink(all, in: band), try ink(twoBare, in: band),
                                 "the third provider is drawn \(place)")
            XCTAssertGreaterThan(try ink(two, in: band), try ink(twoBare, in: band),
                                 "two providers keep their countdowns \(place)")
            if footer { try save(all, as: "three-providers-line.png") }
            if !footer { try save(all, as: "three-providers-header.png") }
        }
    }

    // MARK: - Helpers

    /// Writes the picture only when a snapshot directory is named.
    private func save(_ bitmap: NSBitmapImageRep, as name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["DEV_ISLAND_VISUAL_SNAPSHOT_DIR"] else { return }
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
    }

    private let plainLayout = NotchMetrics.Layout(
        hasNotch: false, barHeight: 28, notchHeight: 0, menuBarHeight: 28,
        notchWidth: NotchMetrics.defaultNotchWidth, topMargin: 0)

    private func sessions(_ count: Int) -> [AgentTask] {
        let now = Date.now
        return TaskPresentationPolicy.ordered((0..<count).map { index in
            AgentTask(id: "footer-\(index)", source: "claude-code", title: "Session \(index)", status: .running,
                      createdAt: now.addingTimeInterval(-600), updatedAt: now, taskURL: "https://devisland.app/test")
        })
    }

    private func panel(_ tasks: [AgentTask], footer: Bool,
                       usageStrip: [UsageHeaderStrip.Provider]?) -> NotchPanelView {
        let presentation = IslandPresentationSnapshot(tasks: tasks, pendingActionRequests: [], now: .now)
        return NotchPanelView(
            tasks: tasks, manusConnectionStatus: .disconnected, localAgentStatus: .listening,
            apiKeyStatus: .notConfigured, layout: plainLayout, highlightedTask: nil, pendingActionRequests: [],
            onTaskTap: { _ in }, onSettingsTap: {}, onConnectTap: {}, drawsBackdrop: false,
            presentationState: presentation.state, presentationSummary: presentation.summary,
            presentationFamilies: presentation.families, isLive: false, usageStripOverride: usageStrip,
            showsFooter: footer)
    }

    private func measuredHeight(_ tasks: [AgentTask], footer: Bool) throws -> CGFloat {
        final class Measured { var height: CGFloat = 0 }
        let measured = Measured()
        let host = NSHostingView(rootView: LocalizedAppRoot(language: .english) {
            panel(tasks, footer: footer, usageStrip: nil)
                .onPreferenceChange(PanelContentHeightKey.self) { measured.height = $0 }
        })
        host.frame = NSRect(x: 0, y: 0, width: NotchMetrics.panelMaxWidth, height: NotchMetrics.panelMaxHeight)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        window.contentView = nil
        window.close()
        return measured.height
    }

    /// The panel on black, top-aligned in a canvas of its own height.
    private func render(_ tasks: [AgentTask], footer: Bool, usageStrip: [UsageHeaderStrip.Provider]?,
                        height: CGFloat, ground: Color = .black) throws -> NSBitmapImageRep {
        let size = NSSize(width: NotchMetrics.panelMaxWidth, height: height)
        let host = NSHostingView(rootView: LocalizedAppRoot(language: .english) {
            VStack(spacing: 0) {
                panel(tasks, footer: footer, usageStrip: usageStrip)
                Spacer(minLength: 0)
            }
            .frame(width: size.width, height: size.height)
            .background(ground)
            .environment(\.colorScheme, .dark)
        })
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap
    }

    /// Dark pixels in a rect when the panel is drawn on white: the plates
    /// (and nothing else in the line's band is dark).
    private func plate(_ tasks: [AgentTask], usageStrip: [UsageHeaderStrip.Provider]?, height: CGFloat,
                       in rect: CGRect) throws -> Int {
        let bitmap = try render(tasks, footer: true, usageStrip: usageStrip, height: height, ground: .white)
        let scale = CGFloat(bitmap.pixelsWide) / NotchMetrics.panelMaxWidth
        var count = 0
        for y in Int(rect.minY * scale)..<min(Int(rect.maxY * scale), bitmap.pixelsHigh) {
            for x in Int(rect.minX * scale)..<min(Int(rect.maxX * scale), bitmap.pixelsWide) {
                let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                if 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent < 0.5 {
                    count += 1
                }
            }
        }
        return count
    }

    /// Pixels clearly lighter than the black ground, in a rect given in
    /// points from the top left.
    private func ink(_ bitmap: NSBitmapImageRep, in rect: CGRect) throws -> Int {
        let scale = CGFloat(bitmap.pixelsWide) / NotchMetrics.panelMaxWidth
        var count = 0
        for y in Int(rect.minY * scale)..<min(Int(rect.maxY * scale), bitmap.pixelsHigh) {
            for x in Int(rect.minX * scale)..<min(Int(rect.maxX * scale), bitmap.pixelsWide) {
                let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                if 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent > 0.3 {
                    count += 1
                }
            }
        }
        return count
    }
}
