import SwiftUI

/// Display › Panel Size › Completion card height (contract v7.2.109): how
/// tall the final reply under a finished session opens before it scrolls
/// inside itself.
///
/// Vibe Island has a "completion card height" slider in the same group,
/// at 90 pt (hands-on, 2026-11-21 and 2026-12-03). Its completion card was
/// not seen, nor where its slider ends; that the reader of the final reply
/// is the matching part of Dev Island, the range and the step are this
/// project's own. Unset, the reader is what it was before the setting
/// existed: at most 220 pt.
enum IslandCompletionCardHeight {
    static let key = "island.appearance.completionCardHeight"

    static let defaultHeight: Double = 220
    /// 40 is about two lines of the reply; 300 still leaves the session's
    /// own card in view above the reader in the default panel. Steps of 10
    /// reach Vibe Island's 90.
    static let range: ClosedRange<Double> = 40...300
    static let step: Double = 10

    /// The reader never opens flatter than the row that opens it, unless
    /// the setting itself is lower.
    static let shortContentHeight: CGFloat = 44
    /// What an open reply has around its reader: the row that opens it,
    /// the row that opens the full reply (44 pt each) and the 5 pt under
    /// them.
    static let rest: CGFloat = 93

    /// The setting, always in range and on a step.
    static func sanitized(_ value: Double) -> Double {
        IslandPanelSize.sanitized(value, in: range, fallback: defaultHeight, step: step)
    }

    static func stored(in defaults: UserDefaults = .standard) -> CGFloat {
        CGFloat(sanitized((defaults.object(forKey: key) as? NSNumber)?.doubleValue ?? defaultHeight))
    }

    /// How tall the reader may get in a list of the given height: the
    /// setting, or less when the panel was set so low that the open reply
    /// would not fit in the list whole (the list's own 4 pt of padding
    /// counted). Never under the lowest setting.
    static func limit(setting: CGFloat, listHeight: CGFloat) -> CGFloat {
        let wanted = CGFloat(sanitized(Double(setting)))
        let room = listHeight - 4 - rest
        return min(wanted, max(CGFloat(range.lowerBound), room))
    }

    /// The reader's height for a reply of the given measured height: a
    /// short reply keeps its own height, a long one stops at the limit.
    static func readerHeight(content: CGFloat, setting: CGFloat, listHeight: CGFloat) -> CGFloat {
        min(limit(setting: setting, listHeight: listHeight), max(shortContentHeight, content))
    }
}

private struct IslandCompletionCardHeightKey: EnvironmentKey {
    static let defaultValue = CGFloat(IslandCompletionCardHeight.defaultHeight)
}

extension EnvironmentValues {
    /// Display › Panel Size › Completion card height, in points.
    var islandCompletionCardHeight: CGFloat {
        get { self[IslandCompletionCardHeightKey.self] }
        set { self[IslandCompletionCardHeightKey.self] = newValue }
    }
}
