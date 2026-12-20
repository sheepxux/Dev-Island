import Foundation

/// Display › Layout (contract v7.2.101): how much the collapsed island
/// says on a display without a notch.
///
/// - `clean`: the 194 pt island, which leaves the menu bar's icons their
///   room. The default, and what the island was before the setting.
/// - `detailed`: 328 pt, with room for a longer line in the centre and,
///   while something waits, a capsule that says how many.
///
/// Both widths were measured on Vibe Island (1.0.56 and 1.0.57) on this
/// display. Beside a hardware notch the camera has the middle, so the
/// setting changes nothing there.
enum IslandBarLayoutStyle: String, CaseIterable, Sendable {
    case clean
    case detailed

    static let preferenceKey = "island.appearance.barLayout"

    static func stored(in defaults: UserDefaults = .standard) -> IslandBarLayoutStyle {
        defaults.string(forKey: preferenceKey).flatMap(IslandBarLayoutStyle.init(rawValue:)) ?? .clean
    }
}
