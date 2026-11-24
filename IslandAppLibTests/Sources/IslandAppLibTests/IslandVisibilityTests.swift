import XCTest
@testable import IslandAppLib

/// The island keeps out of full-screen apps (on by default) and can fade
/// out while nothing is going on (off by default), as Vibe Island's does.
/// Neither ever hides something that waits on the user.
final class IslandVisibilityTests: XCTestCase {
    private let idle = IslandPresence()
    private let working = IslandPresence(working: true)
    private let waiting = IslandPresence(needsUser: true)
    private let opened = IslandPresence(panelOpen: true)
    private let reveal = IslandPresence(panelOpen: true, briefReveal: true)

    func testTheDefaultsAreVibeIslands() throws {
        let suite = "IslandVisibilityTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(IslandVisibility.hidesInFullscreen(in: defaults))
        XCTAssertFalse(IslandVisibility.hidesWhenIdle(in: defaults))
        defaults.set(false, forKey: IslandVisibility.hideInFullscreenKey)
        defaults.set(true, forKey: IslandVisibility.hideWhenIdleKey)
        XCTAssertFalse(IslandVisibility.hidesInFullscreen(in: defaults))
        XCTAssertTrue(IslandVisibility.hidesWhenIdle(in: defaults))
    }

    func testItKeepsOutOfFullScreenAppsUnlessSomethingWaitsOrTheUserOpenedIt() {
        func shows(_ presence: IslandPresence, hide: Bool = true) -> Bool {
            IslandVisibility.showsOverFullscreen(hideInFullscreen: hide, presence: presence)
        }
        XCTAssertFalse(shows(idle))
        XCTAssertFalse(shows(working), "work going on is not a reason to cover a full-screen app")
        XCTAssertTrue(shows(waiting), "a request is never hidden")
        XCTAssertTrue(shows(opened), "a panel opened by the shortcut or the menu bar is reachable there")
        XCTAssertFalse(shows(reveal), "a finished task does not pop over a full-screen app")
        XCTAssertTrue(shows(IslandPresence(needsUser: true, panelOpen: true, briefReveal: true)))
        // Switched off, the island shows everywhere as it used to.
        for presence in [idle, working, waiting, opened, reveal] {
            XCTAssertTrue(shows(presence, hide: false))
        }
    }

    func testAnotherAppsWindowOverTheWholeDisplayCountsAsFullScreen() {
        let display = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        func window(_ bounds: CGRect, layer: Int = 0, pid: pid_t = 501) -> FullscreenCover.Window {
            FullscreenCover.Window(ownerPID: pid, layer: layer, bounds: bounds)
        }
        func covers(_ windows: [FullscreenCover.Window]) -> Bool {
            FullscreenCover.covers(displayBounds: display, windows: windows, ownPID: 42)
        }
        XCTAssertTrue(covers([window(display)]), "an app in its own full-screen space")
        XCTAssertFalse(covers([]))
        XCTAssertFalse(covers([window(CGRect(x: 0, y: 30, width: 1920, height: 1050))]),
                       "a zoomed window stops under the menu bar")
        XCTAssertFalse(covers([window(CGRect(x: 200, y: 200, width: 800, height: 500))]))
        XCTAssertFalse(covers([window(display, layer: 25)]), "an overlay above the windows, like the island")
        XCTAssertFalse(covers([window(display, layer: -2_147_483_603)]), "the desktop")
        XCTAssertFalse(covers([window(display, pid: 42)]), "Dev Island's own windows")
        // A second display has its own frame.
        let second = CGRect(x: 1920, y: 0, width: 2560, height: 1440)
        XCTAssertFalse(covers([window(second)]))
        XCTAssertTrue(FullscreenCover.covers(displayBounds: second, windows: [window(second)], ownPID: 42))
        XCTAssertFalse(FullscreenCover.covers(displayBounds: .zero, windows: [window(.zero)], ownPID: 42))
    }

    func testIdleMeansNothingWorksNothingWaitsAndThePanelIsShut() {
        XCTAssertTrue(IslandVisibility.isIdle(idle))
        XCTAssertFalse(IslandVisibility.isIdle(working))
        XCTAssertFalse(IslandVisibility.isIdle(waiting))
        XCTAssertFalse(IslandVisibility.isIdle(opened))
        XCTAssertFalse(IslandVisibility.isIdle(reveal), "a result being shown is something going on")
    }

    func testItFadesOutAfterThirtyIdleSecondsWithThePointerAway() {
        XCTAssertEqual(IslandVisibility.idleDelay, 30)
        func hides(_ idleFor: TimeInterval?, enabled: Bool = true, pointer: Bool = false) -> Bool {
            IslandVisibility.hidesForIdle(enabled: enabled, idleFor: idleFor, pointerOnIsland: pointer)
        }
        XCTAssertFalse(hides(nil), "something is going on")
        XCTAssertFalse(hides(29.9))
        XCTAssertTrue(hides(30))
        XCTAssertTrue(hides(600))
        XCTAssertFalse(hides(600, pointer: true), "the pointer is on it: it is there to be opened")
        XCTAssertFalse(hides(600, enabled: false), "off by default")
    }
}
