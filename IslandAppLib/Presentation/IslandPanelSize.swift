import SwiftUI

/// Display › Panel Size (contract v7.2.99): how tall and how wide the open
/// island may get. Unset, the panel is what it was before the setting
/// existed: at most 560 pt tall, and 648 pt wide on a display without a
/// notch (Vibe Island's "maximum panel width" of 640 is that panel).
struct IslandPanelSize: Equatable, Sendable {
    static let maxHeightKey = "island.appearance.panelMaxHeight"
    static let maxWidthKey = "island.appearance.panelMaxWidth"

    static let defaultMaxHeight: Double = 560
    static let defaultMaxWidth: Double = 640
    /// The ends are this project's own: where Vibe Island's sliders stop
    /// was not seen. At 400 the list still has 228 pt beside Fading
    /// Glass's fixed line, enough for a request card and its reading area;
    /// 440 is the width the panel already has beside a hardware notch.
    static let heightRange: ClosedRange<Double> = 400...800
    static let widthRange: ClosedRange<Double> = 440...800
    static let step: Double = 20

    static let standard = IslandPanelSize(maxHeight: defaultMaxHeight, maxWidth: defaultMaxWidth)

    /// The panel on a display without a notch is this much wider than the
    /// setting says, as Vibe Island's is: 648 at "640".
    private static let widthBeyondSetting = NotchMetrics.panelWidth - CGFloat(defaultMaxWidth)
    /// Header and padding around the list: what the tallest panel has left
    /// over a full list.
    private static let chromeHeight = NotchMetrics.panelMaxHeight - NotchMetrics.panelTaskListMaxHeight

    /// The two settings, in points, always inside their ranges and on a
    /// step.
    let maxHeight: CGFloat
    let maxWidth: CGFloat

    init(maxHeight: Double, maxWidth: Double) {
        self.maxHeight = CGFloat(Self.sanitized(maxHeight, in: Self.heightRange, fallback: Self.defaultMaxHeight))
        self.maxWidth = CGFloat(Self.sanitized(maxWidth, in: Self.widthRange, fallback: Self.defaultMaxWidth))
    }

    static func stored(in defaults: UserDefaults = .standard) -> IslandPanelSize {
        IslandPanelSize(
            maxHeight: (defaults.object(forKey: maxHeightKey) as? NSNumber)?.doubleValue ?? defaultMaxHeight,
            maxWidth: (defaults.object(forKey: maxWidthKey) as? NSNumber)?.doubleValue ?? defaultMaxWidth
        )
    }

    static func sanitized(_ value: Double, in range: ClosedRange<Double>, fallback: Double,
                          step: Double = IslandPanelSize.step) -> Double {
        guard value.isFinite else { return fallback }
        let snapped = (value / step).rounded() * step
        return min(max(snapped, range.lowerBound), range.upperBound)
    }

    // MARK: - What the panel is drawn with

    /// The open panel's width. Beside a hardware notch the panel keeps its
    /// own rule (the notch plus 240, at most 440): no notched Mac was here
    /// to measure, so the setting only ever narrows it.
    func panelWidth(for layout: NotchMetrics.Layout) -> CGFloat {
        let plain = maxWidth + Self.widthBeyondSetting
        return layout.hasNotch ? min(NotchMetrics.panelWidth(for: layout), plain) : plain
    }

    /// The widest panel on any display, which the island's window is sized
    /// from.
    var widestPanel: CGFloat {
        max(maxWidth + Self.widthBeyondSetting, NotchMetrics.notchedPanelMaxWidth)
    }

    /// Clamp a measured content height into what the silhouette and its
    /// window can show.
    func panelHeight(forContentHeight content: CGFloat) -> CGFloat {
        min(max(content, NotchMetrics.panelMinHeight), maxHeight)
    }

    /// What the list may take of the tallest panel.
    var listMaxHeight: CGFloat { maxHeight - Self.chromeHeight }

    /// Room the window keeps under the tallest panel: the spring carries
    /// the panel past its edge by a share of its travel, so a taller panel
    /// needs more than the 36 pt that fit the 560 pt one.
    var roomBelow: CGFloat {
        let travel = (maxHeight - NotchMetrics.fallbackBarHeight)
            / (NotchMetrics.panelMaxHeight - NotchMetrics.fallbackBarHeight)
        return (NotchMetrics.shadowPadding * max(1, travel)).rounded(.up)
    }

    /// The island's window: the largest panel with room for its shadow.
    var containerSize: CGSize {
        CGSize(width: widestPanel + 2 * NotchMetrics.shadowPadding, height: maxHeight + roomBelow)
    }

    /// The same size on a display too short for it: the panel never runs
    /// off the bottom of the screen.
    func fitted(toAvailableHeight available: CGFloat) -> IslandPanelSize {
        guard available.isFinite, available < maxHeight else { return self }
        let whole = (Double(available) / Self.step).rounded(.down) * Self.step
        return IslandPanelSize(maxHeight: whole, maxWidth: Double(maxWidth))
    }
}

private struct IslandPanelSizeKey: EnvironmentKey {
    static let defaultValue = IslandPanelSize.standard
}

extension EnvironmentValues {
    /// The panel size in force for the island this view is drawn in.
    var islandPanelSize: IslandPanelSize {
        get { self[IslandPanelSizeKey.self] }
        set { self[IslandPanelSizeKey.self] = newValue }
    }
}
