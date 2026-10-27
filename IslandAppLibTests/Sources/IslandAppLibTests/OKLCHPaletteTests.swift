import XCTest
@testable import IslandAppLib

/// The icon's `Sand` ramp is authored in OKLCH. These tests pin the
/// conversion against reviewed sRGB values and the rules the ramp is built
/// on: one hue across every step and lightness that only descends.
final class OKLCHPaletteTests: XCTestCase {
    func testConversionMatchesReviewedSandValues() {
        let expected: [(String, OKLCH, UInt32)] = [
            ("s0", Sand.s0, 0xFDFCFA),
            ("s25", Sand.s25, 0xFAF7F3),
            ("s50", Sand.s50, 0xF6F2EB),
            ("s100", Sand.s100, 0xEDE9E0),
            ("s150", Sand.s150, 0xE4DFD5),
            ("s200", Sand.s200, 0xD9D4C9),
            ("s300", Sand.s300, 0xBFBAAF),
            ("s400", Sand.s400, 0x9F9B92),
            ("s500", Sand.s500, 0x848078),
            ("s600", Sand.s600, 0x6C6961),
            ("s700", Sand.s700, 0x58554E),
            ("s800", Sand.s800, 0x3A3833),
            ("s850", Sand.s850, 0x2A2926),
            ("s900", Sand.s900, 0x1C1B18),
            ("s950", Sand.s950, 0x121110),
            ("s1000", Sand.s1000, 0x0C0B0A),
        ]
        for (name, color, hex) in expected {
            assertHex(color.hex, equals: hex, name)
        }
    }

    func testEveryRampStepSharesTheIconHue() {
        for step in Sand.ramp {
            XCTAssertEqual(step.h, Sand.hue)
        }
    }

    func testRampLightnessOnlyDescends() {
        for (lighter, darker) in zip(Sand.ramp, Sand.ramp.dropFirst()) {
            XCTAssertGreaterThan(lighter.l, darker.l)
        }
    }

    func testOutOfGamutChromaIsClampedWithoutLeavingSRGB() {
        let vivid = OKLCH(0.70, 0.40, 150)
        let (red, green, blue) = vivid.srgb
        for channel in [red, green, blue] {
            XCTAssertGreaterThanOrEqual(channel, 0)
            XCTAssertLessThanOrEqual(channel, 1)
        }
        XCTAssertGreaterThan(green, red, "clamping keeps the hue")
    }

    private func assertHex(
        _ actual: UInt32,
        equals expected: UInt32,
        _ name: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(
            String(format: "%06X", actual),
            String(format: "%06X", expected),
            name,
            file: file,
            line: line
        )
    }
}
