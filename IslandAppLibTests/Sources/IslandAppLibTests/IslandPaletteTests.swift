import XCTest
@testable import IslandAppLib

/// The island is black and seamless with the notch, with Apple's neutral
/// grays for type and system hues for state. Cards are the lightest ground
/// text sits on, so quiet roles are pinned against them.
final class IslandPaletteTests: XCTestCase {
    private typealias C = WindowPaletteContrast

    func testPanelGroundMatchesTheHardwareNotch() {
        XCTAssertEqual(IslandTone.top, 0x000000)
    }

    func testQuietTextRolesClearAAOnEveryIslandGround() {
        for ground in [IslandTone.top, IslandTone.raised] {
            for role in [InterfaceContrastPolicy.Role.secondaryText, .tertiaryText] {
                for increased in [false, true] {
                    let tone = InterfaceContrastPolicy.tone(for: role, increased: increased)
                    XCTAssertGreaterThanOrEqual(
                        C.ratio(C.composite(tone, over: ground), on: ground),
                        4.5,
                        "\(role) increased=\(increased) on \(String(format: "%06X", ground))"
                    )
                }
            }
        }
    }

    /// Idle is a mark, never text: the collapsed bar's signature on the
    /// notch, and pending or inactive dots inside cards.
    func testIdleMarkReadsOnTheNotchAndOnCards() {
        for increased in [false, true] {
            let tone = InterfaceContrastPolicy.tone(for: .idleState, increased: increased)
            XCTAssertGreaterThanOrEqual(
                C.ratio(C.composite(tone, over: IslandTone.top), on: IslandTone.top),
                4.5,
                "increased=\(increased)"
            )
            XCTAssertGreaterThanOrEqual(
                C.ratio(C.composite(tone, over: IslandTone.raised), on: IslandTone.raised),
                3,
                "increased=\(increased)"
            )
        }
    }

    func testStateMarksReadOnThePanelAndOnCards() {
        for (name, hex) in [
            ("waiting", IslandTone.waiting),
            ("failed", IslandTone.failed),
            ("completed", IslandTone.completed),
            ("running", IslandTone.textPrimary),
        ] {
            XCTAssertGreaterThanOrEqual(C.ratio(hex, on: IslandTone.top), 7, name)
            XCTAssertGreaterThanOrEqual(C.ratio(hex, on: IslandTone.raised), 4.5, name)
        }
    }

    func testStatesKeepDistinctHues() {
        let states = [IslandTone.waiting, IslandTone.failed, IslandTone.completed, IslandTone.textPrimary]
        XCTAssertEqual(Set(states).count, states.count)
    }

    func testPrimaryActionShortcutReadsOnTheLightButton() {
        for ground in [IslandTone.actionHover, IslandTone.actionPressed] {
            XCTAssertGreaterThanOrEqual(C.ratio(IslandTone.actionShortcut, on: ground), 3, "shortcut glyph")
        }
        XCTAssertGreaterThanOrEqual(C.ratio(IslandTone.actionShortcut, on: IslandTone.actionHover), 4.5)
    }
}
