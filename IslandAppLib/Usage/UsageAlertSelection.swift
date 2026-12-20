import Foundation
import IslandCore

/// Which of the policy's alerts the user asked to be shown, by window, the
/// way Vibe Island's Usage settings offer it: one box for the 5-hour window
/// and one for windows of 7 days and longer.
///
/// It only chooses among alerts the policy already produced. The policy's
/// own bookkeeping is untouched, so ticking a box later never brings back an
/// alert for something that already happened.
enum UsageAlertSelection {
    enum WindowGroup: Equatable, Sendable {
        /// Shorter than seven days: in practice the 5-hour window.
        case short
        /// Seven days and longer.
        case long

        init(durationMinutes: Int) {
            self = durationMinutes >= 10_080 ? .long : .short
        }
    }

    /// A used-up window is always announced. The threshold alert and the
    /// new-window alert each follow their own box for the window's group;
    /// the new-window alert also has a switch of its own.
    static func allows(_ kind: UsageAlertPolicy.Alert.Kind, durationMinutes: Int,
                       in defaults: UserDefaults = .standard) -> Bool {
        let group = WindowGroup(durationMinutes: durationMinutes)
        switch kind {
        case .exhausted:
            return true
        case .approachingLimit:
            return defaults.bool(forKey: group == .short
                ? UsagePreferences.alertShortWindowsKey : UsagePreferences.alertLongWindowsKey)
        case .resetConfirmed:
            return defaults.bool(forKey: UsagePreferences.resetAlertsEnabledKey)
                && defaults.bool(forKey: group == .short
                    ? UsagePreferences.resetAlertShortWindowsKey : UsagePreferences.resetAlertLongWindowsKey)
        }
    }

    static func allows(_ alert: UsageAlertPolicy.Alert, in defaults: UserDefaults = .standard) -> Bool {
        allows(alert.kind, durationMinutes: alert.window.durationMinutes, in: defaults)
    }
}
