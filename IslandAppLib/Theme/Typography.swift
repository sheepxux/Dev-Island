import AppKit
import SwiftUI

/// One type scale, named by role. SF Pro carries reading; SF Mono appears only
/// where characters must line up — counts, clocks, commands — which is also
/// where the icon's terminal `Dev_` lives. Nothing that carries information is
/// set below 11pt (macOS's small system size); a size outside this list needs
/// a reason written next to it.
enum Typo {
    // MARK: Windows
    //
    // The macOS text styles. SF Pro tracks itself per point size, so no role
    // sets tracking by hand.

    /// Welcome headlines.
    static let display = Font.system(size: 28, weight: .bold)
    /// The one sentence under a Welcome headline.
    static let lead = Font.system(size: 14)
    /// Pane titles in Settings and sheet titles.
    static let title = Font.system(size: 22, weight: .bold)
    /// Group headings and prominent row titles.
    static let headline = Font.system(size: 15, weight: .semibold)
    static let body = Font.system(size: 13)
    static let bodyStrong = Font.system(size: 13, weight: .semibold)
    static let callout = Font.system(size: 12)
    static let calloutStrong = Font.system(size: 12, weight: .medium)
    /// Hints and footnotes. The floor.
    static let caption = Font.system(size: 11)
    /// Push buttons and segmented controls: the system control size.
    static let control = Font.system(size: 13)
    static let controlStrong = Font.system(size: 13, weight: .medium)
    static let controlLarge = Font.system(size: 14, weight: .semibold)
    static let mono = Font.system(size: 12, design: .monospaced)
    static let numeric = Font.system(size: 12, weight: .medium, design: .monospaced)

    // MARK: Island (dark ground, dense)

    /// Panel header and the question a request asks.
    static let islandHeadline = Font.system(size: 13, weight: .semibold)
    /// Session titles in rows.
    static let islandTitle = Font.system(size: 13, weight: .medium)
    /// Request messages and empty-state copy.
    static let islandBody = Font.system(size: 12)
    /// Agent · branch · phase lines. The floor.
    static let islandMeta = Font.system(size: 11)
    /// The label that names what a request needs.
    static let islandLabel = Font.system(size: 11, weight: .semibold)
    /// Counts and clocks.
    static let islandNumeric = Font.system(size: 11, weight: .medium, design: .monospaced)
    /// Commands and plan code.
    static let islandCode = Font.system(size: 11.5, design: .monospaced)
    static let islandControl = Font.system(size: 12, weight: .semibold)

    // Expanded reading variants preserve the standard tokens exactly. Only
    // their reading roles grow; controls, clocks and compact-bar roles do not.
    static func islandHeadline(_ size: IslandExpandedTextSize) -> Font {
        .system(size: 13 + size.additionalPoints, weight: .semibold)
    }
    static func islandTitle(_ size: IslandExpandedTextSize) -> Font {
        .system(size: 13 + size.additionalPoints, weight: .medium)
    }
    static func islandBody(_ size: IslandExpandedTextSize) -> Font {
        .system(size: 12 + size.additionalPoints)
    }
    static func islandMeta(_ size: IslandExpandedTextSize) -> Font {
        .system(size: 11 + size.additionalPoints)
    }
    static func islandLabel(_ size: IslandExpandedTextSize) -> Font {
        .system(size: 11 + size.additionalPoints, weight: .semibold)
    }
    static func islandCode(_ size: IslandExpandedTextSize) -> Font {
        .system(size: 11.5 + size.additionalPoints, design: .monospaced)
    }

    /// Current task label in the synthetic-notch compact bar.
    static let barTitle = Font.system(size: 12, weight: .medium)
    /// Agent · project · branch over the live strip's status line.
    static let liveContext = Font.system(size: 11, weight: .medium)
    /// What the session is doing. One point above `controlLarge`: the
    /// one line in the product read from across the room, against black,
    /// with nothing else beside it.
    static let liveStatus = Font.system(size: 15, weight: .semibold)
    /// AppKit twins of `liveContext` / `liveStatus` for measuring the strip
    /// before SwiftUI lays it out; the island's width must be known to the
    /// silhouette and the click-through region ahead of the layout pass.
    static let liveContextNSFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    static let liveStatusNSFont = NSFont.systemFont(ofSize: 15, weight: .semibold)
    /// AppKit twin of `barTitle`, for sizing the live line inside the band.
    static let barTitleNSFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    /// Session count in the compact bar and notch wings.
    static let barCount = Font.system(size: 11, weight: .medium, design: .monospaced)
}
