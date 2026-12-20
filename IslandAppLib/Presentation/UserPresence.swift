import CoreGraphics
import Foundation

/// Whether the person is at the Mac, read from what macOS already says about
/// the session when asked: the displays asleep, the screen locked, another
/// user switched in, or no keyboard, mouse or trackpad input for a while.
///
/// Every signal is read on demand, as a flag or one number. No input event is
/// seen, tapped or monitored, nothing is stored, and no permission is needed.
struct UserPresenceSignals: Equatable, Sendable {
    var displaysAsleep = false
    var screenLocked = false
    var onConsole = true
    /// Seconds since the last keyboard, mouse or trackpad input.
    var idleSeconds: TimeInterval = 0

    var isAway: Bool {
        displaysAsleep || screenLocked || !onConsole
            || (idleSeconds.isFinite && idleSeconds >= UserPresence.idleLimit)
    }
}

enum UserPresence {
    /// Two minutes without input is away. Reading or watching something
    /// longer only means an alert waits until the next touch of the mouse.
    static let idleLimit: TimeInterval = 120
    /// Back means back for this long, so an alert does not land in the middle
    /// of unlocking or waking the displays.
    static let settle: TimeInterval = 1
    /// How often the person's return is looked for, and only while something
    /// is waiting for it.
    static let pollInterval: TimeInterval = 1

    static func current() -> UserPresenceSignals {
        // Only these two flags are read from the session; nothing else in it
        // is looked at or kept.
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let anyInput = CGEventType(rawValue: ~0)
        return UserPresenceSignals(
            displaysAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0,
            screenLocked: (session?["CGSSessionScreenIsLocked"] as? Bool) == true,
            onConsole: (session?[kCGSessionOnConsoleKey] as? Bool) ?? true,
            idleSeconds: anyInput.map {
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
            } ?? 0
        )
    }
}

/// Tells when the person has been back for `UserPresence.settle`.
struct UserPresenceReturn: Sendable {
    private var presentSince: Date?

    /// True once, after the person has been present for the settle time.
    mutating func update(away: Bool, now: Date) -> Bool {
        guard !away else { presentSince = nil; return false }
        guard let since = presentSince else { presentSince = now; return false }
        let present = now.timeIntervalSince(since)
        guard present.isFinite, present >= 0 else { presentSince = now; return false }
        return present >= UserPresence.settle
    }
}
