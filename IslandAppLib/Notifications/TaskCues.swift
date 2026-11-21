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

    /// Vibe Island's default: a cue should be noticed, not startle.
    public static let defaultVolume = 0.3

    public static func registerDefaults(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            waitingKey: true,
            failedKey: true,
            completedKey: true,
            volumeKey: defaultVolume,
            quietWhenLockedKey: false,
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

/// Which cue a live change of state has, whatever the banner switches say.
enum TaskCuePolicy {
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
}

/// Plays the bundled cues through `NSSound`.
@MainActor
final class TaskCuePlayer {
    static let shared = TaskCuePlayer()

    private var active: NSSound?

    /// False when the cue is not in the bundle (a test host, a broken
    /// build) or the system would not play it.
    @discardableResult
    func play(_ kind: TaskNotificationKind, volume: Float) -> Bool {
        let file = kind.signalSoundFileName as NSString
        guard let url = Bundle.main.url(forResource: file.deletingPathExtension,
                                        withExtension: file.pathExtension),
              let sound = NSSound(contentsOf: url, byReference: false) else {
            return false
        }
        // One cue at a time: the gate has already decided this one may
        // cut in.
        active?.stop()
        active = sound
        sound.volume = volume
        return sound.play()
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
