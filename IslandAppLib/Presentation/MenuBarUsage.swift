import Foundation
import IslandCore

/// Display › "Show Usage in the Menu Bar" (contract v7.2.105): one
/// menu-bar item for each provider, with its windows one above the other.
///
/// What it looks like follows the owner's capture of Vibe Island 1.0.57:
/// in the menu bar the provider's mark and "7d 14%" in the menu bar's own
/// type; in its settings a row for each service with a tick, and a
/// preview that stacks a provider's two windows. Off by default, as it is
/// there. A click opens the island, as its settings say.
///
/// Dev Island's own: the mark is drawn in the menu bar's ink, the percent
/// turns red at the alert threshold, an old reading is drawn quiet, and a
/// provider with nothing to show has no item.
///
/// Nothing new is read: the items draw what the two opt-in usage
/// controllers already hold.
struct MenuBarUsage: Equatable {
    /// The Agent's source id, which also names its logo.
    var source: String
    /// The provider, for VoiceOver.
    var name: String
    /// One or two windows, in the provider's own order: the short window
    /// above the long one.
    var quotas: [Quota]
    /// False for a reading older than the usage strip treats as current:
    /// it stays, drawn quiet.
    var isFresh: Bool
    /// True when the percents are what is left of each window.
    var showsRemaining = false

    struct Quota: Equatable {
        /// The window: "5h", "7d".
        var label: String
        /// "14%".
        var percent: String
        var level: UsageStripPresentation.Level
    }

    static let preferenceKey = "island.appearance.menuBarUsage"
    static let defaultValue = false
    /// What is stacked in one item. A third window would not fit the
    /// menu bar's height.
    static let maxQuotas = 2

    /// A provider's own tick in Settings. On unless the user took it off:
    /// the switch above is what turns the items on.
    static func providerKey(_ source: String) -> String { "\(preferenceKey).\(source)" }

    static func showsProvider(_ source: String, in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: providerKey(source)) as? Bool ?? true
    }

    /// The menu-bar items, in the order the panel's usage strip lists the
    /// providers. A provider is left out when its tick is off, when it has
    /// no reading, or when none of its windows can be shown as a number
    /// (each has reset since, or the reading is from the future).
    static func items(isOn: Bool, readings: [IslandBarUsage.Reading], threshold: Int,
                      mode: UsageValueMode = .used,
                      showsProvider: (String) -> Bool = { _ in true }) -> [MenuBarUsage] {
        guard isOn else { return [] }
        return readings.compactMap { reading in
            guard showsProvider(reading.source) else { return nil }
            return item(reading, threshold: threshold, mode: mode)
        }
    }

    /// One provider's item, whatever the switch and the tick say: Settings
    /// previews it beside the tick.
    static func item(_ reading: IslandBarUsage.Reading, threshold: Int,
                     mode: UsageValueMode = .used) -> MenuBarUsage? {
        guard let snapshot = reading.snapshot else { return nil }
        let quotas = UsageStripPresentation.segments(snapshot, at: reading.referenceDate, threshold: threshold,
                                                     mode: mode)
            .compactMap { segment in
                segment.percent.map { Quota(label: segment.label, percent: $0, level: segment.level) }
            }
            .prefix(maxQuotas)
        guard !quotas.isEmpty else { return nil }
        return MenuBarUsage(
            source: reading.source, name: reading.name, quotas: Array(quotas),
            isFresh: UsageSnapshotPresentation.freshness(snapshot, at: reading.referenceDate) == .fresh,
            showsRemaining: mode == .remaining)
    }

    /// "5h 61%, 7d 43%", for VoiceOver and the tooltip; "5h 39% left,
    /// 7d 57% left" when the numbers are what is left.
    var summary: String {
        quotas.map { showsRemaining ? "\($0.label) \($0.percent) left" : "\($0.label) \($0.percent)" }
            .joined(separator: ", ")
    }
}
