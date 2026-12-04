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
    /// The first line of a session row: 12 semibold, measured off Vibe
    /// Island's cards (one point above its 11 pt content text).
    static func islandRowTitle(_ size: IslandExpandedTextSize) -> Font {
        .system(size: 12 + size.additionalPoints, weight: .semibold)
    }
    /// The Agent label and the time capsule at the end of a row's first line.
    static let islandRowLabel = Font.system(size: 10, weight: .medium)
    /// Request messages and empty-state copy.
    static let islandBody = Font.system(size: 12)
    /// Agent · branch · phase lines. The floor.
    static let islandMeta = Font.system(size: 11)
    /// Fading Glass's fixed line at the bottom of the panel.
    static let islandFooter = Font.system(size: 12, weight: .medium)
    /// The label that names what a request needs.
    static let islandLabel = Font.system(size: 11, weight: .semibold)
    /// Counts and clocks.
    static let islandNumeric = Font.system(size: 11, weight: .medium, design: .monospaced)
    /// The usage strip in the panel's header: SF Mono 11, as Vibe Island
    /// sets its own; the window and its percent bold, the reset time plain.
    static let islandUsageNSFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    static let islandUsage = Font.system(size: 11, design: .monospaced)
    static let islandUsageStrong = Font.system(size: 11, weight: .bold, design: .monospaced)
    static let islandUsageStrongNSFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)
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

    /// Session count in the compact bar and notch wings.
    static let barCount = Font.system(size: 11, weight: .medium, design: .monospaced)

    // MARK: Compact island
    //
    // SF Mono bold, as Vibe Island sets its compact island (checked on its
    // 1.0.56 here: the count's 1 has SF Mono's foot): a terminal's voice,
    // heavy enough to read at a glance against black. Han text falls back
    // to the system's CJK face.
    //
    // 11 pt, measured against Vibe Island on the same display on
    // 2026-11-23: its digits stand 8 pt tall, which is SF Mono at 11. At 13
    // Dev Island's stood 9.5 pt and the owner found the island's text and
    // light too big.

    /// The compact island's type size.
    static let compactSize: CGFloat = 11

    /// The number of sessions at the compact island's trailing end.
    static let compactCount = Font.system(size: compactSize, weight: .bold, design: .monospaced)
    /// The waiting Agent's name beside its icon, and the short status
    /// centred in the capsule of a display without a notch.
    static let compactLabel = Font.system(size: compactSize, weight: .bold, design: .monospaced)
    /// AppKit twins, for measuring the compact island before layout.
    static let compactCountNSFont = NSFont.monospacedSystemFont(ofSize: compactSize, weight: .bold)
    /// The detailed island's small word after the count ("sessions"): 9 pt,
    /// the size Vibe Island's reads at beside its 11 pt count.
    static let compactCountLabel = Font.system(size: 9, weight: .medium)
    static let compactCountLabelNSFont = NSFont.systemFont(ofSize: 9, weight: .medium)
    static let compactLabelNSFont = NSFont.monospacedSystemFont(ofSize: compactSize, weight: .bold)
}
