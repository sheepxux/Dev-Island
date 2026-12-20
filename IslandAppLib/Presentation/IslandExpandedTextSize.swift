import SwiftUI

/// Applies only to reading inside the expanded island. Compact status,
/// counters and action-button typography retain their existing metrics.
enum IslandExpandedTextSize: String, CaseIterable {
    case standard
    case larger

    static let preferenceKey = "island.appearance.expandedTextSize"

    init(storedValue: String) { self = Self(rawValue: storedValue) ?? .standard }

    var additionalPoints: CGFloat { self == .larger ? 2 : 0 }
    var editorPointSize: CGFloat { 16 + additionalPoints }
}

private struct IslandExpandedTextSizeKey: EnvironmentKey {
    static let defaultValue = IslandExpandedTextSize.standard
}

extension EnvironmentValues {
    var islandExpandedTextSize: IslandExpandedTextSize {
        get { self[IslandExpandedTextSizeKey.self] }
        set { self[IslandExpandedTextSizeKey.self] = newValue }
    }
}
