import AppKit
import SwiftUI
import XCTest
@testable import IslandAppLib

final class IslandWindowKeyboardFocusPolicyTests: XCTestCase {
    func testDirectClickActivatesAfterInteractionIsArmed() {
        XCTAssertTrue(IslandWindowKeyboardFocusPolicy.shouldActivate(
            eventType: .leftMouseDown,
            interactionEnabled: true,
            ignoresMouseEvents: false
        ))
    }

    func testLaunchAndAutomaticExpansionStayPassive() {
        XCTAssertFalse(IslandWindowKeyboardFocusPolicy.shouldActivate(
            eventType: .leftMouseDown,
            interactionEnabled: false,
            ignoresMouseEvents: false
        ))
    }

    func testTransparentHostAreaCannotTakeFocus() {
        XCTAssertFalse(IslandWindowKeyboardFocusPolicy.shouldActivate(
            eventType: .leftMouseDown,
            interactionEnabled: true,
            ignoresMouseEvents: true
        ))
    }

    func testHoverScrollAndKeyboardEventsNeverActivateWindow() {
        for eventType in [
            NSEvent.EventType.mouseMoved,
            .scrollWheel,
            .keyDown,
            .rightMouseDown,
        ] {
            XCTAssertFalse(IslandWindowKeyboardFocusPolicy.shouldActivate(
                eventType: eventType,
                interactionEnabled: true,
                ignoresMouseEvents: false
            ))
        }
    }

    /// Contract v7.2.94: with a glass look, a panel the user opens with the
    /// pointer takes the keyboard without a click, so the system's glass is
    /// there from the start. The owner chose this on 2026-12-02.
    func testAPointerOpenTakesTheKeyboardOnlyForAGlassLook() {
        XCTAssertTrue(IslandWindowKeyboardFocusPolicy.pointerOpenWantsKeyboard(
            drawsSystemGlass: true, tutorialIsRunning: false))
        XCTAssertFalse(IslandWindowKeyboardFocusPolicy.pointerOpenWantsKeyboard(
            drawsSystemGlass: false, tutorialIsRunning: false), "the black panel leaves the keyboard alone")
        XCTAssertFalse(IslandWindowKeyboardFocusPolicy.pointerOpenWantsKeyboard(
            drawsSystemGlass: true, tutorialIsRunning: true), "the Welcome tour keeps the keyboard")
    }

    func testAPointerOpenWaitsForTheSameArmingAsAClick() {
        XCTAssertTrue(IslandWindowKeyboardFocusPolicy.shouldEngageOnPointerOpen(
            interactionEnabled: true, keyAppearanceIsLive: false))
        XCTAssertFalse(IslandWindowKeyboardFocusPolicy.shouldEngageOnPointerOpen(
            interactionEnabled: false, keyAppearanceIsLive: false))
    }

    /// Contract v7.2.96: once the window has held the keyboard, the glass
    /// stays drawn in full without it, so a pointer open leaves the
    /// keyboard where it is.
    func testAPointerOpenLeavesTheKeyboardAloneOnceTheGlassStaysInFull() {
        XCTAssertFalse(IslandWindowKeyboardFocusPolicy.shouldEngageOnPointerOpen(
            interactionEnabled: true, keyAppearanceIsLive: true))
    }

    func testLosingTheKeyboardIsKeptFromTheViewsOnlyForAGlassLookThatIsLive() {
        XCTAssertTrue(IslandWindowKeyboardFocusPolicy.keepsKeyAppearance(
            drawsSystemGlass: true, keyAppearanceIsLive: true))
        XCTAssertFalse(IslandWindowKeyboardFocusPolicy.keepsKeyAppearance(
            drawsSystemGlass: false, keyAppearanceIsLive: true), "the black panel is told as any window is")
        XCTAssertFalse(IslandWindowKeyboardFocusPolicy.keepsKeyAppearance(
            drawsSystemGlass: true, keyAppearanceIsLive: false), "nothing to keep before the window was key")
    }

    /// The glass keeps its full look after the keyboard is gone only in a
    /// panel that does not activate its app; in a plain window it frosts
    /// (measured 2026-12-03).
    func testTheIslandIsAPanelThatDoesNotActivateItsApp() {
        XCTAssertTrue(IslandWindowKeyboardFocusPolicy.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(IslandWindowKeyboardFocusPolicy.styleMask.contains(.borderless))
        XCTAssertFalse(IslandWindowKeyboardFocusPolicy.styleMask.contains(.titled))
        XCTAssertTrue(IslandWindow.self is NSPanel.Type)
        XCTAssertLessThanOrEqual(IslandWindowKeyboardFocusPolicy.primingHold, 0.5, "the hold at start is brief")
    }

    @MainActor
    func testTheLookDecidesWhetherTheSystemsGlassIsDrawn() throws {
        let suite = "IslandWindowKeyboardFocusPolicyTests.look"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(IslandWindow.drawsSystemGlass(defaults: defaults), "black is the default")
        guard IslandPanelLook.isGlassAvailable,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else { return }
        for look in [IslandPanelLook.liquidGlass, .fadingGlass] {
            defaults.set(look.rawValue, forKey: IslandPanelLook.preferenceKey)
            XCTAssertTrue(IslandWindow.drawsSystemGlass(defaults: defaults))
        }
        defaults.set(IslandPanelLook.black.rawValue, forKey: IslandPanelLook.preferenceKey)
        XCTAssertFalse(IslandWindow.drawsSystemGlass(defaults: defaults))
    }

    @MainActor
    func testOnlyAnOpenFromThePointerAsksForTheKeyboard() {
        // The request is made by the island's root view after
        // `expandFromPointer`; the coordinator's own opens never make it.
        let coordinator = IslandCoordinator()
        var asked = 0
        coordinator.onPointerOpenWantsKeyboard = { asked += 1 }
        coordinator.expand()
        coordinator.collapse()
        coordinator.expandFromPointer()
        coordinator.collapse()
        XCTAssertEqual(asked, 0, "the coordinator never asks by itself")
    }

    func testCollapseReleasesActivationWheneverTheIslandIsKey() {
        XCTAssertTrue(IslandWindowKeyboardFocusPolicy.shouldReleaseActivation(
            islandIsKey: true,
            activatedByDirectEngagement: false,
            conventionalSurfaceIsOpen: false
        ))
    }

    func testCollapseReturnsFocusTakenByAClickEvenWhenNoIslandWindowIsKey() {
        XCTAssertTrue(IslandWindowKeyboardFocusPolicy.shouldReleaseActivation(
            islandIsKey: false,
            activatedByDirectEngagement: true,
            conventionalSurfaceIsOpen: false
        ))
    }

    func testCollapseLeavesAnOpenSettingsOrTourWindowInCharge() {
        for islandIsKey in [true, false] {
            XCTAssertFalse(IslandWindowKeyboardFocusPolicy.shouldReleaseActivation(
                islandIsKey: islandIsKey,
                activatedByDirectEngagement: true,
                conventionalSurfaceIsOpen: true
            ))
        }
    }

    func testCollapseNeverDeactivatesAnAppTheIslandDidNotActivate() {
        XCTAssertFalse(IslandWindowKeyboardFocusPolicy.shouldReleaseActivation(
            islandIsKey: false,
            activatedByDirectEngagement: false,
            conventionalSurfaceIsOpen: false
        ))
    }

    @MainActor
    func testIslandContentAcceptsTheFirstClickWithoutAnActivationRoundTrip() {
        let host = FirstMouseHostingView(rootView: Color.clear)
        XCTAssertTrue(host.acceptsFirstMouse(for: nil))
        XCTAssertFalse(NSHostingView(rootView: Color.clear).acceptsFirstMouse(for: nil))
    }
}
