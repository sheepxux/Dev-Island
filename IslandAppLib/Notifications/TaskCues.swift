import AppKit
import IslandCore

/// The cues of live task events, as Vibe Island has them: each event has
/// its own switch, there is one volume, and one switch mutes them all.
///
/// A cue is played by Dev Island itself, not carried by a notification
/// banner, so a task that finishes is heard although its banner is off by
/// default. The other side of that: a cue no longer follows macOS's
/// notification rules. It plays while a Focus is on, and while the screen is
/// locked unless `quietWhenLockedKey` is on.
public enum TaskCuePreferences {
    public static let waitingKey = "island.sounds.waiting"
    public static let failedKey = "island.sounds.failed"
    public static let completedKey = "island.sounds.completed"
    public static let volumeKey = "island.sounds.volume"
    /// No cue and no automatic opening while the screen is locked or the
    /// displays are asleep. Off by default, as in Vibe Island.
    public static let quietWhenLockedKey = "island.quiet.whenLocked"
    /// The island stays out of recordings, screen sharing and screenshots.
    /// Off by default: it also leaves the island out of the user's own.
    public static let hideFromScreenCaptureKey = "island.quiet.hideFromScreenCapture"

    /// Vibe Island's default: a cue should be noticed, not startle.
    public static let defaultVolume = 0.3

    public static func registerDefaults(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            IslandCue.sessionStart.enabledKey: true,
            QuietHours.enabledKey: false,
            QuietHours.startKey: QuietHours.defaultStart,
            QuietHours.endKey: QuietHours.defaultEnd,
            waitingKey: true,
            failedKey: true,
            completedKey: true,
            volumeKey: defaultVolume,
            quietWhenLockedKey: false,
            hideFromScreenCaptureKey: false,
        ])
    }

    static func key(for kind: TaskNotificationKind) -> String {
        switch kind {
        case .waiting: waitingKey
        case .failed: failedKey
        case .completed: completedKey
        }
    }

    /// The event's own switch, under the one that mutes every cue.
    static func isEnabled(_ kind: TaskNotificationKind, in defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: TaskNotificationPreferences.signalSoundsKey) as? Bool ?? true)
            && (defaults.object(forKey: key(for: kind)) as? Bool ?? true)
    }

    /// Between silent and the system's output volume; anything else stored
    /// there reads as the default.
    static func volume(in defaults: UserDefaults = .standard) -> Float {
        guard let stored = defaults.object(forKey: volumeKey) as? Double, stored.isFinite else {
            return Float(defaultVolume)
        }
        return Float(min(max(stored, 0), 1))
    }
}

/// Every sound Dev Island plays for a live event. Vibe Island has one for a
/// session starting as well as for the three that ask for attention or
/// report an ending.
enum IslandCue: String, CaseIterable, Identifiable {
    case sessionStart
    case waiting
    case failed
    case completed

    var id: String { rawValue }

    init(_ kind: TaskNotificationKind) {
        switch kind {
        case .waiting: self = .waiting
        case .failed: self = .failed
        case .completed: self = .completed
        }
    }

    /// The cue's own sound, bundled with the App.
    var bundledFileName: String {
        switch self {
        case .sessionStart: "DevIsland-Started.wav"
        case .waiting: TaskNotificationKind.waiting.signalSoundFileName
        case .failed: TaskNotificationKind.failed.signalSoundFileName
        case .completed: TaskNotificationKind.completed.signalSoundFileName
        }
    }

    /// The cue's own switch. On for every cue until the owner turns it off.
    var enabledKey: String {
        switch self {
        case .sessionStart: "island.sounds.sessionStart"
        case .waiting: TaskCuePreferences.waitingKey
        case .failed: TaskCuePreferences.failedKey
        case .completed: TaskCuePreferences.completedKey
        }
    }

    /// Where the chosen sound is stored (`CueSound`).
    var soundKey: String { "island.sounds.choice.\(rawValue)" }

    /// A stronger cue may cut into a weaker one that has just played
    /// (`TaskSignalSoundGate`); a session starting never cuts in.
    var priority: Int {
        switch self {
        case .sessionStart: 0
        case .completed: 1
        case .waiting: 2
        case .failed: 3
        }
    }

    func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: TaskNotificationPreferences.signalSoundsKey) as? Bool ?? true)
            && (defaults.object(forKey: enabledKey) as? Bool ?? true)
    }
}

/// What a cue sounds like: its own bundled sound, or one of the sounds that
/// come with macOS. Vibe Island offers the same two kinds (and importing a
/// file, which Dev Island does not have).
enum CueSound: Hashable {
    case builtIn
    case system(String)

    /// The alert sounds in /System/Library/Sounds, by the names `NSSound`
    /// knows them by. A fixed list: nothing is read from disk to build it.
    static let systemNames = ["Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero",
                              "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"]

    /// Anything that is not one of the system sounds reads as the cue's own.
    init(storedValue: String?) {
        if let stored = storedValue, stored.hasPrefix("system:"),
           case let name = String(stored.dropFirst("system:".count)), Self.systemNames.contains(name) {
            self = .system(name)
        } else {
            self = .builtIn
        }
    }

    var storedValue: String {
        switch self {
        case .builtIn: ""
        case .system(let name): "system:\(name)"
        }
    }

    static func chosen(for cue: IslandCue, in defaults: UserDefaults = .standard) -> CueSound {
        CueSound(storedValue: defaults.string(forKey: cue.soundKey))
    }
}

/// Hours in which no cue plays, as Vibe Island's quiet hours: a start and
/// an end on the clock, which may lie on either side of midnight. Only
/// sound is held back; the island shows and opens as at any other time.
enum QuietHours {
    static let enabledKey = "island.sounds.quietHours"
    static let startKey = "island.sounds.quietHours.start"
    static let endKey = "island.sounds.quietHours.end"
    /// Minutes after midnight: 22:00 to 08:00 until the owner changes them.
    static let defaultStart = 22 * 60
    static let defaultEnd = 8 * 60

    /// Whether `minute` (of the day) lies in the window from `start` up to
    /// but not including `end`. A window whose ends coincide is empty.
    static func contains(minute: Int, start: Int, end: Int) -> Bool {
        let day = 24 * 60
        let minute = ((minute % day) + day) % day
        let start = ((start % day) + day) % day
        let end = ((end % day) + day) % day
        if start == end { return false }
        return start < end ? (minute >= start && minute < end) : (minute >= start || minute < end)
    }

    static func minutes(_ key: String, default fallback: Int, in defaults: UserDefaults) -> Int {
        guard let stored = defaults.object(forKey: key) as? Int, (0..<(24 * 60)).contains(stored) else {
            return fallback
        }
        return stored
    }

    static func isActive(at date: Date = .now, calendar: Calendar = .current,
                         defaults: UserDefaults = .standard) -> Bool {
        guard defaults.bool(forKey: enabledKey) else { return false }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return contains(minute: (parts.hour ?? 0) * 60 + (parts.minute ?? 0),
                        start: minutes(startKey, default: defaultStart, in: defaults),
                        end: minutes(endKey, default: defaultEnd, in: defaults))
    }
}

/// Which cue a live change of state has, whatever the banner switches say.
enum TaskCuePolicy {
    /// A session counts as starting when it is first seen already working
    /// and its Agent reported it starting within this long.
    static let sessionStartWindow: TimeInterval = 30

    /// A session that has just started, by its Agent's own word
    /// (`AgentTask.sessionStartedAt`): Claude Code's and Codex's session
    /// start, or the creation time in Codex's session log. When Dev Island
    /// first heard of a session says nothing: after a relaunch, or once a
    /// long-idle session has dropped off the list, an old session is "new"
    /// to it. Agents that report no start have no start cue. Subagents are
    /// not announced, and neither is a session first seen waiting or ended.
    static func startsSession(_ transition: TaskTransition, now: Date = .now) -> Bool {
        guard transition.oldStatus == nil, transition.newStatus == .running,
              transition.task.parentIdentity == nil,
              let started = transition.task.sessionStartedAt else { return false }
        let age = now.timeIntervalSince(started)
        return age >= -5 && age < sessionStartWindow
    }

    /// The session-start cue for this change now, if it has one, this is
    /// not a quiet scene and its switches are on.
    static func sessionStartCue(for transition: TaskTransition, quiet: Bool, now: Date = .now,
                                defaults: UserDefaults = .standard) -> IslandCue? {
        guard !quiet, startsSession(transition, now: now), IslandCue.sessionStart.isEnabled(in: defaults) else {
            return nil
        }
        return .sessionStart
    }

    /// The same rule the banners use with both of their switches on: a
    /// session seen for the first time has no cue (it is the list loading,
    /// not something that just happened), and a turn the user stopped is
    /// not a failure to be told about.
    static func cue(for transition: TaskTransition) -> TaskNotificationKind? {
        TaskNotificationKind.decide(for: transition, attentionRequired: true, completions: true)
    }

    /// The cue to play for this change now, if any: the event has one, this
    /// is not a quiet scene, and neither its own switch nor the one that
    /// mutes every cue is off.
    static func cue(for transition: TaskTransition, quiet: Bool,
                    defaults: UserDefaults = .standard) -> TaskNotificationKind? {
        guard !quiet, let kind = cue(for: transition),
              TaskCuePreferences.isEnabled(kind, in: defaults) else { return nil }
        return kind
    }
}

/// Scenes in which Dev Island keeps to itself: no cue, and the island does
/// not open on its own. What happened still shows on the island (the
/// waiting light and its count, the dot of an unread result).
enum QuietScenes {
    /// Locked, or the displays asleep: nobody is looking, and a Mac that
    /// chimes in an empty room is what the switch is for.
    static func isQuiet(_ signals: UserPresenceSignals, quietWhenLocked: Bool) -> Bool {
        quietWhenLocked && (signals.screenLocked || signals.displaysAsleep)
    }

    @MainActor
    static func isActive(defaults: UserDefaults = .standard) -> Bool {
        // The switch is read first, so nothing of the session is looked at
        // while it is off.
        guard defaults.bool(forKey: TaskCuePreferences.quietWhenLockedKey) else { return false }
        return isQuiet(UserPresence.current(), quietWhenLocked: true)
    }

    /// Recording or sharing the screen. macOS does not tell an app whether
    /// that is going on, and Dev Island asks no private interface, so the
    /// island is kept out of every capture instead (`NSWindow.SharingType.none`,
    /// checked to work on macOS 27): whoever watches never sees it or a
    /// request's command, and the user still does.
    static func sharingType(defaults: UserDefaults = .standard) -> NSWindow.SharingType {
        defaults.bool(forKey: TaskCuePreferences.hideFromScreenCaptureKey) ? .none : .readOnly
    }
}

/// Plays the bundled cues through `NSSound`.
@MainActor
final class TaskCuePlayer {
    static let shared = TaskCuePlayer()

    private var active: NSSound?

    @discardableResult
    func play(_ kind: TaskNotificationKind, volume: Float) -> Bool {
        play(IslandCue(kind), volume: volume)
    }

    /// Plays the cue with the sound chosen for it. False when the sound is
    /// not there (a test host, a broken build, a system sound macOS no
    /// longer ships) or the system would not play it.
    @discardableResult
    func play(_ cue: IslandCue, volume: Float, sound choice: CueSound? = nil) -> Bool {
        let loaded: NSSound?
        switch choice ?? CueSound.chosen(for: cue) {
        case .system(let name):
            // A fresh copy: the shared named instance may be playing.
            loaded = (NSSound(named: name)?.copy() as? NSSound) ?? Self.bundled(cue)
        case .builtIn:
            loaded = Self.bundled(cue)
        }
        guard let sound = loaded else { return false }
        // One cue at a time: the gate has already decided this one may
        // cut in.
        active?.stop()
        active = sound
        sound.volume = volume
        return sound.play()
    }

    private static func bundled(_ cue: IslandCue) -> NSSound? {
        let file = cue.bundledFileName as NSString
        guard let url = Bundle.main.url(forResource: file.deletingPathExtension,
                                        withExtension: file.pathExtension) else { return nil }
        return NSSound(contentsOf: url, byReference: false)
    }
}

/// The panel header's mute button: what it shows and says.
enum PanelCueMutePresentation {
    static func symbol(soundsOn: Bool) -> String {
        soundsOn ? "speaker.wave.2" : "speaker.slash"
    }

    /// What a click does.
    static func actionKey(soundsOn: Bool) -> String {
        soundsOn ? "Mute Cues" : "Turn Cues On"
    }

    /// What is true now, for VoiceOver.
    static func stateKey(soundsOn: Bool) -> String {
        soundsOn ? "Cues are on" : "Cues are muted"
    }
}
