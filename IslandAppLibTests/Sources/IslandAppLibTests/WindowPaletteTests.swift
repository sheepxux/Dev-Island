import XCTest
@testable import IslandAppLib

/// Windows resolve for Light, Dark and Increase Contrast. These ratios are
/// what the design leans on in every one of those four states; a tone that
/// drifts below them silently makes Settings hard to read in one appearance
/// while looking fine in the other.
final class WindowPaletteTests: XCTestCase {
    private typealias C = WindowPaletteContrast
    private typealias T = Palette.Window.Tones

    private static let appearances: [(dark: Bool, increased: Bool)] = [
        (false, false), (true, false), (false, true), (true, true),
    ]
    private static let grounds: [(String, AppearanceTone)] = [
        ("canvas", T.canvas),
        ("canvasDeep", T.canvasDeep),
        ("surface", T.surface),
        ("field", T.field),
    ]

    func testPrimaryInkClearsAAAOnEveryGround() {
        assertEveryGround(T.ink, atLeast: 7, "ink")
    }

    func testSupportingCopyClearsAAOnEveryGround() {
        assertEveryGround(T.textSecondary, atLeast: 4.5, "textSecondary")
        assertEveryGround(T.textTertiary, atLeast: 4.5, "textTertiary")
    }

    func testQuietInkStaysOrderedSoHierarchySurvives() {
        for (dark, increased) in Self.appearances {
            let ink = C.ratio(T.ink, on: T.canvas, dark: dark, increased: increased)
            let secondary = C.ratio(T.textSecondary, on: T.canvas, dark: dark, increased: increased)
            let tertiary = C.ratio(T.textTertiary, on: T.canvas, dark: dark, increased: increased)
            XCTAssertGreaterThan(ink, secondary, "dark=\(dark) increased=\(increased)")
            XCTAssertGreaterThan(secondary, tertiary, "dark=\(dark) increased=\(increased)")
        }
    }

    func testIncreaseContrastStrengthensQuietInkAndRulesInBothAppearances() {
        for dark in [false, true] {
            for (name, tone) in [
                ("textSecondary", T.textSecondary),
                ("textTertiary", T.textTertiary),
                ("hairline", T.hairline),
                ("divider", T.divider),
                ("attentionText", T.attentionText),
                ("failed", T.failed),
                ("completed", T.completed),
                ("running", T.running),
            ] {
                XCTAssertGreaterThan(
                    C.ratio(tone, on: T.canvas, dark: dark, increased: true),
                    C.ratio(tone, on: T.canvas, dark: dark, increased: false),
                    "\(name) dark=\(dark)"
                )
            }
        }
    }

    func testDarkAppearanceKeepsTheLayerOrder() {
        // Light: groups are lighter than the window. Dark: groups are lifted
        // by being lighter too, and the sidebar sits one step off the canvas.
        for dark in [false, true] {
            let canvas = C.relativeLuminance(hex: C.hex(T.canvas, dark: dark))
            let deep = C.relativeLuminance(hex: C.hex(T.canvasDeep, dark: dark))
            let surface = C.relativeLuminance(hex: C.hex(T.surface, dark: dark))
            XCTAssertGreaterThan(surface, canvas, "dark=\(dark)")
            XCTAssertNotEqual(deep, canvas, "dark=\(dark)")
        }
    }

    func testSemanticInkReadsAsTextOnCanvasAndGroups() {
        for (name, tone) in [
            ("attentionText", T.attentionText),
            ("failed", T.failed),
            ("completed", T.completed),
            ("running", T.running),
        ] {
            for (dark, increased) in Self.appearances {
                for ground in [T.canvas, T.surface] {
                    XCTAssertGreaterThanOrEqual(
                        C.ratio(tone, on: ground, dark: dark, increased: increased),
                        4.5,
                        "\(name) dark=\(dark) increased=\(increased)"
                    )
                }
            }
        }
    }

    func testAttentionTileKeepsItsMarkReadable() {
        for (dark, increased) in Self.appearances {
            XCTAssertGreaterThanOrEqual(
                C.ratio(T.onAttention, on: T.attention, dark: dark, increased: increased),
                4.5,
                "mark on the orange tile dark=\(dark) increased=\(increased)"
            )
        }
    }

    func testTutorialStageKeepsInkLegibleAtEveryStop() {
        // The tour is always shown in Light appearance.
        for ground in [C.stage, C.stageDeep] {
            XCTAssertGreaterThanOrEqual(ratio(T.ink, onHex: ground), 7)
            XCTAssertGreaterThanOrEqual(ratio(T.textSecondary, onHex: ground), 4.5)
        }
        XCTAssertLessThan(
            C.relativeLuminance(hex: C.stageDeep),
            C.relativeLuminance(hex: C.stage),
            "the wash darkens toward the bottom, never toward the island"
        )
    }

    func testTutorialPlateCarriesThePulseAndStaysLighterThanTheIsland() {
        XCTAssertGreaterThanOrEqual(C.ratio(C.stageSignal, on: C.stagePlate), 7)
        XCTAssertGreaterThan(
            C.ratio(C.stageSignal, on: C.stagePlateIncreased),
            C.ratio(C.stageSignal, on: C.stagePlate),
            "Increase Contrast darkens the plate under the light pulse"
        )
        XCTAssertLessThan(
            C.relativeLuminance(hex: C.islandOnStage),
            C.relativeLuminance(hex: C.stagePlate),
            "the island stays the darkest thing on the stage"
        )
        XCTAssertGreaterThanOrEqual(C.ratio(C.stagePlate, on: C.stage), 7, "the plate is the focusing device")
    }

    func testCompositingMatchesHandComputedValues() {
        XCTAssertEqual(C.composite(.black(0.5), over: 0xFFFFFF), 0x808080)
        XCTAssertEqual(C.composite(.white(1), over: 0x000000), 0xFFFFFF)
        XCTAssertEqual(C.composite(.init(hex: 0x123456), over: 0xFFFFFF), 0x123456)
    }

    func testContrastMathMatchesWCAGReferencePoints() {
        XCTAssertEqual(C.ratio(0x000000, on: 0xFFFFFF), 21, accuracy: 0.01)
        XCTAssertEqual(C.ratio(0x777777, on: 0xFFFFFF), 4.48, accuracy: 0.02)
    }

    private func ratio(_ tone: AppearanceTone, onHex ground: UInt32) -> Double {
        C.ratio(C.composite(tone.resolved(dark: false, increased: false), over: ground), on: ground)
    }

    private func assertEveryGround(
        _ tone: AppearanceTone,
        atLeast minimum: Double,
        _ name: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for (dark, increased) in Self.appearances {
            for (groundName, ground) in Self.grounds {
                XCTAssertGreaterThanOrEqual(
                    C.ratio(tone, on: ground, dark: dark, increased: increased),
                    minimum,
                    "\(name) on \(groundName) dark=\(dark) increased=\(increased)",
                    file: file,
                    line: line
                )
            }
        }
    }
}
