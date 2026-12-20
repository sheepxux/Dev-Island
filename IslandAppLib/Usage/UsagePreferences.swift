import Foundation
import IslandCore

/// Which number a usage window shows (contract v7.2.112): how much of it
/// is used, or how much is left.
///
/// Vibe Island's Usage settings have a "show value" menu that reads "used"
/// (hands-on, 2026-12-02; the menu could not be opened), and its changelog
/// for 1.0.18 names the two modes, "used" and "remaining". What the island
/// looks like in the second was not seen: the rules below are Dev Island's.
///
/// Only the number changes. When a window counts as tight, which window
/// the collapsed island picks and when an alert is sent all stay on the
/// used percent, so the same moments turn red and notify in either mode.
public enum UsageValueMode: String, CaseIterable, Sendable {
    case used
    case remaining

    public static let preferenceKey = "devIsland.usage.valueMode"
    public static let defaultValue: UsageValueMode = .used

    /// An unknown stored value reads as the default.
    public static func stored(_ rawValue: String?) -> UsageValueMode {
        rawValue.flatMap(UsageValueMode.init(rawValue:)) ?? defaultValue
    }

    public static func current(in defaults: UserDefaults = .standard) -> UsageValueMode {
        stored(defaults.string(forKey: preferenceKey))
    }

    /// The whole percent the short strips show: the used percent rounded
    /// down, or what that leaves of 100. The two always add up, and a
    /// window is never shown as empty before it is: 99.6 used reads "99%"
    /// or "1%", not "100%" or "0%".
    public func wholePercent(used usedPercent: Double) -> Int {
        let used = Int(min(max(usedPercent, 0), 100).rounded(.down))
        return self == .used ? used : 100 - used
    }

    /// The same for the bar in Settings: how full it is drawn.
    public func fraction(used usedPercent: Double) -> Double {
        let used = min(max(usedPercent, 0), 100)
        return self == .used ? used : 100 - used
    }
}

/// Which provider's usage leads (contract v7.2.115).
///
/// Vibe Island's Usage settings have a "preferred provider" menu whose
/// value read as automatic, following the session (hands-on, 2026-12-02;
/// the menu could not be opened), and its changelog for 1.0.21 names the
/// choices Auto, Claude and Codex. Its own usage strip shows one provider
/// at a time; Dev Island's shows every provider side by side, so what the
/// choice does here is Dev Island's own: the chosen provider stands first
/// in the strip, where it is also the last to be left out of a narrow one,
/// and it is the provider the collapsed island shows. Automatic is what
/// Dev Island did before there was a choice.
public enum UsagePreferredProvider: String, CaseIterable, Sendable {
    case automatic = "auto"
    case codex
    case claudeCode = "claude-code"
    case antigravity

    public static let preferenceKey = "devIsland.usage.preferredProvider"
    public static let defaultValue: UsagePreferredProvider = .automatic

    /// An unknown stored value reads as the default.
    public static func stored(_ rawValue: String?) -> UsagePreferredProvider {
        rawValue.flatMap(UsagePreferredProvider.init(rawValue:)) ?? defaultValue
    }

    public static func current(in defaults: UserDefaults = .standard) -> UsagePreferredProvider {
        stored(defaults.string(forKey: preferenceKey))
    }

    /// The Agent source id of the chosen provider; none for automatic.
    public var source: String? { self == .automatic ? nil : rawValue }

    /// The provider's own name, the same in every interface language;
    /// none for automatic, whose word is translated where it is shown.
    public var providerName: String? {
        switch self {
        case .automatic: return nil
        case .codex: return "Codex"
        case .claudeCode: return "Claude Code"
        case .antigravity: return "Antigravity"
        }
    }

    /// The choice that counts among the providers whose usage is on. A
    /// provider that is off leads nothing, so the choice reads as
    /// automatic until its usage is turned on again; what is stored stays.
    public func effective(among sources: [String]) -> UsagePreferredProvider {
        guard let source, sources.contains(source) else { return .automatic }
        return self
    }

    /// The sources of the providers whose usage is on, in the order the
    /// usage strip lists them.
    public static func sources(codex: Bool, claudeCode: Bool, antigravity: Bool) -> [String] {
        zip([UsagePreferredProvider.codex, .claudeCode, .antigravity], [codex, claudeCode, antigravity])
            .compactMap { $1 ? $0.source : nil }
    }

    /// What Settings offers: automatic, then each provider that is on.
    public static func choices(among sources: [String]) -> [UsagePreferredProvider] {
        allCases.filter { $0 == .automatic || $0.source.map(sources.contains) == true }
    }

    /// The chosen provider first, the others in the order they had.
    public func ordered<Element>(_ elements: [Element], source: (Element) -> String) -> [Element] {
        guard let chosen = self.source else { return elements }
        return elements.filter { source($0) == chosen } + elements.filter { source($0) != chosen }
    }
}

public enum UsagePreferences {
    public static let localInsightsEnabledKey = "devIsland.usage.localInsightsEnabled"
    /// Claude Code's limits, received as its status line command. Its own
    /// opt-in: turning it on changes a setting in Claude Code.
    public static let claudeEnabledKey = "devIsland.usage.claudeStatusLineEnabled"
    /// Antigravity's limits, received as the status line command of its
    /// terminal CLI. Its own opt-in: turning it on changes a setting there.
    public static let antigravityEnabledKey = "devIsland.usage.antigravityStatusLineEnabled"
    public static let alertsEnabledKey = "devIsland.usage.alertsEnabled"
    public static let alertThresholdKey = "devIsland.usage.alertThreshold"
    /// Which windows the threshold alert covers, and whether a window that
    /// starts over is announced and for which windows. All on by default:
    /// what the alerts did before these could be chosen.
    public static let alertShortWindowsKey = "devIsland.usage.alertWindows.short"
    public static let alertLongWindowsKey = "devIsland.usage.alertWindows.long"
    public static let resetAlertsEnabledKey = "devIsland.usage.resetAlertsEnabled"
    public static let resetAlertShortWindowsKey = "devIsland.usage.resetAlertWindows.short"
    public static let resetAlertLongWindowsKey = "devIsland.usage.resetAlertWindows.long"
    public static let allowedThresholds = [50, 80, 90]
    public static let defaultThreshold = 80

    public static func normalizedThreshold(_ value: Int) -> Int {
        allowedThresholds.contains(value) ? value : defaultThreshold
    }

    public static func registerDefaults(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            localInsightsEnabledKey: false,
            claudeEnabledKey: false,
            antigravityEnabledKey: false,
            alertsEnabledKey: false,
            alertThresholdKey: defaultThreshold,
            alertShortWindowsKey: true,
            alertLongWindowsKey: true,
            resetAlertsEnabledKey: true,
            resetAlertShortWindowsKey: true,
            resetAlertLongWindowsKey: true,
            UsageValueMode.preferenceKey: UsageValueMode.defaultValue.rawValue,
            UsagePreferredProvider.preferenceKey: UsagePreferredProvider.defaultValue.rawValue,
        ])
    }

    /// The switch that turns one provider's usage on.
    public static func enabledKey(for provider: AgentUsageSnapshot.Provider) -> String {
        switch provider {
        case .codex: return localInsightsEnabledKey
        case .claudeCode: return claudeEnabledKey
        case .antigravity: return antigravityEnabledKey
        }
    }

    /// A provider's alerts need that provider's own switch and the shared
    /// alerts switch. One provider's switch never stands in for another's.
    public static func alertsEnabled(
        for provider: AgentUsageSnapshot.Provider,
        in defaults: UserDefaults = .standard
    ) -> Bool {
        defaults.bool(forKey: enabledKey(for: provider)) && defaults.bool(forKey: alertsEnabledKey)
    }

    /// Whether any usage alert could be delivered, which is when macOS may
    /// be asked for permission to notify.
    public static func anyAlertsEnabled(in defaults: UserDefaults = .standard) -> Bool {
        alertsEnabled(for: .codex, in: defaults) || alertsEnabled(for: .claudeCode, in: defaults)
            || alertsEnabled(for: .antigravity, in: defaults)
    }
}
