import AppKit
import Combine
import QuartzCore
import SwiftUI
import XCTest
@testable import IslandAppLib
import IslandCore

/// What the island's bar ⇄ panel morph puts on screen.
///
/// Two kinds of check, because the first two attempts at this motion were
/// judged by a curve's numbers alone and both were wrong on screen:
///
/// - A filmstrip. `IslandMorphSurface` is drawn at the moments of the
///   expand, with the real panel and the real bar on it, and the pictures
///   are measured. Set `DEV_ISLAND_MORPH_FILMSTRIP_DIR` to keep them as
///   PNGs. Blur is not drawn by this kind of capture; everything else is.
/// - A click, in real time. The surface must actually move through the
///   sizes between bar and panel. From 2026-11-01 to 2026-11-17 it did not:
///   a click snapped the bar to the panel with no frames between.
///   The close is watched the same way, to its last point: its tail is
///   what v7.2.111 changed.
@MainActor
final class IslandMorphFilmstripTests: XCTestCase {
    private let layout = NotchMetrics.Layout(
        hasNotch: false,
        barHeight: 28,
        notchHeight: 0,
        menuBarHeight: 28,
        notchWidth: NotchMetrics.defaultNotchWidth,
        topMargin: 0
    )
    private let canvas = NSSize(
        width: NotchMetrics.panelMaxWidth + 2 * NotchMetrics.shadowPadding,
        height: NotchMetrics.panelMaxHeight + NotchMetrics.shadowPadding
    )
    /// A desktop grey, so the black island has an edge to measure.
    private let desktop: CGFloat = 0.62

    // MARK: - Filmstrip

    func testTheSurfaceGrowsFromTheBarToThePanelAndALittlePast() throws {
        let stage = try makeStage()
        let atBar = try surfaceBounds(try render(stage, progress: 0))
        XCTAssertEqual(atBar.width, stage.compact.width, accuracy: 1.5)
        XCTAssertEqual(atBar.height, stage.compact.height, accuracy: 1.5)

        let atPanel = try surfaceBounds(try render(stage, progress: 1))
        XCTAssertEqual(atPanel.width, stage.panel.width, accuracy: 1.5)
        XCTAssertEqual(atPanel.height, stage.panel.height, accuracy: 1.5)

        // Every moment in between is wider and taller than the one before,
        // up to the panel's edge: it grows, it does not appear.
        var previous = atBar
        for time in stride(from: 0.03, through: Motion.islandMorphInteractiveDelay, by: 0.04) {
            let bounds = try surfaceBounds(try render(stage, progress: progress(at: time)))
            XCTAssertGreaterThan(bounds.width, previous.width, "wider at \(Int(time * 1000)) ms")
            XCTAssertGreaterThan(bounds.height, previous.height, "taller at \(Int(time * 1000)) ms")
            previous = bounds
        }

        // Then past it, by what the spring carries, and it stays inside the
        // room the window keeps around the panel.
        let peak = peakProgress()
        let atPeak = try surfaceBounds(try render(stage, progress: peak.value))
        XCTAssertGreaterThan(atPeak.width, stage.panel.width + 3, "the overshoot is something a person can see")
        XCTAssertGreaterThan(atPeak.height, stage.panel.height + 3)
        XCTAssertLessThan(atPeak.width, canvas.width)
        XCTAssertLessThan(atPeak.height, canvas.height)
    }

    func testThePanelsContentIsNotThereAtTheBarAndIsAllThereBeforeThePanelIs() throws {
        let stage = try makeStage()
        // Below the bar, inside what will be the panel: text is lighter than
        // the surface it sits on.
        func contentInk(_ progress: CGFloat) throws -> Int {
            let bitmap = try render(stage, progress: progress)
            return try lightPixels(bitmap, belowPoint: stage.compact.height + 4)
        }
        XCTAssertEqual(try contentInk(0), 0)
        XCTAssertEqual(try contentInk(IslandBloom.panelFadeStart - 0.02), 0,
                       "the whole task layout is never seen squeezed into the bar")
        let onTheWay = try contentInk(0.75)
        let full = try contentInk(1)
        XCTAssertGreaterThan(onTheWay, 0, "it is arriving while the surface is still opening")
        XCTAssertGreaterThan(full, onTheWay, "and there is more of it at the panel than on the way")
    }

    func testThePanelsContentStaysWhereItRestsWhileTheSurfaceGrows() throws {
        let stage = try makeStage()
        let atRest = try inkOrigin(try render(stage, progress: 1, showsBar: false))
        XCTAssertGreaterThan(atRest.fromTop, 4, "the panel's first line has a margin above it")
        XCTAssertGreaterThan(atRest.fromLeft, 4, "and one beside it")

        // The content never moves or changes size: the surface opens over
        // it. Its first line is as far below the top edge at every moment
        // as it is at rest.
        //
        // Before this was held, the content was centred on the surface: it
        // sat as much as ninety points above the top edge and slid down
        // into place while the surface opened.
        for progress in [0.7, 0.8, 0.9, peakProgress().value] {
            let origin = try inkOrigin(try render(stage, progress: progress, showsBar: false))
            XCTAssertEqual(origin.fromTop, atRest.fromTop, accuracy: 1.5, "top margin at \(progress)")
        }
        // And sideways it stays put too, where the surface is wide enough to
        // show its first column: the margin beside it is the resting one
        // less what the surface has still to open on that side.
        for progress in [0.95, peakProgress().value] {
            let bitmap = try render(stage, progress: progress, showsBar: false)
            let width = try surfaceBounds(bitmap).width
            let origin = try inkOrigin(bitmap)
            XCTAssertEqual(origin.fromLeft, atRest.fromLeft - (stage.panel.width - width) / 2, accuracy: 1.5,
                           "side margin at \(progress)")
        }
    }

    func testThePanelCastsAShadowThatGrowsWithIt() throws {
        let stage = try makeStage()
        /// How much darker than the desktop the frame is just under the
        /// surface's bottom edge, in the middle.
        func shade(_ bitmap: NSBitmapImageRep, below height: CGFloat) throws -> CGFloat {
            let scale = CGFloat(bitmap.pixelsWide) / canvas.width
            let x = bitmap.pixelsWide / 2
            let y = Int((height + 2) * scale)
            // The desktop as this capture drew it, far from the island.
            let open = try luminance(bitmap, 4, bitmap.pixelsHigh - 4)
            return open - (try luminance(bitmap, x, y))
        }

        let bar = try render(stage, progress: 0)
        XCTAssertLessThan(try shade(bar, below: stage.compact.height), 0.02,
                          "the bar is part of the menu bar and casts nothing")

        let panel = try render(stage, progress: 1)
        let atRest = try shade(panel, below: stage.panel.height)
        XCTAssertGreaterThan(atRest, 0.04, "the panel stands off the desktop")

        // Half way open the shadow is under the surface where it is now,
        // not where the panel will be, and it is on its way in. The window's
        // own shadow could do neither: it is computed once and kept.
        let half = try render(stage, progress: 0.5)
        let surface = try surfaceBounds(half)
        let underSurface = try shade(half, below: surface.height)
        XCTAssertGreaterThan(underSurface, 0.01)
        XCTAssertLessThan(underSurface, atRest)
        XCTAssertLessThan(try shade(half, below: stage.panel.height), 0.02)
    }

    func testTheBarsWordsAreGoneBeforeThePanelsContentCanBeReadThroughThem() throws {
        let stage = try makeStage()
        func barInk(_ progress: CGFloat) throws -> Int {
            let bitmap = try render(stage, progress: progress, showsPanel: false)
            // The bar is 194 pt wide since contract v7.2.55 and its light
            // and count sit 13 pt from its ends: the margin that keeps
            // clear of the panel's corners would skip both.
            return try lightPixels(bitmap, belowPoint: 0, cornerMargin: NotchMetrics.syntheticCornerRadius)
        }
        XCTAssertGreaterThan(try barInk(0), 0, "the bar says something at rest")
        XCTAssertEqual(try barInk(IslandBloom.barGoneAt + 0.02), 0)
    }

    /// Liquid Glass thins the open panel's black so the desktop shows
    /// through, and nothing black is left behind the glass, not even the
    /// copy of the outline that casts the shadow. The bar stays the black of
    /// the notch. An offscreen frame has no window server behind it to show
    /// through glass, so this looks at the black thinning out with the glass
    /// layer left out; how the glass looks has to be seen on screen.
    func testLiquidGlassThinsTheOpenPanelsBlackAndLeavesTheBarBlack() throws {
        let stage = try makeStage()
        let glass = IslandGlassStyle(level: .balanced, readability: .standard)
        func centre(_ bitmap: NSBitmapImageRep, height: CGFloat) throws -> CGFloat {
            let scale = CGFloat(bitmap.pixelsWide) / canvas.width
            return try luminance(bitmap, bitmap.pixelsWide / 2, Int(height / 2 * scale))
        }
        let black = try centre(render(stage, progress: 1, showsPanel: false, showsBar: false),
                               height: stage.panel.height)
        let glassy = try centre(render(stage, progress: 1, showsPanel: false, showsBar: false, glass: glass,
                                       drawsGlass: false), height: stage.panel.height)
        // With the glass itself it still draws: offscreen, where nothing is
        // behind the window, macOS draws the dark glass as plain dark.
        _ = try render(stage, progress: 1, showsPanel: false, showsBar: false, glass: glass)
        XCTAssertLessThan(black, 0.02)
        XCTAssertGreaterThan(glassy, black + 0.1, "the desktop shows through the open panel")
        XCTAssertLessThan(glassy, desktop - 0.1, "the panel is still darkened")
        let bar = try centre(render(stage, progress: 0, showsPanel: false, showsBar: false, glass: glass),
                             height: stage.compact.height)
        XCTAssertLessThan(bar, 0.02, "the bar stays as black as the notch")
    }

    /// Contract v7.2.91: Fading Glass leaves the top of the open panel as
    /// black as the black look and lets the desktop through only towards
    /// the bottom edge; the bar stays black. As above, the glass layer is
    /// left out: offscreen there is nothing behind the window to show.
    func testFadingGlassKeepsTheTopBlackAndThinsTowardsTheBottomEdge() throws {
        let stage = try makeStage()
        let glass = IslandGlassStyle(level: .balanced, readability: .standard, fades: true)
        func column(_ bitmap: NSBitmapImageRep, at y: CGFloat) throws -> CGFloat {
            let scale = CGFloat(bitmap.pixelsWide) / canvas.width
            return try luminance(bitmap, bitmap.pixelsWide / 2, Int(y * scale))
        }
        let open = try render(stage, progress: 1, showsPanel: false, showsBar: false, glass: glass, drawsGlass: false)
        let height = stage.panel.height
        let fade = CGFloat(glass.fadeHeight(panelHeight: Double(height)))
        XCTAssertLessThan(try column(open, at: 12), 0.02, "the top is black")
        XCTAssertLessThan(try column(open, at: height - fade - 6), 0.02, "black down to where the fade starts")
        let middle = try column(open, at: height - fade / 2)
        let low = try column(open, at: height - 6)
        XCTAssertGreaterThan(middle, 0.03, "the fade has begun")
        XCTAssertGreaterThan(low, middle + 0.1, "it thins towards the bottom edge")
        XCTAssertLessThan(low, desktop, "never clear")
        // With the glass and its edge light it still draws.
        _ = try render(stage, progress: 1, showsPanel: false, showsBar: false, glass: glass)
        _ = try render(stage, progress: 0.5, glass: glass)
        let bar = try render(stage, progress: 0, showsPanel: false, showsBar: false, glass: glass)
        XCTAssertLessThan(try column(bar, at: stage.compact.height / 2), 0.02, "the bar stays as black as the notch")
    }

    /// Contract v7.2.92: the fade and the light on the edge belong to the
    /// surface, not to the panel's content. The content is at its resting
    /// size through the whole morph; laid out against it, the fade sat where
    /// the open panel ends and the growing surface was plain black until
    /// its edge reached that place. On the owner's screen that read as two
    /// or three layers arriving one after another.
    func testFadingGlassRidesTheSurfacesBottomEdgeWhileItOpens() throws {
        let stage = try makeStage()
        let glass = IslandGlassStyle(level: .balanced, readability: .standard, fades: true)
        func column(_ bitmap: NSBitmapImageRep, at y: CGFloat) throws -> CGFloat {
            let scale = CGFloat(bitmap.pixelsWide) / canvas.width
            return try luminance(bitmap, bitmap.pixelsWide / 2, Int(y * scale))
        }
        let open = try render(stage, progress: 1, showsPanel: false, showsBar: false, glass: glass, drawsGlass: false)
        let through = try column(open, at: stage.panel.height - 6)

        for progress in [CGFloat(0.4), 0.6, 0.8] {
            let surface = stage.compact.interpolated(to: stage.panel, fraction: progress)
            let plain = try render(stage, progress: progress, showsPanel: false, showsBar: false,
                                   glass: glass, drawsGlass: false)
            XCTAssertLessThan(try column(plain, at: 8), 0.02, "the top is black at \(progress)")
            // As open as the surface is, so much of the fade's see-through.
            let low = try column(plain, at: surface.height - 6)
            XCTAssertEqual(low, through * progress, accuracy: through * 0.2,
                           "the bottom edge is as see-through as the surface is open, at \(progress)")

            let lit = try render(stage, progress: progress, showsPanel: false, showsBar: false, glass: glass)
            XCTAssertGreaterThan(
                try column(lit, at: surface.height - 1.5), try column(plain, at: surface.height - 1.5) + 0.08,
                "the light is on the edge the surface has at \(progress)")
        }
    }

    /// Fading Glass on screen, where there is something behind the window
    /// for the glass to show. Opt-in: two windows of the test's own appear
    /// for a few seconds, a drawn backdrop and the open panel over it, first
    /// without the keyboard and then, if macOS lets the test take it,
    /// holding it. Only the backdrop's area of the screen is captured.
    /// Without the keyboard the desktop shows sharp through the fade; with
    /// it the system's glass is there, and macOS bends what is behind.
    func testShowFadingGlassOnScreenWhenAsked() throws {
        guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_GLASS_ONSCREEN_PATH"], !path.isEmpty else {
            throw XCTSkip("Set DEV_ISLAND_GLASS_ONSCREEN_PATH to show the panel on screen and capture it.")
        }
        guard let screen = NSScreen.screens.first else { throw XCTSkip("No screen to show it on.") }
        // As the app draws the look: with its fixed line (contract v7.2.93).
        let stage = try makeStage(footer: true)
        let glass = IslandGlassStyle(level: .balanced, readability: .standard, fades: true)
        let size = NSSize(width: canvas.width, height: stage.panel.height + 110)
        let frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2,
                           width: size.width, height: size.height)

        let backdrop = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        backdrop.contentView = NSHostingView(rootView: GlassProofBackdrop().frame(width: size.width, height: size.height))
        // Above any floating panel of another app, for the seconds it shows.
        backdrop.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 20)
        backdrop.orderFrontRegardless()

        let panel = GlassProofPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 21)
        panel.contentView = NSHostingView(rootView: VStack(spacing: 0) {
            IslandMorphSurface(
                surface: stage.panel, compact: stage.compact, progress: 1, showsBar: false, glass: glass
            ) {
                panelView(tasks: stage.tasks, presentation: stage.presentation, footer: true)
            } bar: {
                EmptyView()
            }
            Spacer(minLength: 0)
        }
        .frame(width: size.width, height: size.height)
        .transaction { $0.animation = nil })
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); backdrop.orderOut(nil) }

        func capture(_ name: String) throws {
            RunLoop.main.run(until: Date().addingTimeInterval(2.5))
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = [
                "-x", "-R",
                "\(Int(frame.minX)),\(Int(screen.frame.height - frame.maxY)),\(Int(frame.width)),\(Int(frame.height))",
                "\(path)-\(name).png",
            ]
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
        }
        XCTAssertFalse(panel.isKeyWindow)
        try capture("resting")
        // A non-activating panel can hold the keyboard while its app is
        // not in front, which is how the island holds it: ask for that
        // first. Activation is a request macOS grants or refuses, and a
        // test run from the command line is often refused, so the second
        // capture is only taken when the panel did get the keyboard.
        NSApplication.shared.setActivationPolicy(.accessory)
        for _ in 0..<6 where !panel.isKeyWindow {
            panel.makeKeyAndOrderFront(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        }
        for _ in 0..<10 where !panel.isKeyWindow {
            NSApplication.shared.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        }
        guard panel.isKeyWindow else {
            throw XCTSkip("Captured without the keyboard only: macOS did not let this process take it.")
        }
        try capture("keyboard")
    }

    func testWriteTheFilmstripWhenAsked() throws {
        guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_MORPH_FILMSTRIP_DIR"], !path.isEmpty else {
            throw XCTSkip("Set DEV_ISLAND_MORPH_FILMSTRIP_DIR to write the frames.")
        }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stage = try makeStage()
        let peak = peakProgress()
        let moments: [(label: String, time: Double)] = [
            ("000", 0), ("040", 0.04), ("080", 0.08), ("120", 0.12), ("160", 0.16),
            ("200", 0.20), ("250", 0.25), ("300", 0.30), ("350", 0.35),
            (String(format: "%03d-peak", Int(peak.time * 1000)), peak.time),
            (String(format: "%03d-rest", Int(Motion.islandMorphDuration * 1000)), Motion.islandMorphDuration),
        ]
        var report = "time_ms,progress,width,height,panel_opacity,panel_blur,bar_opacity\n"
        for moment in moments {
            let value = progress(at: moment.time)
            let bitmap = try render(stage, progress: value)
            let bounds = try surfaceBounds(bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: directory.appendingPathComponent("expand-\(moment.label)ms.png"), options: .atomic)
            report += String(
                format: "%.0f,%.4f,%.1f,%.1f,%.2f,%.1f,%.2f\n",
                moment.time * 1000, value, bounds.width, bounds.height,
                IslandBloom.panelOpacity(progress: value),
                IslandBloom.panelBlur(progress: value),
                IslandBloom.barOpacity(progress: value)
            )
        }
        try report.write(to: directory.appendingPathComponent("expand.csv"), atomically: true, encoding: .utf8)
    }

    // MARK: - A click, in real time

    func testAClickThatAlsoClearsTheHoverStillGrowsTheSurface() throws {
        guard !Motion.systemPrefersReducedMotion else {
            throw XCTSkip("Reduce Motion is on: the island is meant to change without moving.")
        }
        // First, that animations tick at all here (they do not while the
        // display sleeps). Without that the test below would prove nothing.
        let control = try record(hover: false)
        guard control.between >= 3 else {
            throw XCTSkip("Animations are not being stepped in this session (\(control.between) in-between frames).")
        }

        // The pointer is over the bar, as it is for every click: the click
        // clears the hover widening in the same update that opens the panel.
        let click = try record(hover: true)
        XCTAssertGreaterThanOrEqual(
            click.between, 3,
            "the surface went from bar to panel with nothing in between: the morph is not animating"
        )
        XCTAssertGreaterThan(click.peak, 1.005, "and it is on the island's spring, which runs past the panel's edge")
    }

    // MARK: - A close, in real time

    /// The close's tail (contract v7.2.111) is the part a curve's numbers
    /// cannot vouch for: whether the surface is still being stepped towards
    /// the bar after the bar answers, or was cut off there.
    func testTheCloseRunsItsWholeTailToTheBar() throws {
        guard !Motion.systemPrefersReducedMotion else {
            throw XCTSkip("Reduce Motion is on: the island is meant to change without moving.")
        }
        let frames = try recordClose()
        // 0 at the panel, 1 at the bar.
        let closed = frames.map { (time: $0.time, value: 1 - Double($0.progress)) }
        let between = Set(closed.filter { $0.value > 0.05 && $0.value < 0.95 }.map { Int($0.value * 200) }).count
        guard between >= 3 else {
            throw XCTSkip("Animations are not being stepped in this session (\(between) in-between frames).")
        }
        if let path = ProcessInfo.processInfo.environment["DEV_ISLAND_MORPH_FILMSTRIP_DIR"], !path.isEmpty {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var report = "ms after the close began,closed,the collapse spring at that time\n"
            for frame in closed {
                let spring = Motion.islandCollapseSpring.value(target: 1.0, initialVelocity: 0.0, time: frame.time)
                report += String(format: "%.1f,%.4f,%.4f\n", frame.time * 1000, frame.value, spring)
            }
            try report.write(to: directory.appendingPathComponent("close-realtime.csv"), atomically: true, encoding: .utf8)
        }

        // It never runs past the bar, and never turns back towards the panel.
        XCTAssertLessThanOrEqual(try XCTUnwrap(closed.map(\.value).max()), 1.0005)
        for (earlier, later) in zip(closed, closed.dropFirst()) {
            XCTAssertGreaterThanOrEqual(later.value, earlier.value - 0.0005, "at \(later.time)")
        }

        // The tail runs: the surface is still on its way after the bar has
        // begun to answer, and it does get there.
        let answers = Motion.islandCollapseInteractiveDelay
        let stillClosing = closed.filter { $0.time > answers + 0.02 && $0.value < 0.999 }
        XCTAssertGreaterThanOrEqual(stillClosing.count, 2, "the surface was at the bar as soon as the bar answered: no tail")
        XCTAssertEqual(try XCTUnwrap(closed.last).value, 1, accuracy: 0.0035)

        // And it is the collapse's own spring. Measured from half-way, so
        // that a frame's delay before the first step does not count: how
        // long until it is 90, 95 and 98 % closed. The critically damped
        // spring this replaced is 34 ms sooner at the last of them.
        func reached(_ level: Double, in samples: [(time: Double, value: Double)]) throws -> Double {
            let index = try XCTUnwrap(samples.firstIndex { $0.value >= level }, "\(level) was never reached")
            guard index > 0 else { return samples[index].time }
            let before = samples[index - 1], after = samples[index]
            guard after.value > before.value else { return after.time }
            return before.time + (level - before.value) / (after.value - before.value) * (after.time - before.time)
        }
        let spring = stride(from: 0.0, through: 1.5, by: 1.0 / 2000).map {
            (time: $0, value: Motion.islandCollapseSpring.value(target: 1.0, initialVelocity: 0.0, time: $0))
        }
        let half = try reached(0.5, in: closed)
        let springHalf = try reached(0.5, in: spring)
        for level in [0.9, 0.95, 0.98] {
            XCTAssertEqual(
                try reached(level, in: closed) - half,
                try reached(level, in: spring) - springHalf,
                accuracy: 0.02,
                "\(level) of the way, after half-way"
            )
        }
    }

    // MARK: - Stage

    private struct Stage {
        var compact: IslandOutline
        var panel: IslandOutline
        var tasks: [AgentTask]
        var presentation: IslandPresentationSnapshot
    }

    private func makeStage(footer: Bool = false) throws -> Stage {
        AgentBrand.resourceDirectoryOverride = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let demo = WelcomeDemoContent.demo(beat: .working, language: .english)
        let tasks = TaskPresentationPolicy.ordered(demo.tasks)
        let presentation = IslandPresentationSnapshot(tasks: tasks, pendingActionRequests: [], now: .now)
        let panelWidth = NotchMetrics.panelWidth(for: layout)

        // The height the panel reports for itself, read the way the island
        // reads it.
        final class Measured { var height: CGFloat = 0 }
        let measured = Measured()
        let measuring = NSHostingView(rootView: LocalizedAppRoot(language: .english) {
            panelView(tasks: tasks, presentation: presentation, footer: footer)
                .onPreferenceChange(PanelContentHeightKey.self) { measured.height = $0 }
        })
        measuring.frame = NSRect(origin: .zero, size: canvas)
        let measuringWindow = NSWindow(contentRect: measuring.frame, styleMask: .borderless, backing: .buffered, defer: false)
        measuringWindow.isReleasedWhenClosed = false
        measuringWindow.contentView = measuring
        measuring.layoutSubtreeIfNeeded()
        measuring.displayIfNeeded()
        measuringWindow.contentView = nil
        measuringWindow.close()
        let content = measured.height
        XCTAssertGreaterThan(content, 60, "the example panel has something in it")

        return Stage(
            compact: IslandOutline(
                width: layout.collapsedWidth(showsSession: true),
                height: layout.barHeight,
                cornerRadius: NotchMetrics.syntheticCornerRadius
            ),
            panel: IslandOutline(
                width: panelWidth,
                height: NotchMetrics.panelHeight(forContentHeight: content),
                cornerRadius: NotchMetrics.panelCornerRadius
            ),
            tasks: tasks,
            presentation: presentation
        )
    }

    private func panelView(tasks: [AgentTask], presentation: IslandPresentationSnapshot,
                           footer: Bool = false) -> some View {
        NotchPanelView(
            tasks: tasks,
            manusConnectionStatus: .disconnected,
            localAgentStatus: .listening,
            apiKeyStatus: .notConfigured,
            layout: layout,
            highlightedTask: nil,
            pendingActionRequests: [],
            onTaskTap: { _ in },
            onSettingsTap: {},
            onConnectTap: {},
            drawsBackdrop: false,
            presentationState: presentation.state,
            presentationSummary: presentation.summary,
            presentationFamilies: presentation.families,
            isLive: false,
            showsFooter: footer
        )
    }

    private func progress(at time: Double) -> CGFloat {
        CGFloat(Motion.islandMorphSpring.value(target: 1.0, initialVelocity: 0.0, time: time))
    }

    private func peakProgress() -> (time: Double, value: CGFloat) {
        var best = (time: 0.0, value: CGFloat(0))
        for step in 0...1500 {
            let time = Double(step) / 1000
            let value = progress(at: time)
            if value > best.value { best = (time, value) }
        }
        return best
    }

    /// One frame of the expand: every value the animation would be
    /// interpolating, given outright.
    private func render(
        _ stage: Stage,
        progress: CGFloat,
        showsPanel: Bool = true,
        showsBar: Bool = true,
        glass: IslandGlassStyle? = nil,
        drawsGlass: Bool = true
    ) throws -> NSBitmapImageRep {
        let frame = VStack(spacing: 0) {
            IslandMorphSurface(
                surface: stage.compact.interpolated(to: stage.panel, fraction: progress),
                compact: stage.compact,
                progress: progress,
                showsBar: showsBar,
                barProgress: progress,
                glass: glass,
                drawsGlass: drawsGlass
            ) {
                if showsPanel {
                    panelView(tasks: stage.tasks, presentation: stage.presentation)
                } else {
                    Color.clear.frame(width: stage.panel.width, height: stage.panel.height)
                }
            } bar: {
                NotchBarView(
                    state: stage.presentation.state,
                    summary: stage.presentation.summary,
                    title: stage.presentation.primaryTask?.title ?? "",
                    source: stage.presentation.primaryTask?.source,
                    layout: layout,
                    showsContent: true,
                    drawsBackdrop: false,
                    liveIsAnimated: false
                )
            }
            Spacer(minLength: 0)
        }
        .frame(width: canvas.width, height: canvas.height)
        .background(Color(white: desktop))
        .transaction { $0.animation = nil }

        _ = NSApplication.shared
        let host = NSHostingView(rootView: LocalizedAppRoot(language: .english) { frame })
        host.frame = NSRect(origin: .zero, size: canvas)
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

    // MARK: - Reading a frame

    private func luminance(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int) throws -> CGFloat {
        let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
        return 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
    }

    /// The island's extent in points: everything clearly darker than the
    /// desktop behind it, read along the top row and down the middle.
    private func surfaceBounds(_ bitmap: NSBitmapImageRep) throws -> CGSize {
        let scale = CGFloat(bitmap.pixelsWide) / canvas.width
        let dark = desktop * 0.5
        // Width, two pixels under the top edge, where no corner rounds it.
        let row = 2
        var left = bitmap.pixelsWide
        var right = -1
        for x in 0..<bitmap.pixelsWide where try luminance(bitmap, x, row) < dark {
            left = min(left, x)
            right = max(right, x)
        }
        XCTAssertGreaterThanOrEqual(right, left, "there is an island in the frame")
        // Height, down the left third, clear of the centred words.
        let column = left + max((right - left) / 6, 1)
        var bottom = -1
        for y in 0..<bitmap.pixelsHigh where try luminance(bitmap, column, y) < dark {
            bottom = max(bottom, y)
        }
        return CGSize(width: CGFloat(right - left + 1) / scale, height: CGFloat(bottom + 1) / scale)
    }

    /// How much of the frame is lighter than any surface the island has:
    /// its words and marks.
    private func lightPixels(_ bitmap: NSBitmapImageRep, belowPoint top: CGFloat,
                             cornerMargin: CGFloat = NotchMetrics.panelCornerRadius + 4) throws -> Int {
        let scale = CGFloat(bitmap.pixelsWide) / canvas.width
        let bounds = try surfaceBounds(bitmap)
        // Clear of the round bottom corners, where the desktop shows and
        // the edge is anti-aliased into every grey between.
        let corner = cornerMargin
        let left = Int(((canvas.width - bounds.width) / 2 + corner) * scale)
        let right = Int(((canvas.width + bounds.width) / 2 - corner) * scale)
        let bottom = Int((bounds.height - 3) * scale)
        var count = 0
        var y = Int(top * scale)
        while y < bottom {
            var x = left
            while x < right {
                let value = try luminance(bitmap, x, y)
                // Lighter than graphite, and not the desktop showing at a corner.
                if value > 0.30, abs(value - desktop) > 0.06 { count += 1 }
                x += 2
            }
            y += 2
        }
        return count
    }

    /// Where the island's first words start, in points from the surface's
    /// top edge and from its left edge.
    private func inkOrigin(_ bitmap: NSBitmapImageRep) throws -> (fromTop: CGFloat, fromLeft: CGFloat) {
        let scale = CGFloat(bitmap.pixelsWide) / canvas.width
        let bounds = try surfaceBounds(bitmap)
        let left = Int((canvas.width - bounds.width) / 2 * scale)
        let right = Int((canvas.width + bounds.width) / 2 * scale)
        let bottom = Int((bounds.height - NotchMetrics.panelCornerRadius - 4) * scale)
        var firstRow: Int?
        var firstColumn: Int?
        for y in 1..<max(bottom, 2) {
            for x in (left + 2)..<(right - 2) where try luminance(bitmap, x, y) > 0.45 {
                if firstRow == nil { firstRow = y }
                firstColumn = min(firstColumn ?? x, x)
            }
        }
        let row = try XCTUnwrap(firstRow, "there are words on the surface")
        let column = try XCTUnwrap(firstColumn)
        return (CGFloat(row) / scale, CGFloat(column - left) / scale)
    }

    // MARK: - Recording a click

    private func record(hover: Bool) throws -> (between: Int, peak: CGFloat) {
        _ = NSApplication.shared
        let coordinator = IslandCoordinator()
        let recorder = MorphRecorder()
        let click = PassthroughSubject<Void, Never>()
        let host = NSHostingView(rootView: IslandClickHarness(
            coordinator: coordinator,
            recorder: recorder,
            click: click,
            isHovering: hover
        ))
        host.frame = NSRect(origin: .zero, size: canvas)
        let window = NSWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: canvas.width, height: canvas.height),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer {
            coordinator.collapse()
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        spin(0.25)
        recorder.reset()
        click.send()
        spin(Motion.islandMorphDuration + 0.3)
        let between = Set(recorder.values.filter { $0 > 0.05 && $0 < 0.95 }.map { Int($0 * 200) }).count
        return (between, recorder.values.max() ?? 0)
    }

    /// Opens the island as a click does, lets it rest, closes it as the
    /// coordinator does, and returns every step the surface was given:
    /// seconds since the close began, and the morph's progress (1 is the
    /// panel, 0 is the bar).
    private func recordClose() throws -> [(time: TimeInterval, progress: CGFloat)] {
        _ = NSApplication.shared
        let coordinator = IslandCoordinator()
        let recorder = MorphRecorder()
        let click = PassthroughSubject<Void, Never>()
        let host = NSHostingView(rootView: IslandClickHarness(
            coordinator: coordinator,
            recorder: recorder,
            click: click,
            isHovering: false
        ))
        host.frame = NSRect(origin: .zero, size: canvas)
        let window = NSWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: canvas.width, height: canvas.height),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer {
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        spin(0.25)
        click.send()
        spin(Motion.islandMorphDuration + 0.4)
        recorder.reset()
        let began = CACurrentMediaTime()
        coordinator.collapse()
        spin(Motion.islandCollapseDuration + 0.5)
        return zip(recorder.times, recorder.values).map { (time: $0 - began, progress: $1) }
    }

    private func spin(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005))
        }
    }
}

private final class MorphRecorder {
    var values: [CGFloat] = []
    /// When each value was handed over, on the animation clock's time base.
    var times: [CFTimeInterval] = []

    func reset() {
        values.removeAll()
        times.removeAll()
    }
}

/// Sits where the panel's content sits, so it is given whatever
/// transaction the surface is given. It is only ever stepped through
/// in-between values when that transaction animates.
private struct MorphWitness: ViewModifier, Animatable {
    var progress: CGFloat
    let recorder: MorphRecorder

    var animatableData: CGFloat {
        get { progress }
        set {
            progress = newValue
            recorder.values.append(newValue)
            recorder.times.append(CACurrentMediaTime())
        }
    }

    func body(content: Content) -> some View {
        // Drawn the same at every value; the setter is what is watched.
        content.opacity(1 - Double(min(max(progress, 0), 1)) * 0.001)
    }
}

/// The root view's wiring, with nothing of the store in it: the hover
/// state, the click that clears it and opens the island, and the
/// compact-resize rule above the surface.
private struct IslandClickHarness: View {
    let coordinator: IslandCoordinator
    let recorder: MorphRecorder
    let click: PassthroughSubject<Void, Never>
    @State var isHovering: Bool

    var body: some View {
        let expanded = coordinator.mode == .expanded
        let compact = IslandOutline(
            width: isHovering ? 272 : 260,
            height: isHovering ? 30 : 28,
            cornerRadius: NotchMetrics.syntheticCornerRadius
        )
        let panel = IslandOutline(width: 420, height: 300, cornerRadius: NotchMetrics.panelCornerRadius)
        VStack(spacing: 0) {
            IslandMorphSurface(
                surface: expanded ? panel : compact,
                compact: compact,
                progress: expanded ? 1 : 0,
                showsBar: !expanded
            ) {
                Color.clear
                    .frame(width: panel.width, height: panel.height)
                    .modifier(MorphWitness(progress: expanded ? 1 : 0, recorder: recorder))
            } bar: {
                Color.clear
            }
            .islandCompactResize(following: compact, isCompact: !expanded, moves: true)
            Spacer(minLength: 0)
        }
        .onReceive(click) {
            // IslandRootView.handleTap.
            withAnimation(IslandCoordinator.modeAnimation) {
                isHovering = false
            }
            coordinator.expandFromPointer()
        }
    }
}

/// The panel of `testShowFadingGlassOnScreenWhenAsked`: it can hold the
/// keyboard, as the island does after a click into it.
private final class GlassProofPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// A desktop drawn for `testShowFadingGlassOnScreenWhenAsked`: light and
/// dark shapes with straight lines across them, so glass that bends what is
/// behind it can be told from glass that only blurs.
private struct GlassProofBackdrop: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: [Color(red: 0.74, green: 0.69, blue: 0.54), Color(red: 0.90, green: 0.86, blue: 0.74)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            let tones: [Color] = [
                Color(red: 0.16, green: 0.14, blue: 0.09), Color(red: 0.70, green: 0.64, blue: 0.47),
                Color(red: 0.97, green: 0.95, blue: 0.86),
            ]
            var x: CGFloat = 14
            var index = 0
            while x < size.width {
                let width: CGFloat = [46, 70, 58, 82][index % 4]
                let top = size.height * [0.42, 0.62, 0.30, 0.74, 0.52][index % 5]
                let shape = Path(roundedRect: CGRect(x: x, y: top, width: width, height: size.height),
                                 cornerRadius: width / 2)
                context.fill(shape, with: .color(tones[index % 3]))
                x += width + 12
                index += 1
            }
            var lines = Path()
            var y: CGFloat = 10
            while y < size.height {
                lines.move(to: CGPoint(x: 0, y: y))
                lines.addLine(to: CGPoint(x: size.width, y: y))
                y += 24
            }
            context.stroke(lines, with: .color(.black.opacity(0.3)), lineWidth: 1)
        }
    }
}
