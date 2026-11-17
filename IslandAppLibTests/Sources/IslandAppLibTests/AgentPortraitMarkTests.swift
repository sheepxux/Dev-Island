import AppKit
import SwiftUI
import XCTest
@testable import IslandAppLib
import IslandCore

/// Hermes Agent's mark is a picture: dark hair, a light face, on a white
/// square. Tinted white on the black island it became its own negative.
@MainActor
final class AgentPortraitMarkTests: XCTestCase {
    override func setUp() {
        super.setUp()
        AgentBrand.resourceDirectoryOverride = repositoryRoot
            .appendingPathComponent("IslandApp/Resources", isDirectory: true)
    }

    override func tearDown() {
        AgentBrand.resourceDirectoryOverride = nil
        super.tearDown()
    }

    func testOnlyAPictureIsTreatedAsOne() {
        XCTAssertTrue(AgentBrand.isPortrait("hermes"))
        for descriptor in LocalAgentRegistry.all where descriptor.source != "hermes" {
            XCTAssertFalse(AgentBrand.isPortrait(descriptor.source), descriptor.source)
            XCTAssertNil(AgentBrand.portraitPlate(for: descriptor.source), descriptor.source)
        }
        XCTAssertNil(AgentBrand.portraitPlate(for: "manus"))
        XCTAssertNil(AgentBrand.portraitPlate(for: "unknown"))
    }

    func testALightInkTakesThePlateAndADarkInkDrawsThePicture() throws {
        XCTAssertTrue(AgentBrand.portraitUsesPlate(inkLuminance: 1))
        XCTAssertFalse(AgentBrand.portraitUsesPlate(inkLuminance: 0))

        let picture = try XCTUnwrap(AgentBrand.logo(for: "hermes"))
        let plate = try XCTUnwrap(AgentBrand.portraitPlate(for: "hermes"))
        XCTAssertFalse(plate === picture)
        XCTAssertTrue(plate.isTemplate)
        XCTAssertTrue(AgentBrand.portraitPlate(for: "hermes") === plate, "built once")

        var light = EnvironmentValues()
        light.colorScheme = .light
        var dark = EnvironmentValues()
        dark.colorScheme = .dark

        // The island is black whatever the system's appearance is.
        for environment in [light, dark] {
            XCTAssertTrue(AgentBrand.portraitImage(for: "hermes", ink: Palette.textPrimary.resolve(in: environment)) === plate)
            XCTAssertTrue(AgentBrand.portraitImage(
                for: "hermes", ink: Palette.textPrimary.opacity(0.5).resolve(in: environment)) === plate,
                "a dimmed light ink is still a light ink")
            // Marks on the orange tile stay dark in both appearances.
            XCTAssertTrue(AgentBrand.portraitImage(
                for: "hermes", ink: Palette.Window.onAttention.resolve(in: environment)) === picture)
        }
        // A window follows the system: dark ink on a light one, light on a dark one.
        XCTAssertTrue(AgentBrand.portraitImage(for: "hermes", ink: Palette.Window.ink.resolve(in: light)) === picture)
        XCTAssertTrue(AgentBrand.portraitImage(for: "hermes", ink: Palette.Window.ink.resolve(in: dark)) === plate)
        XCTAssertTrue(AgentBrand.portraitImage(
            for: "hermes", ink: Palette.Window.textTertiary.resolve(in: dark)) === plate)
    }

    /// Where the picture has ink the plate is open, and where the picture is
    /// open the plate has ink: one is the other the right way round.
    func testThePlateIsThePictureCutOutOfIt() throws {
        let picture = try XCTUnwrap(AgentBrand.logo(for: "hermes"))
        let plate = try alpha(of: XCTUnwrap(AgentBrand.portraitPlate(for: "hermes")), side: 160) { image, bounds in
            image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)
        }
        let placed = try alpha(of: picture, side: 160) { image, _ in
            image.draw(in: AgentBrand.platePictureRect(side: 160), from: .zero, operation: .sourceOver, fraction: 1)
        }

        // Away from the rounded corners, where the plate is whole.
        var compared = 0
        var agreed = 0
        var inked = 0
        var open = 0
        for y in stride(from: 30, to: 130, by: 2) {
            for x in stride(from: 30, to: 130, by: 2) {
                let pictureAlpha = placed[y][x]
                // Edges of the drawing are antialiased; they prove nothing.
                guard pictureAlpha < 16 || pictureAlpha > 239 else { continue }
                compared += 1
                if pictureAlpha > 239 { inked += 1 } else { open += 1 }
                if abs(Int(plate[y][x]) - (255 - Int(pictureAlpha))) < 24 { agreed += 1 }
            }
        }
        XCTAssertGreaterThan(inked, 200, "the picture has hair to cut out")
        XCTAssertGreaterThan(open, 200, "and a face to leave")
        XCTAssertGreaterThan(Double(agreed) / Double(compared), 0.99)

        // The plate shows above and beside the picture, and its corners are round.
        for x in stride(from: 60, through: 100, by: 4) {
            XCTAssertGreaterThan(plate[4][x], 250, "top margin at x \(x)")
        }
        for y in stride(from: 60, through: 100, by: 4) {
            XCTAssertGreaterThan(plate[y][4], 250, "left margin at y \(y)")
            XCTAssertGreaterThan(plate[y][155], 250, "right margin at y \(y)")
        }
        for (x, y) in [(1, 1), (158, 1), (1, 158), (158, 158)] {
            XCTAssertLessThan(plate[y][x], 8, "corner \(x),\(y)")
        }
    }

    /// The whole path, hosted: a white ink on black shows a light plate with
    /// the dark picture in it, not a white picture.
    func testOnTheIslandTheBadgeShowsALightPlate() throws {
        let side: CGFloat = 80
        let badge = AgentLogoBadge(source: "hermes", size: side, ink: Palette.textPrimary, badge: nil)
            .frame(width: side, height: side)
            .background(Color.black)
        let host = NSHostingView(rootView: badge)
        host.frame = NSRect(x: 0, y: 0, width: side, height: side)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)

        // The plate is the badge's glyph box, centered. Its top margin is
        // plate, so it is light all the way across the middle.
        let scale = CGFloat(bitmap.pixelsWide) / side
        let plateSide = side * 0.70
        let top = (side - plateSide) / 2
        let row = Int((top + plateSide * 0.04) * scale)
        var light = 0
        var samples = 0
        for step in 0...20 {
            let x = Int((side / 2 - plateSide * 0.25 + plateSide * 0.5 * CGFloat(step) / 20) * scale)
            let color = try XCTUnwrap(bitmap.colorAt(x: x, y: row)?.usingColorSpace(.sRGB))
            samples += 1
            if color.redComponent > 0.8, color.greenComponent > 0.8, color.blueComponent > 0.8 { light += 1 }
        }
        XCTAssertEqual(light, samples, "the plate's top margin is ink")

        // And the picture is in it: a fair share of the plate is dark hair.
        var dark = 0
        var inside = 0
        for yStep in 0...30 {
            for xStep in 0...30 {
                let x = Int((side / 2 - plateSide * 0.3 + plateSide * 0.6 * CGFloat(xStep) / 30) * scale)
                let y = Int((side / 2 - plateSide * 0.3 + plateSide * 0.6 * CGFloat(yStep) / 30) * scale)
                let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                inside += 1
                if color.redComponent < 0.25 { dark += 1 }
            }
        }
        let share = Double(dark) / Double(inside)
        XCTAssertGreaterThan(share, 0.25)
        XCTAssertLessThan(share, 0.85)
    }

    /// Alpha of `image` drawn into a square bitmap, rows from the top.
    private func alpha(
        of image: NSImage, side: Int, draw: (NSImage, CGRect) -> Void
    ) throws -> [[UInt8]] {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current?.imageInterpolation = .high
        draw(image, CGRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        let data = try XCTUnwrap(bitmap.bitmapData)
        return (0..<side).map { y in
            (0..<side).map { x in data[y * bitmap.bytesPerRow + x * 4 + 3] }
        }
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
