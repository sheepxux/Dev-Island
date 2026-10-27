import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class NativeAppRecoveryTests: XCTestCase {
    private let hermesBundle = "com.nousresearch.hermes"

    func testRunningNativeAppIsActivatedWithoutLookingUpOrLaunchingAnotherCopy() async {
        let fixture = Fixture()
        fixture.running = [hermesBundle, "com.apple.Terminal"]

        let opened = await fixture.open("hermes")

        XCTAssertTrue(opened)
        XCTAssertEqual(fixture.events, ["activate:\(hermesBundle)"])
    }

    func testFailedActivationDoesNotLaunchADuplicateOrFallThroughToTerminal() async {
        let fixture = Fixture()
        fixture.running = [hermesBundle, "com.apple.Terminal"]
        fixture.activationResult = false

        let opened = await fixture.open("hermes")

        XCTAssertFalse(opened)
        XCTAssertEqual(fixture.events, ["activate:\(hermesBundle)"])
    }

    func testClosedHermesOpensOnlyItsInstalledNativeAppAndWaitsForCompletion() async {
        let fixture = Fixture()
        fixture.running = ["com.apple.Terminal"]

        let opened = await fixture.open("hermes")

        XCTAssertTrue(opened)
        XCTAssertEqual(fixture.events, [
            "lookup:\(hermesBundle)", "validate", "launch:\(hermesBundle)", "completed",
        ])
        XCTAssertEqual(fixture.openedURLs, [fixture.installedURL!])
    }

    func testLaunchFailureReturnsFalseAfterCompletionSoRecoveryStaysVisible() async {
        let fixture = Fixture()
        fixture.launchResult = false

        let opened = await fixture.open("hermes")

        XCTAssertFalse(opened)
        XCTAssertEqual(fixture.events.last, "completed")
        XCTAssertEqual(fixture.openedURLs.count, 1)
    }

    func testMissingOrWrongInstalledApplicationCannotLaunch() async {
        let missing = Fixture()
        missing.installedURL = nil
        let missingOpened = await missing.open("hermes")
        XCTAssertFalse(missingOpened)
        XCTAssertTrue(missing.openedURLs.isEmpty)

        let wrongBundle = Fixture()
        wrongBundle.installedBundle = "com.example.other-app"
        let wrongOpened = await wrongBundle.open("hermes")
        XCTAssertFalse(wrongOpened)
        XCTAssertTrue(wrongBundle.openedURLs.isEmpty)

        for url in [
            URL(string: "https://example.invalid/Hermes.app")!,
            URL(fileURLWithPath: "/fixture/Hermes.command"),
        ] {
            let invalidURL = Fixture()
            invalidURL.installedURL = url
            let opened = await invalidURL.open("hermes")
            XCTAssertFalse(opened)
            XCTAssertTrue(invalidURL.openedURLs.isEmpty)
            XCTAssertFalse(invalidURL.events.contains("validate"))
        }
    }

    func testUnknownAndTerminalOnlySourcesNeverUseGenericTerminalFallback() async {
        for source in ["unknown-source", "claude-code"] {
            let fixture = Fixture()
            fixture.running = ["com.apple.Terminal"]

            let opened = await fixture.open(source)

            XCTAssertFalse(opened)
            XCTAssertTrue(fixture.events.isEmpty)
        }
    }

    func testOpenClawAppFallbackUsesOnlyItsFixedNativeBundle() async {
        let fixture = Fixture()
        fixture.installedURL = URL(fileURLWithPath: "/fixture/OpenClaw.app")
        fixture.installedBundle = "ai.openclaw.mac"
        fixture.running = ["com.apple.Terminal"]

        let opened = await fixture.open("openclaw")

        XCTAssertTrue(opened)
        XCTAssertEqual(fixture.events, [
            "lookup:ai.openclaw.mac", "validate", "launch:ai.openclaw.mac", "completed",
        ])
    }

    @MainActor
    private final class Fixture {
        var running: Set<String> = []
        var installedURL: URL? = URL(fileURLWithPath: "/fixture/Hermes.app")
        var installedBundle: String? = "com.nousresearch.hermes"
        var activationResult = true
        var launchResult = true
        var events: [String] = []
        var openedURLs: [URL] = []

        func open(_ source: String) async -> Bool {
            await SourceAppResolver.openNativeApp(
                for: source,
                runningBundleIdentifiers: running,
                activateRunning: { candidate in
                    self.events.append("activate:\(candidate)")
                    return self.activationResult
                },
                installedApplication: { candidate in
                    self.events.append("lookup:\(candidate)")
                    return self.installedURL
                },
                bundleIdentifier: { _ in
                    self.events.append("validate")
                    return self.installedBundle
                },
                openInstalled: { url, candidate in
                    self.openedURLs.append(url)
                    self.events.append("launch:\(candidate)")
                    await Task.yield()
                    self.events.append("completed")
                    return self.launchResult
                }
            )
        }
    }
}
