import XCTest
@testable import IslandAppLib

final class OnboardingLayoutTests: XCTestCase {
    func testConnectionIsTheOnlySetupStepAndCanFinishWithoutLiveActivity() {
        XCTAssertEqual(OnboardingView.Step.allCases, [.connect])
        XCTAssertEqual(WelcomeTutorialCanvas.Step.allCases.compactMap(\.setupStep), [.connect])
        XCTAssertEqual(WelcomeTutorialCanvas.Step.allCases.last, .connect)
        XCTAssertFalse(WelcomeTutorialCanvas.Step.connect.showsExample)
        XCTAssertEqual(WelcomeTutorialCanvas.initialStep, .connect)
        XCTAssertEqual(WelcomeTutorialCanvas.tutorialStepCount, 3)
        // No step points at the menu bar: Dev Island has no logo there
        // (v7.2.106).
        XCTAssertEqual(WelcomeTutorialCanvas.Step.allCases, [.island, .panel, .request, .connect])
    }

    /// Every step lays out on one central axis: the column plus the chrome
    /// margins must fit the fixed window, and the island specimen opens wider
    /// than it rests without ever leaving the column.
    func testFloatColumnSitsOnTheWindowAxisInsideTheChromeMargins() {
        XCTAssertLessThanOrEqual(
            OnboardingMetrics.columnWidth + (OnboardingMetrics.contentHorizontalPadding * 2),
            OnboardingMetrics.width
        )
        XCTAssertGreaterThan(
            OnboardingMetrics.islandRequestWidth,
            OnboardingMetrics.islandCompactWidth
        )
        XCTAssertLessThanOrEqual(
            OnboardingMetrics.islandRequestWidth,
            OnboardingMetrics.columnWidth
        )
    }

    /// The specimen is the island, not a lookalike: its open corner is the
    /// real panel's corner, and the window's corner stays the largest radius.
    func testSpecimenRadiiMirrorTheRealIslandInsideAQuieterWindow() {
        XCTAssertEqual(OnboardingMetrics.islandRequestRadius, NotchMetrics.panelCornerRadius)
        XCTAssertGreaterThan(OnboardingMetrics.windowRadius, Palette.Window.Radius.group)
    }

    func testCompactConnectionStatesDoNotLeakDiagnosticsIntoWelcomeGrid() {
        XCTAssertEqual(
            OnboardingConnectionStatusPresentation.compactLabel(
                state: .configured,
                hasError: false
            ),
            "Needs authorization"
        )
        XCTAssertEqual(
            OnboardingConnectionStatusPresentation.compactLabel(
                state: .updateRequired,
                hasError: false
            ),
            "Needs update"
        )
        XCTAssertEqual(
            OnboardingConnectionStatusPresentation.compactLabel(
                state: .connected,
                hasError: true
            ),
            "Try again"
        )
    }
}
