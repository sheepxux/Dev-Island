import IslandCore
import XCTest
@testable import IslandAppLib

/// A session starting has its own cue; each cue can be the sound of Dev
/// Island's own or one that comes with macOS; and quiet hours hold every
/// cue back, as Vibe Island's sound settings do.
final class IslandCueTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suiteName = "IslandCueTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        TaskNotificationPreferences.registerDefaults(in: defaults)
        TaskCuePreferences.registerDefaults(in: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func appeared(_ status: TaskStatus, created: Date, old: TaskStatus? = nil,
                          parent: TaskIdentity? = nil) -> TaskTransition {
        appeared(status, firstSeen: created, started: created, old: old, parent: parent)
    }

    private func appeared(_ status: TaskStatus, firstSeen: Date, started: Date?, old: TaskStatus? = nil,
                          parent: TaskIdentity? = nil) -> TaskTransition {
        var task = AgentTask(id: "session", source: "codex", title: "DevLand", status: status,
                             createdAt: firstSeen, updatedAt: firstSeen, taskURL: "file:///tmp/DevLand")
        task.parentIdentity = parent
        task.sessionStartedAt = started
        return TaskTransition(task: task, oldStatus: old)
    }

    func testASessionDevIslandHasOnlyJustHeardOfIsNotThereforeStarting() {
        // After a relaunch an old session's next prompt makes a row that is
        // new to Dev Island; so does a long-idle session that had dropped
        // off the list. Neither is a session starting.
        let now = Date()
        XCTAssertFalse(TaskCuePolicy.startsSession(appeared(.running, firstSeen: now, started: nil), now: now))
        XCTAssertFalse(TaskCuePolicy.startsSession(
            appeared(.running, firstSeen: now, started: now.addingTimeInterval(-7_200)), now: now))
        XCTAssertTrue(TaskCuePolicy.startsSession(
            appeared(.running, firstSeen: now.addingTimeInterval(-3_600), started: now.addingTimeInterval(-2)), now: now),
            "the Agent's own word is what counts")
    }

    // MARK: - The cues

    func testEveryCueHasItsOwnSoundAndSwitch() {
        XCTAssertEqual(IslandCue.allCases.count, 4)
        XCTAssertEqual(Set(IslandCue.allCases.map(\.bundledFileName)).count, 4)
        XCTAssertEqual(Set(IslandCue.allCases.map(\.enabledKey)).count, 4)
        XCTAssertEqual(Set(IslandCue.allCases.map(\.soundKey)).count, 4)
        XCTAssertEqual(IslandCue.sessionStart.bundledFileName, "DevIsland-Started.wav")
        XCTAssertEqual(IslandCue(.waiting), .waiting)
        XCTAssertEqual(IslandCue(.failed), .failed)
        XCTAssertEqual(IslandCue(.completed), .completed)
        // The older three keep the keys their switches were stored under.
        XCTAssertEqual(IslandCue.waiting.enabledKey, TaskCuePreferences.waitingKey)
        XCTAssertEqual(IslandCue.failed.bundledFileName, TaskNotificationKind.failed.signalSoundFileName)
    }

    func testEveryCueIsOnUntilItsSwitchOrTheOneForAllIsOff() {
        for cue in IslandCue.allCases { XCTAssertTrue(cue.isEnabled(in: defaults)) }
        defaults.set(false, forKey: IslandCue.sessionStart.enabledKey)
        XCTAssertFalse(IslandCue.sessionStart.isEnabled(in: defaults))
        XCTAssertTrue(IslandCue.completed.isEnabled(in: defaults))
        defaults.set(false, forKey: TaskNotificationPreferences.signalSoundsKey)
        for cue in IslandCue.allCases { XCTAssertFalse(cue.isEnabled(in: defaults)) }
    }

    func testASessionStartingNeverCutsIntoAnotherCue() {
        XCTAssertLessThan(IslandCue.sessionStart.priority, IslandCue.completed.priority)
        var gate = TaskSignalSoundGate()
        let now = Date()
        XCTAssertTrue(gate.shouldEmit(.completed, at: now, enabled: true))
        XCTAssertFalse(gate.shouldEmit(priority: IslandCue.sessionStart.priority, at: now.addingTimeInterval(0.2),
                                       enabled: true))
        XCTAssertTrue(gate.shouldEmit(priority: IslandCue.sessionStart.priority,
                                      at: now.addingTimeInterval(TaskSignalSoundGate.quietWindow + 0.3), enabled: true))
        XCTAssertTrue(gate.shouldEmit(.waiting, at: now.addingTimeInterval(TaskSignalSoundGate.quietWindow + 0.4),
                                      enabled: true), "a request cuts into the start cue")
    }

    // MARK: - A session starting

    func testASessionFirstSeenWorkingSoonAfterItWasCreatedIsStarting() {
        let now = Date()
        XCTAssertTrue(TaskCuePolicy.startsSession(appeared(.running, created: now.addingTimeInterval(-3)), now: now))
        XCTAssertTrue(TaskCuePolicy.startsSession(appeared(.running, created: now.addingTimeInterval(2)), now: now),
                      "a clock a little ahead is still now")
        XCTAssertFalse(TaskCuePolicy.startsSession(appeared(.running, created: now.addingTimeInterval(-3600)), now: now),
                       "the list loading at launch brings in older sessions")
        XCTAssertFalse(TaskCuePolicy.startsSession(appeared(.running, created: now.addingTimeInterval(-30)), now: now))
        XCTAssertFalse(TaskCuePolicy.startsSession(appeared(.running, created: now, old: .completed), now: now),
                       "a new turn of a known session is not a session starting")
        XCTAssertFalse(TaskCuePolicy.startsSession(appeared(.waiting, created: now), now: now))
        XCTAssertFalse(TaskCuePolicy.startsSession(appeared(.completed, created: now), now: now))
        XCTAssertFalse(TaskCuePolicy.startsSession(
            appeared(.running, created: now, parent: TaskIdentity(source: "codex", id: "parent")), now: now),
            "a subagent is not announced")
    }

    func testTheStartCueFollowsItsSwitchAndQuietScenes() {
        let now = Date()
        let start = appeared(.running, created: now)
        XCTAssertEqual(TaskCuePolicy.sessionStartCue(for: start, quiet: false, now: now, defaults: defaults), .sessionStart)
        XCTAssertNil(TaskCuePolicy.sessionStartCue(for: start, quiet: true, now: now, defaults: defaults))
        XCTAssertNil(TaskCuePolicy.cue(for: start, quiet: false, defaults: defaults),
                     "it is not one of the three that banners have")
        defaults.set(false, forKey: IslandCue.sessionStart.enabledKey)
        XCTAssertNil(TaskCuePolicy.sessionStartCue(for: start, quiet: false, now: now, defaults: defaults))
    }

    // MARK: - The choice of sound

    func testACueIsItsOwnSoundUnlessASystemSoundIsChosen() {
        XCTAssertEqual(CueSound.chosen(for: .completed, in: defaults), .builtIn)
        XCTAssertEqual(CueSound(storedValue: nil), .builtIn)
        XCTAssertEqual(CueSound(storedValue: ""), .builtIn)
        XCTAssertEqual(CueSound(storedValue: "system:Glass"), .system("Glass"))
        XCTAssertEqual(CueSound(storedValue: "system:../../etc/passwd"), .builtIn, "only the sounds on the list")
        XCTAssertEqual(CueSound(storedValue: "Glass"), .builtIn)
        XCTAssertEqual(CueSound(storedValue: "system:glass"), .builtIn)
        for name in CueSound.systemNames {
            XCTAssertEqual(CueSound(storedValue: CueSound.system(name).storedValue), .system(name))
        }
        XCTAssertEqual(CueSound.builtIn.storedValue, "")
        defaults.set(CueSound.system("Tink").storedValue, forKey: IslandCue.completed.soundKey)
        XCTAssertEqual(CueSound.chosen(for: .completed, in: defaults), .system("Tink"))
        XCTAssertEqual(CueSound.chosen(for: .failed, in: defaults), .builtIn, "each cue has its own choice")
    }

    func testTheSystemSoundsOnTheListAreTheOnesMacOSShips() {
        XCTAssertEqual(CueSound.systemNames.count, Set(CueSound.systemNames).count)
        for name in CueSound.systemNames {
            XCTAssertTrue(FileManager.default.fileExists(atPath: "/System/Library/Sounds/\(name).aiff"),
                          "\(name) is not in /System/Library/Sounds on this Mac")
        }
    }

    // MARK: - Quiet hours

    func testQuietHoursMayLieOnEitherSideOfMidnight() {
        // 22:00 to 08:00.
        let start = 22 * 60, end = 8 * 60
        XCTAssertTrue(QuietHours.contains(minute: 22 * 60, start: start, end: end))
        XCTAssertTrue(QuietHours.contains(minute: 23 * 60 + 59, start: start, end: end))
        XCTAssertTrue(QuietHours.contains(minute: 0, start: start, end: end))
        XCTAssertTrue(QuietHours.contains(minute: 7 * 60 + 59, start: start, end: end))
        XCTAssertFalse(QuietHours.contains(minute: 8 * 60, start: start, end: end), "the end is the first loud minute")
        XCTAssertFalse(QuietHours.contains(minute: 12 * 60, start: start, end: end))
        XCTAssertFalse(QuietHours.contains(minute: 21 * 60 + 59, start: start, end: end))
        // 13:00 to 14:30, inside one day.
        XCTAssertTrue(QuietHours.contains(minute: 13 * 60, start: 13 * 60, end: 14 * 60 + 30))
        XCTAssertTrue(QuietHours.contains(minute: 14 * 60 + 29, start: 13 * 60, end: 14 * 60 + 30))
        XCTAssertFalse(QuietHours.contains(minute: 14 * 60 + 30, start: 13 * 60, end: 14 * 60 + 30))
        XCTAssertFalse(QuietHours.contains(minute: 3 * 60, start: 13 * 60, end: 14 * 60 + 30))
        // Ends that coincide leave no quiet time at all.
        XCTAssertFalse(QuietHours.contains(minute: 9 * 60, start: 9 * 60, end: 9 * 60))
    }

    func testQuietHoursAreOffUntilTurnedOnAndReadTheClockOnTheWall() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        func at(_ hour: Int, _ minute: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: hour, minute: minute)))
        }
        XCTAssertFalse(QuietHours.isActive(at: try at(23, 0), calendar: calendar, defaults: defaults), "off by default")
        defaults.set(true, forKey: QuietHours.enabledKey)
        XCTAssertTrue(QuietHours.isActive(at: try at(23, 0), calendar: calendar, defaults: defaults))
        XCTAssertTrue(QuietHours.isActive(at: try at(7, 59), calendar: calendar, defaults: defaults))
        XCTAssertFalse(QuietHours.isActive(at: try at(8, 0), calendar: calendar, defaults: defaults))
        defaults.set(13 * 60, forKey: QuietHours.startKey)
        defaults.set(14 * 60, forKey: QuietHours.endKey)
        XCTAssertTrue(QuietHours.isActive(at: try at(13, 30), calendar: calendar, defaults: defaults))
        XCTAssertFalse(QuietHours.isActive(at: try at(23, 0), calendar: calendar, defaults: defaults))
        // A stored time that is not a minute of the day reads as the default.
        defaults.set(99_999, forKey: QuietHours.startKey)
        XCTAssertEqual(QuietHours.minutes(QuietHours.startKey, default: QuietHours.defaultStart, in: defaults), 22 * 60)
    }

    @MainActor
    func testBannersCarryNoSoundInQuietHours() throws {
        var calendar = Calendar.current
        calendar.timeZone = .current
        let night = try XCTUnwrap(calendar.date(bySettingHour: 23, minute: 30, second: 0, of: .now))
        let noon = try XCTUnwrap(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: .now))
        XCTAssertTrue(TaskNotifier.bannerSoundsEnabled(defaults: defaults, now: night))
        defaults.set(true, forKey: QuietHours.enabledKey)
        XCTAssertFalse(TaskNotifier.bannerSoundsEnabled(defaults: defaults, now: night))
        XCTAssertTrue(TaskNotifier.bannerSoundsEnabled(defaults: defaults, now: noon))
        defaults.set(false, forKey: TaskNotificationPreferences.signalSoundsKey)
        XCTAssertFalse(TaskNotifier.bannerSoundsEnabled(defaults: defaults, now: noon))
    }
}
