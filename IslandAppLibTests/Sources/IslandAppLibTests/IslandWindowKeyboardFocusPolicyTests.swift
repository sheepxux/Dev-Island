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
        XCTAssertTrue(IslandWindowKeyboardFocusPolicy.shouldEngageOnPointerOpen(interactionEnabled: true))
        XCTAssertFalse(IslandWindowKeyboardFocusPolicy.shouldEngageOnPointerOpen(interactionEnabled: false))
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
