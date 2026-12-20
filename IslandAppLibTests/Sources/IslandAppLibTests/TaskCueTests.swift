import AppKit
import IslandCore
import XCTest
@testable import IslandAppLib

/// Cues are the events' own (contract v7.2.53): Dev Island plays them
/// itself, each has a switch, and a quiet scene holds them back.
final class TaskCueTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suiteName = "TaskCueTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        TaskNotificationPreferences.registerDefaults(in: defaults)
        TaskCuePreferences.registerDefaults(in: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func task(_ status: TaskStatus, phase: String? = nil) -> AgentTask {
        AgentTask(id: "session", source: "codex", title: "DevLand", status: status, currentPhase: phase,
                  createdAt: .now, updatedAt: .now, taskURL: "file:///tmp/DevLand")
    }

    private func change(to status: TaskStatus, from old: TaskStatus? = .running, phase: String? = nil) -> TaskTransition {
        TaskTransition(task: task(status, phase: phase), oldStatus: old)
    }

    func testEveryLiveEventHasItsCueWhateverTheBannerSwitchesSay() {
        // Banners for completions are off by default; the cue is not theirs.
        XCTAssertFalse(defaults.bool(forKey: TaskNotificationPreferences.completionsKey))
        XCTAssertEqual(TaskCuePolicy.cue(for: change(to: .completed), quiet: false, defaults: defaults), .completed)
        XCTAssertEqual(TaskCuePolicy.cue(for: change(to: .waiting), quiet: false, defaults: defaults), .waiting)
        XCTAssertEqual(TaskCuePolicy.cue(for: change(to: .failed), quiet: false, defaults: defaults), .failed)

        defaults.set(false, forKey: TaskNotificationPreferences.attentionRequiredKey)
        XCTAssertEqual(TaskCuePolicy.cue(for: change(to: .waiting), quiet: false, defaults: defaults), .waiting,
                       "turning the banner off does not silence the cue")
    }

    func testWhatIsNotNewsHasNoCue() {
        XCTAssertNil(TaskCuePolicy.cue(for: change(to: .waiting, from: nil), quiet: false, defaults: defaults),
                     "a session seen for the first time is the list loading")
        XCTAssertNil(TaskCuePolicy.cue(for: change(to: .completed, from: .completed), quiet: false, defaults: defaults))
        XCTAssertNil(TaskCuePolicy.cue(for: change(to: .running, from: .waiting), quiet: false, defaults: defaults))
        XCTAssertNil(TaskCuePolicy.cue(for: change(to: .failed, phase: CodexSessionPhase.interrupted),
                                       quiet: false, defaults: defaults),
                     "the user stopped that turn themselves")
    }

    func testEachEventHasItsOwnSwitchUnderTheOneThatMutesAll() {
        for kind in [TaskNotificationKind.waiting, .failed, .completed] {
            XCTAssertTrue(TaskCuePreferences.isEnabled(kind, in: defaults), "on by default, as in Vibe Island")
        }
        defaults.set(false, forKey: TaskCuePreferences.completedKey)
        XCTAssertNil(TaskCuePolicy.cue(for: change(to: .completed), quiet: false, defaults: defaults))
        XCTAssertEqual(TaskCuePolicy.cue(for: change(to: .failed), quiet: false, defaults: defaults), .failed)

        defaults.set(true, forKey: TaskCuePreferences.completedKey)
        defaults.set(false, forKey: TaskNotificationPreferences.signalSoundsKey)
        for status: TaskStatus in [.waiting, .failed, .completed] {
            XCTAssertNil(TaskCuePolicy.cue(for: change(to: status), quiet: false, defaults: defaults),
                         "the mute switch silences every cue")
        }
        XCTAssertEqual(Set([TaskNotificationKind.waiting, .failed, .completed].map(TaskCuePreferences.key(for:))).count, 3)
    }

    func testTheVolumeDefaultsToVibeIslandsThirtyPerCentAndStaysInRange() {
        XCTAssertEqual(TaskCuePreferences.volume(in: defaults), 0.3, accuracy: 0.0001)
        defaults.set(0.8, forKey: TaskCuePreferences.volumeKey)
        XCTAssertEqual(TaskCuePreferences.volume(in: defaults), 0.8, accuracy: 0.0001)
        defaults.set(7.0, forKey: TaskCuePreferences.volumeKey)
        XCTAssertEqual(TaskCuePreferences.volume(in: defaults), 1)
        defaults.set(-2.0, forKey: TaskCuePreferences.volumeKey)
        XCTAssertEqual(TaskCuePreferences.volume(in: defaults), 0)
        defaults.set(Double.nan, forKey: TaskCuePreferences.volumeKey)
        XCTAssertEqual(TaskCuePreferences.volume(in: defaults), 0.3, accuracy: 0.0001)
        defaults.set("loud", forKey: TaskCuePreferences.volumeKey)
        XCTAssertEqual(TaskCuePreferences.volume(in: defaults), 0.3, accuracy: 0.0001)
    }

    func testAQuietSceneHoldsEveryCueBack() {
        for status: TaskStatus in [.waiting, .failed, .completed] {
            XCTAssertNil(TaskCuePolicy.cue(for: change(to: status), quiet: true, defaults: defaults),
                         "approvals included, as in Vibe Island")
        }
    }

    func testLockedOrAsleepIsQuietOnlyWhenTheSwitchIsOn() {
        let locked = UserPresenceSignals(screenLocked: true)
        let asleep = UserPresenceSignals(displaysAsleep: true)
        let idle = UserPresenceSignals(idleSeconds: 3_600)
        XCTAssertFalse(defaults.bool(forKey: TaskCuePreferences.quietWhenLockedKey), "off by default, as in Vibe Island")
        XCTAssertFalse(QuietScenes.isQuiet(locked, quietWhenLocked: false))
        XCTAssertFalse(QuietScenes.isQuiet(asleep, quietWhenLocked: false))
        XCTAssertTrue(QuietScenes.isQuiet(locked, quietWhenLocked: true))
        XCTAssertTrue(QuietScenes.isQuiet(asleep, quietWhenLocked: true))
        XCTAssertFalse(QuietScenes.isQuiet(UserPresenceSignals(), quietWhenLocked: true))
        XCTAssertFalse(QuietScenes.isQuiet(idle, quietWhenLocked: true),
                       "sitting still at an unlocked Mac is not a quiet scene")
    }

    /// Contract v7.2.87: the island leaves screen captures only when asked.
    func testTheIslandLeavesScreenCapturesOnlyWhenTheSwitchIsOn() {
        XCTAssertFalse(defaults.bool(forKey: TaskCuePreferences.hideFromScreenCaptureKey),
                       "off by default: it also leaves the island out of the user's own screenshots")
        XCTAssertEqual(QuietScenes.sharingType(defaults: defaults), .readOnly)
        defaults.set(true, forKey: TaskCuePreferences.hideFromScreenCaptureKey)
        XCTAssertEqual(QuietScenes.sharingType(defaults: defaults), .none)
        defaults.set(false, forKey: TaskCuePreferences.hideFromScreenCaptureKey)
        XCTAssertEqual(QuietScenes.sharingType(defaults: defaults), .readOnly)
    }

    /// The window a capture would take: with `.none` macOS's own
    /// `screencapture` makes no image of it at all.
    @MainActor
    func testAWindowMarkedNotToBeCapturedIsLeftOutOfACapture() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("capture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func captured(_ type: NSWindow.SharingType) throws -> Bool {
            let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 60, height: 40), styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.backgroundColor = .systemTeal
            window.sharingType = type
            window.orderFrontRegardless()
            defer { window.orderOut(nil); window.close() }
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let file = folder.appendingPathComponent("\(type.rawValue).png")
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", file.path]
            capture.standardError = FileHandle.nullDevice
            try capture.run()
            capture.waitUntilExit()
            return FileManager.default.fileExists(atPath: file.path)
        }
        guard try captured(.readOnly) else {
            throw XCTSkip("This host gives no screen captures (no Screen Recording access).")
        }
        XCTAssertFalse(try captured(.none))
    }

    @MainActor
    func testWithTheSwitchOffNothingOfTheSessionMakesAQuietScene() {
        XCTAssertFalse(QuietScenes.isActive(defaults: defaults))
    }

    func testTheHeaderButtonSaysWhatAClickDoesAndWhatIsTrueNow() {
        XCTAssertEqual(PanelCueMutePresentation.symbol(soundsOn: true), "speaker.wave.2")
        XCTAssertEqual(PanelCueMutePresentation.symbol(soundsOn: false), "speaker.slash")
        XCTAssertEqual(PanelCueMutePresentation.actionKey(soundsOn: true), "Mute Cues")
        XCTAssertEqual(PanelCueMutePresentation.actionKey(soundsOn: false), "Turn Cues On")
        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            for on in [true, false] {
                for key in [PanelCueMutePresentation.actionKey(soundsOn: on), PanelCueMutePresentation.stateKey(soundsOn: on)] {
                    XCTAssertFalse(L10n.string(key, language: language).isEmpty)
                }
            }
        }
        XCTAssertNotEqual(L10n.string("Mute Cues", language: .simplifiedChinese), "Mute Cues")
    }

    @MainActor
    func testAPreviewPlaysTheEventsOwnCueAtTheChosenVolume() {
        let notifier = TaskNotifier.shared
        let original = notifier.playCue
        defer { notifier.playCue = original }
        var played: [(TaskNotificationKind, Float)] = []
        notifier.playCue = { played.append(($0, $1)); return true }

        XCTAssertTrue(notifier.previewSignalSound(.failed))
        XCTAssertTrue(notifier.previewSignalSound())
        XCTAssertEqual(played.map(\.0), [.failed, .waiting])
        XCTAssertEqual(played.first?.1, TaskCuePreferences.volume())
    }
}
