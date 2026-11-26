import AppKit
import SwiftUI
import XCTest
@testable import IslandAppLib
import IslandCore

/// The open panel on a display without a notch has the size, the outline
/// and the rows of Vibe Island's, measured against its panel on the same
/// display on 2026-11-25 (contract v7.2.77). These hold the measured numbers.
@MainActor
final class OpenPanelVibeGeometryTests: XCTestCase {
    private let plain = NotchMetrics.Layout(hasNotch: false, barHeight: 30, notchHeight: 0, menuBarHeight: 30,
                                            notchWidth: NotchMetrics.fallbackWidth, topMargin: 0)

    func testThePanelIsVibeIslandsSizeAndOutline() {
        XCTAssertEqual(NotchMetrics.panelWidth(for: plain), 648)
        XCTAssertEqual(NotchMetrics.panelMaxHeight, 560)
        XCTAssertEqual(NotchMetrics.panelCornerRadius, 21)
        XCTAssertEqual(NotchMetrics.panelShoulderRadius, 16)
        XCTAssertGreaterThan(NotchMetrics.panelShoulderRadius, NotchMetrics.syntheticShoulderRadius,
                             "the shoulders widen as the panel opens")
        // The shoulders lie outside the panel's rectangle, inside the room
        // the window keeps around it.
        XCTAssertLessThan(NotchMetrics.panelShoulderRadius, NotchMetrics.shadowPadding)
    }

    func testBesideAHardwareNotchThePanelKeepsItsOldWidth() {
        // No notched Mac was there to measure Vibe Island on.
        for notch in [185, 200, 220] as [CGFloat] {
            let layout = NotchMetrics.Layout(hasNotch: true, barHeight: 32, notchHeight: 32, menuBarHeight: 32,
                                             notchWidth: notch, topMargin: 0)
            XCTAssertEqual(NotchMetrics.panelWidth(for: layout), min(440, notch + 240))
            XCTAssertLessThanOrEqual(NotchMetrics.panelWidth(for: layout), NotchMetrics.panelMaxWidth,
                                     "the window is sized from the widest panel")
        }
    }

    func testTheShouldersRideTheSameAnimationAsTheCorner() {
        var shape = NotchPanelShape(cornerRadius: 12.5, shoulderRadius: 5)
        shape.animatableData = AnimatablePair(21, 16)
        XCTAssertEqual(shape.cornerRadius, 21)
        XCTAssertEqual(shape.shoulderRadius, 16)
        // A spring that runs past the bar on the way back never asks for a
        // negative radius.
        shape.animatableData = AnimatablePair(12, -0.4)
        XCTAssertEqual(shape.shoulderRadius, 0)
    }

    func testARowsColumnsAreWhereVibeIslandsAre() {
        let edge = NotchMetrics.panelInset
        // A full row: the mark starts 22 pt from the panel's edge, the text
        // 69 pt; the time capsule ends 20.5 pt from the other edge.
        XCTAssertEqual(edge + TaskCardMetrics.horizontalPadding, 22)
        XCTAssertEqual(edge + TaskCardMetrics.horizontalPadding
                       + TaskCardLeadingIdentityMetrics.width + TaskCardLeadingIdentityMetrics.gap, 69)
        XCTAssertEqual(edge + TaskCardMetrics.trailingPadding, 20.5)
        // A session at rest: the grey pixel mark starts 20 pt in, the text
        // 34 pt, where Vibe's dot row puts it.
        XCTAssertEqual(edge + TaskCardMetrics.restingLeadingPadding, 20)
        XCTAssertEqual(edge + TaskCardMetrics.restingLeadingPadding
                       + TaskCardMetrics.restingMarkSize + TaskCardMetrics.restingMarkGap, 34)
        XCTAssertEqual(TaskCardMetrics.restingHeight, 40)
    }

    func testOnlyAFinishedSessionTheUserHasSeenRestsOnOneLine() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func task(_ status: TaskStatus) -> AgentTask {
            AgentTask(id: "geometry-\(status.rawValue)", source: "claude-code", title: "app", status: status,
                      createdAt: now.addingTimeInterval(-600), updatedAt: now.addingTimeInterval(-300),
                      taskURL: "https://devisland.app/test")
        }
        let done = task(.completed)
        XCTAssertTrue(TaskCardPresentation.restsOnOneLine(done, isUnread: false, carriesDetail: false, at: now))
        XCTAssertFalse(TaskCardPresentation.restsOnOneLine(done, isUnread: true, carriesDetail: false, at: now),
                       "a result nobody has opened keeps its lines")
        XCTAssertFalse(TaskCardPresentation.restsOnOneLine(done, isUnread: false, carriesDetail: true, at: now),
                       "a recap, a checklist or subagents hang under a full row")
        for status in [TaskStatus.running, .waiting, .failed] {
            XCTAssertFalse(TaskCardPresentation.restsOnOneLine(task(status), isUnread: false,
                                                               carriesDetail: false, at: now), "\(status)")
        }
        var compacting = done
        compacting.compactingSince = now.addingTimeInterval(-12)
        XCTAssertFalse(TaskCardPresentation.restsOnOneLine(compacting, isUnread: false, carriesDetail: false, at: now))
    }

    func testFiveSessionsMeasureWhatVibeIslandsPanelDid() throws {
        // Vibe Island's panel with one session of three lines, one of two
        // and three at rest was 290 pt tall.
        let now = Date.now
        func session(_ id: String, _ status: TaskStatus, activity: Bool = false) -> AgentTask {
            AgentTask(id: "geometry-\(id)", source: "claude-code", title: "project-\(id)", status: status,
                      createdAt: now.addingTimeInterval(-600), updatedAt: now.addingTimeInterval(-300),
                      taskURL: "https://devisland.app/test/\(id)",
                      currentActivity: activity ? AgentToolActivity(tool: "Read", subject: "a.swift", stage: .started) : nil,
                      sessionTitle: AgentSessionTitle(named: "Session \(id)"),
                      latestPrompt: status == .running ? "Prompt for \(id)" : nil)
        }
        let tasks = TaskPresentationPolicy.ordered([
            session("a", .running, activity: true), session("b", .running),
            session("c", .completed), session("d", .completed), session("e", .completed),
        ])
        XCTAssertEqual(try measuredHeight(tasks), 290, accuracy: 2.5)
        // Each further session at rest adds one 40 pt line: no heading
        // stands between rows of different projects.
        let more = TaskPresentationPolicy.ordered(tasks + [session("f", .completed)])
        XCTAssertEqual(try measuredHeight(more) - (try measuredHeight(tasks)), TaskCardMetrics.restingHeight,
                       accuracy: 0.5)
    }

    func testTheUsageStripTakesTheHeadersPlaceWithoutChangingItsHeight() throws {
        // Contract v7.2.78: on a display without a notch the strip stands
        // where the state word stood; beside a notch usage keeps its own row.
        let now = Date.now
        let tasks = TaskPresentationPolicy.ordered([
            AgentTask(id: "geometry-strip", source: "claude-code", title: "app", status: .running,
                      createdAt: now.addingTimeInterval(-600), updatedAt: now, taskURL: "https://devisland.app/test"),
        ])
        let reading = try XCTUnwrap(AgentUsageSnapshot(provider: .claudeCode, observedAt: now, windows: [
            try XCTUnwrap(AgentUsageWindow(kind: .primary, usedPercent: 5, durationMinutes: 300,
                                           resetsAt: now.addingTimeInterval(3_600))),
            try XCTUnwrap(AgentUsageWindow(kind: .secondary, usedPercent: 43, durationMinutes: 10_080,
                                           resetsAt: now.addingTimeInterval(86_400))),
        ]))
        let strip = [UsageHeaderStrip.Provider(id: "claude-code", name: "Claude Code", snapshot: reading,
                                               referenceDate: now)]
        XCTAssertEqual(try measuredHeight(tasks, usageStrip: strip), try measuredHeight(tasks), accuracy: 0.5)
        XCTAssertEqual(Typo.islandUsageNSFont.pointSize, 11)
        XCTAssertTrue(Typo.islandUsageNSFont.isFixedPitch)
        XCTAssertEqual(UsageHeaderStripMetrics.logoSize, 12)
    }

    private func measuredHeight(_ tasks: [AgentTask],
                                usageStrip: [UsageHeaderStrip.Provider]? = nil) throws -> CGFloat {
        final class Measured { var height: CGFloat = 0 }
        let measured = Measured()
        let presentation = IslandPresentationSnapshot(tasks: tasks, pendingActionRequests: [], now: .now)
        let host = NSHostingView(rootView: LocalizedAppRoot(language: .english) {
            NotchPanelView(
                tasks: tasks, manusConnectionStatus: .disconnected, localAgentStatus: .listening,
                apiKeyStatus: .notConfigured, layout: plain, highlightedTask: nil, pendingActionRequests: [],
                onTaskTap: { _ in }, onSettingsTap: {}, onConnectTap: {}, drawsBackdrop: false,
                presentationState: presentation.state, presentationSummary: presentation.summary,
                presentationFamilies: presentation.families, isLive: false, usageStripOverride: usageStrip)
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
}
