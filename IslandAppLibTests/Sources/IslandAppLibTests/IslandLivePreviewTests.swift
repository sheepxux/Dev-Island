import AppKit
import SwiftUI
import XCTest
@testable import IslandAppLib
@testable import IslandCore

/// Contract v7.2.97: Settings has a Display pane, and at its top the island
/// as it is now over the desktop picture, where Vibe Island has its own
/// (seen hands-on on 1.0.56 and 1.0.57).
@MainActor
final class IslandLivePreviewTests: XCTestCase {
    func testDisplayIsAPaneOfItsOwnAfterNotifications() {
        let panes = SettingsPane.allCases
        let index = try? XCTUnwrap(panes.firstIndex(of: .display))
        XCTAssertEqual(index.map { panes[$0 - 1] }, .notifications, "where Vibe Island has it")
        XCTAssertEqual(SettingsPane.display.title(language: .english), "Display")
        XCTAssertEqual(SettingsPane.display.title(language: .simplifiedChinese), "显示")
        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            XCTAssertFalse(SettingsPane.display.detail(language: language).isEmpty)
            XCTAssertFalse(L10n.string("Live preview of the island", language: language).isEmpty)
        }
        XCTAssertNotNil(NSImage(systemSymbolName: SettingsPane.display.symbolName, accessibilityDescription: nil))
    }

    func testTheBarIsBuiltFromTheSnapshotItIsGiven() {
        let snapshot = running(3)
        let onIsland = snapshot.bar(drawsBackdrop: false, liveIsAnimated: false, liveAccessibilityLabel: "Thinking")
        XCTAssertEqual(onIsland.state, .running)
        XCTAssertEqual(onIsland.summary, snapshot.summary)
        XCTAssertEqual(onIsland.bandWidth, snapshot.bandWidth)
        XCTAssertEqual(onIsland.centerStatus, "Thinking")
        XCTAssertFalse(onIsland.drawsBackdrop, "the island draws it on its own surface")
        XCTAssertTrue(snapshot.bar(drawsBackdrop: true, liveIsAnimated: true).drawsBackdrop,
                      "the preview lets the bar draw its own black")

        let idle = IslandBarSnapshot.idle(layout: layout)
        XCTAssertEqual(idle.state, .idle)
        XCTAssertEqual(idle.summary.total, 0)
        XCTAssertNotEqual(idle, snapshot)
    }

    func testThePreviewShowsTheIslandAtTheTopOfTheDesktopPicture() throws {
        let width: CGFloat = 480
        let picture = try XCTUnwrap(solid(NSColor(calibratedRed: 0.9, green: 0.9, blue: 0.9, alpha: 1)))
        let idle = try render(IslandLivePreview(snapshotOverride: .idle(layout: layout),
                                                wallpaperOverride: .some(picture)), width: width)
        let live = try render(IslandLivePreview(snapshotOverride: running(3), wallpaperOverride: .some(picture)),
                              width: width)
        // The island's black, hanging from the top edge in the middle.
        XCTAssertLessThan(try luminance(live, x: width / 2, y: 4), 0.1)
        XCTAssertLessThan(try luminance(idle, x: width / 2, y: 4), 0.1)
        // The desktop picture everywhere else.
        XCTAssertGreaterThan(try luminance(live, x: 20, y: 60), 0.7)
        XCTAssertGreaterThan(try luminance(live, x: width / 2, y: IslandLivePreview.height - 10), 0.7)
        // What the island says changes what the preview shows.
        XCTAssertGreaterThan(try differing(idle, live), 40)
        XCTAssertGreaterThan(try differing(live, try render(
            IslandLivePreview(snapshotOverride: running(12), wallpaperOverride: .some(picture)), width: width)), 10)
        // Without a picture it still draws: the fallback is not black.
        let plain = try render(IslandLivePreview(snapshotOverride: running(3), wallpaperOverride: .some(nil)),
                               width: width)
        XCTAssertGreaterThan(try luminance(plain, x: 20, y: 60), 0.25)
    }

    func testTheDesktopPictureIsReducedAndAFolderIsNotAPicture() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("IslandLivePreviewTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("picture.png")
        let large = try XCTUnwrap(solid(.systemTeal, size: 2_400))
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: large).representation(using: .png, properties: [:]))
        try png.write(to: file)

        let thumbnail = try XCTUnwrap(IslandWallpaper.thumbnail(at: file, maxPixelSize: 600))
        XCTAssertLessThanOrEqual(max(thumbnail.width, thumbnail.height), 600)
        XCTAssertNil(IslandWallpaper.thumbnail(at: directory), "a folder of pictures is not one picture")
        XCTAssertNil(IslandWallpaper.thumbnail(at: directory.appendingPathComponent("missing.heic")))
        XCTAssertNil(IslandWallpaper.thumbnail(at: URL(string: "https://example.com/picture.png")!),
                     "only a file on this Mac is read")
    }

    /// Opt-in: the Display pane as the app shows it, with this Mac's own
    /// desktop picture, written to `DEV_ISLAND_DISPLAY_PANE_PATH`.
    func testWriteTheDisplayPaneWhenAsked() throws {
        guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_DISPLAY_PANE_PATH"], !path.isEmpty else {
            throw XCTSkip("Set DEV_ISLAND_DISPLAY_PANE_PATH to write the pane.")
        }
        let before = IslandBarMirror.shared.snapshot
        IslandBarMirror.shared.snapshot = running(3)
        defer { IslandBarMirror.shared.snapshot = before }
        let size = NSSize(width: 720, height: 560)
        let host = NSHostingView(rootView: LocalizedAppRoot(language: .simplifiedChinese) {
            SettingsView(previewStore: TaskStore.presentationFixture(), initialPane: .display)
                .frame(width: size.width, height: size.height)
        })
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        // The desktop picture is read off the main thread.
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }

    // MARK: - Helpers

    private let layout = NotchMetrics.Layout(
        hasNotch: false, barHeight: 28, notchHeight: 0, menuBarHeight: 28,
        notchWidth: NotchMetrics.defaultNotchWidth, topMargin: 0)

    private func running(_ count: Int) -> IslandBarSnapshot {
        IslandBarSnapshot(
            state: .running, summary: TaskStatusSummary(running: count), title: "Running", attentionCount: 0,
            source: "claude-code", layout: layout, bandWidth: layout.collapsedWidth(showsSession: true),
            liveTint: .thinking, liveIsCompacting: false, centerStatus: "Thinking", resultMark: nil)
    }

    private func solid(_ color: NSColor, size: Int = 64) -> CGImage? {
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.setFillColor(color.usingColorSpace(.deviceRGB)?.cgColor ?? NSColor.gray.cgColor)
        context?.fill(CGRect(x: 0, y: 0, width: size, height: size))
        return context?.makeImage()
    }

    private func render(_ preview: IslandLivePreview, width: CGFloat) throws -> NSBitmapImageRep {
        let size = NSSize(width: width, height: IslandLivePreview.height)
        let host = NSHostingView(rootView: LocalizedAppRoot(language: .english) {
            preview.frame(width: size.width, height: size.height)
        })
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap
    }

    private func luminance(_ bitmap: NSBitmapImageRep, x: CGFloat, y: CGFloat) throws -> CGFloat {
        let scale = CGFloat(bitmap.pixelsWide) / bitmap.size.width
        let color = try XCTUnwrap(bitmap.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB))
        return 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
    }

    private func differing(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) throws -> Int {
        XCTAssertEqual(a.pixelsWide, b.pixelsWide)
        var count = 0
        for y in stride(from: 0, to: min(a.pixelsHigh, b.pixelsHigh), by: 2) {
            for x in stride(from: 0, to: min(a.pixelsWide, b.pixelsWide), by: 2) {
                let p = try XCTUnwrap(a.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                let q = try XCTUnwrap(b.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                if abs(p.redComponent - q.redComponent) + abs(p.greenComponent - q.greenComponent)
                    + abs(p.blueComponent - q.blueComponent) > 0.3 { count += 1 }
            }
        }
        return count
    }
}
