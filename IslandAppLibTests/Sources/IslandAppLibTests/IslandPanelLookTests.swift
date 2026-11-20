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
