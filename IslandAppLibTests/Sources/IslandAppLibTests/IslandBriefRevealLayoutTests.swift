import AppKit
import IslandCore
import SwiftUI
import XCTest
@testable import IslandAppLib

/// A brief reveal shows one session, and the panel is as tall as that one
/// row needs: the island must not open to the full list's height and leave
/// the rest black.
@MainActor
final class IslandBriefRevealLayoutTests: XCTestCase {
    private let layout = NotchMetrics.Layout(
        hasNotch: false,
        barHeight: 30,
        notchHeight: 0,
        menuBarHeight: 30,
        notchWidth: NotchMetrics.defaultNotchWidth,
        topMargin: 0
    )

    @Observable final class Focus { var session: TaskIdentity? }

    private func sessions() -> [AgentTask] {
        (1...4).map { index in
            AgentTask(id: "session-\(index)", source: index == 1 ? "codex" : "claude-code",
                      title: "Session number \(index)", status: index == 1 ? .failed : .running,
                      createdAt: .now, updatedAt: .now, taskURL: "file:///tmp/project-\(index)")
        }
    }

    func testThePanelShrinksToTheOneSessionAndGrowsBack() throws {
        AgentBrand.resourceDirectoryOverride = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let tasks = TaskPresentationPolicy.ordered(sessions())
        let presentation = IslandPresentationSnapshot(tasks: tasks, pendingActionRequests: [], now: .now)
        let focus = Focus()
        final class Measured { var height: CGFloat = 0 }
        let measured = Measured()
        let layout = layout

        struct Host: View {
            let focus: Focus
            let tasks: [AgentTask]
            let presentation: IslandPresentationSnapshot
            let layout: NotchMetrics.Layout
            var body: some View {
                NotchPanelView(
                    tasks: tasks,
                    manusConnectionStatus: .disconnected,
                    localAgentStatus: .listening,
                    apiKeyStatus: .notConfigured,
                    layout: layout,
                    highlightedTask: focus.session,
                    pendingActionRequests: [],
                    onTaskTap: { _ in },
                    onSettingsTap: {},
                    onConnectTap: {},
                    drawsBackdrop: false,
                    presentationState: presentation.state,
                    presentationSummary: presentation.summary,
                    presentationFamilies: presentation.families,
                    resultFocus: focus.session,
                    isLive: false
                )
            }
        }

        let hosting = NSHostingView(rootView: LocalizedAppRoot(language: .english) {
            Host(focus: focus, tasks: tasks, presentation: presentation, layout: layout)
                .onPreferenceChange(PanelContentHeightKey.self) { measured.height = $0 }
        })
        hosting.frame = NSRect(x: 0, y: 0, width: NotchMetrics.panelWidth(for: layout), height: 600)
        let window = NSWindow(contentRect: hosting.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        defer { window.contentView = nil; window.close() }

        func settle() {
            for _ in 0..<4 {
                hosting.layoutSubtreeIfNeeded()
                hosting.displayIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
        }

        settle()
        let full = measured.height
        XCTAssertGreaterThan(full, 200, "four sessions make a tall list")

        focus.session = tasks.first { $0.status == .failed }?.identity
        settle()
        let focused = measured.height
        XCTAssertLessThan(focused, full - 80,
                          "the panel is as tall as the one row and the Show all row, not as the list it replaced")

        focus.session = nil
        settle()
        XCTAssertEqual(measured.height, full, accuracy: 2, "any other open shows the full list at its own height")
    }
}
