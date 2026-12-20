import AppKit
import SwiftUI
import XCTest
import IslandCore
@testable import IslandAppLib

/// The island is black and seamless with the notch, with Apple's neutral
/// grays for type and system hues for state (running blue, waiting orange). Cards are the lightest ground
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
            ("running", IslandTone.running),
        ] {
            XCTAssertGreaterThanOrEqual(C.ratio(hex, on: IslandTone.top), 7, name)
            XCTAssertGreaterThanOrEqual(C.ratio(hex, on: IslandTone.raised), 4.5, name)
        }
    }

    /// The owner's call (2026-11-25): the island's green is Vibe Island's
    /// emerald, not Apple's system green. Measured at about #1EC45E.
    func testTheCompletedGreenIsTheMeasuredEmerald() {
        XCTAssertEqual(IslandTone.completed, 0x22C55E)
        XCTAssertNotEqual(IslandTone.completed, SystemHue.greenDark, "the island no longer uses Apple's green")
        XCTAssertTrue((139...146).contains(Self.hue(IslandTone.completed)), "leans towards blue, as measured (143)")
        XCTAssertTrue((139...146).contains(Self.hue(IslandTone.completedLight)), "the light step is the same hue")
        for (measured, ours) in [(0x1EC45E, IslandTone.completed), (0x49DE80, IslandTone.completedLight)] {
            for shift in [16, 8, 0] {
                let difference = abs(Int((UInt32(measured) >> UInt32(shift)) & 0xFF) - Int((ours >> UInt32(shift)) & 0xFF))
                XCTAssertLessThanOrEqual(difference, 6, "within the measurement's few units")
            }
        }
        XCTAssertEqual(BarState.completed.spriteRamp.mid, DotMatrixColor(Palette.stateCompleted))
        // Windows keep Apple's green.
        XCTAssertEqual(SystemHue.greenDark, 0x30D158)
    }

    func testStatesKeepDistinctHues() {
        let states = [IslandTone.waiting, IslandTone.failed, IslandTone.completed, IslandTone.running]
        XCTAssertEqual(Set(states).count, states.count)
    }

    /// The owner's rule: running is blue, and orange is for a session that
    /// waits on the user alone, so no other state may come near its hue.
    func testRunningIsBlueAndOnlyWaitingIsOrange() {
        XCTAssertEqual(IslandTone.running, SystemHue.blueDarkAccessible)
        XCTAssertTrue((200...230).contains(Self.hue(IslandTone.running)), "running is blue")
        XCTAssertTrue((25...45).contains(Self.hue(IslandTone.waiting)), "waiting is orange")
        for (name, hex) in [("running", IslandTone.running), ("failed", IslandTone.failed),
                            ("completed", IslandTone.completed)] {
            let distance = abs(Self.hue(hex) - Self.hue(IslandTone.waiting))
            XCTAssertGreaterThan(min(distance, 360 - distance), 25, "\(name) stays clear of the waiting orange")
        }
        XCTAssertEqual(Palette.stateRunning, Color(hex: IslandTone.running))
        XCTAssertEqual(TaskStatus.running.color, Palette.stateRunning)
        XCTAssertEqual(BarState.running.color, Palette.stateRunning)
    }

    /// The light is lit in the state's hue whatever the work: a running
    /// light is the one blue ramp for thought and every kind of tool (no
    /// warm tan, amber or mint), the middle tone of each active state is
    /// that state's color, and each state keeps a ramp of its own.
    func testTheLiveLightTakesTheStateHue() {
        for tint in [IslandLiveTint.thinking, .reading, .making, .running] {
            XCTAssertEqual(IslandLiveMark(state: .running, tint: tint).ramp, BarState.running.spriteRamp,
                           "\(tint): the running light does not change hue with the tool")
            XCTAssertEqual(IslandLiveMark(state: .waiting, tint: tint).ramp, BarState.waiting.spriteRamp)
        }
        XCTAssertEqual(BarState.running.spriteRamp.mid, DotMatrixColor(Palette.stateRunning))
        XCTAssertEqual(BarState.waiting.spriteRamp.mid, DotMatrixColor(Palette.stateWaiting))
        XCTAssertEqual(BarState.completed.spriteRamp.mid, DotMatrixColor(Palette.stateCompleted))
        XCTAssertEqual(BarState.failed.spriteRamp.mid, DotMatrixColor(Palette.stateFailed))
        let ramps = [BarState.idle, .running, .waiting, .completed, .failed].map(\.spriteRamp)
        for (index, ramp) in ramps.enumerated() {
            for other in ramps[(index + 1)...] { XCTAssertNotEqual(ramp, other) }
        }
    }

    /// The light is rebuilt (and cross-fades) only when its state changes:
    /// thought and every tool share the one working mark (the light going
    /// round the block), so nothing inside a running turn rebuilds it.
    func testTheLightIsRebuiltOnlyWhenItsStateOrWaveChanges() {
        func key(_ state: BarState, _ tint: IslandLiveTint) -> String {
            IslandLiveMark(state: state, tint: tint).markKey
        }
        XCTAssertEqual(key(.running, .reading), key(.running, .making))
        XCTAssertEqual(key(.running, .making), key(.running, .running))
        XCTAssertEqual(key(.running, .thinking), key(.running, .reading), "thought and a tool call move alike")
        XCTAssertEqual(key(.waiting, .thinking), key(.waiting, .making), "a waiting light ignores the tool")
        XCTAssertNotEqual(key(.running, .reading), key(.waiting, .reading))
    }

    private static func hue(_ hex: UInt32) -> Double {
        let color = NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                            green: CGFloat((hex >> 8) & 0xFF) / 255,
                            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        return Double(color.hueComponent) * 360
    }

    func testPrimaryActionShortcutReadsOnTheLightButton() {
        for ground in [IslandTone.actionHover, IslandTone.actionPressed] {
            XCTAssertGreaterThanOrEqual(C.ratio(IslandTone.actionShortcut, on: ground), 3, "shortcut glyph")
        }
        XCTAssertGreaterThanOrEqual(C.ratio(IslandTone.actionShortcut, on: IslandTone.actionHover), 4.5)
    }
}
