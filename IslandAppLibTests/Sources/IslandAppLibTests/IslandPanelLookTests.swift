import XCTest
@testable import IslandAppLib

/// The open panel can be Liquid Glass, as in Vibe Island 1.0.56. Black
/// stays the default, and the glass never goes where it cannot be read.
final class IslandPanelLookTests: XCTestCase {
    private func glass(look: String = "liquidGlass", level: String = "", readability: String = "",
                       reduceTransparency: Bool = false, available: Bool = true) -> IslandGlassStyle? {
        IslandPanelLook.glass(storedLook: look, storedLevel: level, storedReadability: readability,
                              reduceTransparency: reduceTransparency, glassAvailable: available)
    }

    func testBlackIsTheDefaultAndUnknownValuesFallBack() {
        XCTAssertEqual(IslandPanelLook.defaultValue, .black)
        XCTAssertEqual(IslandPanelLook(storedValue: ""), .black)
        XCTAssertEqual(IslandPanelLook(storedValue: "frosted"), .black)
        XCTAssertNil(glass(look: ""), "nothing chosen is black")
        XCTAssertEqual(IslandGlassLevel(storedValue: "?"), .balanced)
        XCTAssertEqual(IslandGlassReadability(storedValue: "?"), .standard)
    }

    func testGlassOnlyWhereItCanBeShownAndRead() {
        XCTAssertNotNil(glass())
        XCTAssertNil(glass(look: "black"))
        XCTAssertNil(glass(available: false), "no Liquid Glass before macOS 26")
        XCTAssertNil(glass(reduceTransparency: true), "Reduce Transparency keeps the island black")
    }

    func testTheBarIsBlackAndThePanelThinsTheBlackWithinLimits() {
        for level in IslandGlassLevel.allCases {
            for readability in IslandGlassReadability.allCases {
                let style = IslandGlassStyle(level: level, readability: readability)
                XCTAssertEqual(style.blackOpacity(tone: 0), 1, "the bar is the notch's black")
                XCTAssertEqual(style.blackOpacity(tone: 1), style.blackOpacity, accuracy: 1e-9)
                XCTAssertTrue(IslandGlassStyle.blackRange.contains(style.blackOpacity))
                XCTAssertEqual(style.blackOpacity(tone: -1), 1)
                XCTAssertEqual(style.blackOpacity(tone: .nan), 1)
                XCTAssertEqual(style.blackOpacity(tone: 2), style.blackOpacity, accuracy: 1e-9)
            }
        }
        // Clearer levels show more desktop; high readability is darker.
        let opacities = IslandGlassLevel.allCases.map {
            IslandGlassStyle(level: $0, readability: .standard).blackOpacity
        }
        XCTAssertEqual(opacities, opacities.sorted(by: >))
        XCTAssertGreaterThan(IslandGlassStyle(level: .clear, readability: .high).blackOpacity,
                             IslandGlassStyle(level: .clear, readability: .standard).blackOpacity)
    }

    /// Contract v7.2.91: Fading Glass keeps the top of the open panel black
    /// and thins the black only along a fade at the bottom edge.
    func testFadingGlassIsItsOwnLookUnderTheSameLimits() {
        XCTAssertEqual(IslandPanelLook(storedValue: "fadingGlass"), .fadingGlass)
        XCTAssertEqual(glass(look: "fadingGlass")?.fades, true)
        XCTAssertEqual(glass(look: "liquidGlass")?.fades, false, "Liquid Glass is drawn as before")
        XCTAssertNil(glass(look: "fadingGlass", available: false))
        XCTAssertNil(glass(look: "fadingGlass", reduceTransparency: true))
        XCTAssertTrue(IslandPanelLook.fadingGlass.isGlass)
        XCTAssertFalse(IslandPanelLook.black.isGlass)
    }

    func testTheFadeIsBlackAtItsTopAndNeverClearAtTheBottom() {
        for level in IslandGlassLevel.allCases {
            for readability in IslandGlassReadability.allCases {
                let style = IslandGlassStyle(level: level, readability: readability, fades: true)
                let black = style.fadeBlack
                XCTAssertEqual(black.first?.position, 0)
                XCTAssertEqual(black.first?.opacity, 1, "the fade starts from the panel's black")
                XCTAssertEqual(black.last?.position, 1)
                XCTAssertEqual(black.map(\.opacity), black.map(\.opacity).sorted(by: >), "it only thins downwards")
                XCTAssertEqual(black.map(\.position), black.map(\.position).sorted())
                XCTAssertGreaterThanOrEqual(black.last?.opacity ?? 0, 1 - IslandGlassStyle.fadeThroughLimit - 1e-9)
                XCTAssertLessThan(black.last?.opacity ?? 1, 0.8, "the bottom edge is glass")
                XCTAssertGreaterThanOrEqual(black.last?.opacity ?? 0, 0.4, "smoked: more black than glass")
                // The bar is the notch's black; once open, the fade is all the black there is.
                XCTAssertEqual(style.solidBlackOpacity(tone: 0), 1)
                XCTAssertEqual(style.solidBlackOpacity(tone: 1), 0)
                XCTAssertEqual(style.solidBlackOpacity(tone: .nan), 1)
                XCTAssertEqual(style.solidBlackOpacity(tone: 0.25), 0.75, accuracy: 1e-9)
            }
        }
        func bottom(_ level: IslandGlassLevel, _ readability: IslandGlassReadability = .standard) -> Double {
            IslandGlassStyle(level: level, readability: readability, fades: true).fadeBlack.last?.opacity ?? 1
        }
        XCTAssertGreaterThan(bottom(.subtle), bottom(.balanced))
        XCTAssertGreaterThan(bottom(.balanced), bottom(.clear))
        // Contract v7.2.103: the balanced level is what was measured on
        // Vibe Island's panel, 42% through at the bottom edge, reached
        // evenly and held over the last tenth of the fade.
        let balanced = IslandGlassStyle(level: .balanced, readability: .standard, fades: true).fadeBlack
        XCTAssertEqual(balanced.map(\.position), [0, 0.9, 1])
        XCTAssertEqual(balanced.last?.opacity ?? 0, 0.58, accuracy: 1e-9)
        XCTAssertEqual(balanced[1].opacity, 0.58, accuracy: 1e-9)
        XCTAssertEqual(IslandGlassStyle.edgeLightStrength, 0.4)
        XCTAssertGreaterThan(bottom(.balanced, .high), bottom(.balanced), "high readability keeps more black")
        // Liquid Glass keeps its own even black.
        let even = IslandGlassStyle(level: .balanced, readability: .standard)
        XCTAssertEqual(even.solidBlackOpacity(tone: 1), even.blackOpacity, accuracy: 1e-9)
    }

    func testTheFadeStaysNearTheBottomEdgeOfATallPanel() {
        let style = IslandGlassStyle(level: .balanced, readability: .standard, fades: true)
        XCTAssertEqual(IslandGlassStyle.fadeReach, 41)
        XCTAssertEqual(style.fadeHeight(panelHeight: 600), IslandGlassStyle.fadeReach)
        XCTAssertEqual(style.fadeHeight(panelHeight: 120), IslandGlassStyle.fadeReach)
        XCTAssertEqual(style.fadeHeight(panelHeight: 60), 60 * IslandGlassStyle.fadeShareOfHeight, accuracy: 1e-9)
        XCTAssertEqual(style.fadeHeight(panelHeight: 0), 0)
        XCTAssertEqual(style.fadeHeight(panelHeight: -40), 0)
        XCTAssertEqual(style.fadeHeight(panelHeight: .nan), 0)
    }

    func testEveryChoiceHasItsOwnTranslatedLabel() {
        let labels = IslandPanelLook.allCases.map(\.labelKey)
            + IslandGlassLevel.allCases.map(\.labelKey)
            + IslandGlassReadability.allCases.map(\.labelKey)
        for label in labels {
            XCTAssertNotEqual(L10n.string(label, language: .simplifiedChinese), label, label)
        }
        XCTAssertEqual(Set(IslandGlassLevel.allCases.map(\.labelKey)).count, IslandGlassLevel.allCases.count)
    }
}
