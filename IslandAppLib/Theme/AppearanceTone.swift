import AppKit
import SwiftUI

/// One color role resolved the way macOS resolves its own semantic colors:
/// by appearance (Aqua or Dark Aqua) and by Increase Contrast.
///
/// Translucent roles carry alpha, like `NSColor.labelColor`, so one token
/// sits correctly on the window, a group and the sidebar alike. Tests
/// composite them over the grounds they are drawn on
/// (`WindowPaletteContrast.ratio(_:on:dark:increased:)`).
struct AppearanceTone {
    typealias Tone = InterfaceContrastPolicy.Tone

    let light: Tone
    let dark: Tone
    let lightIncreased: Tone
    let darkIncreased: Tone

    init(light: Tone, dark: Tone, lightIncreased: Tone? = nil, darkIncreased: Tone? = nil) {
        self.light = light
        self.dark = dark
        self.lightIncreased = lightIncreased ?? light
        self.darkIncreased = darkIncreased ?? dark
    }

    /// The same tone in every appearance — the island, which is always dark.
    init(_ tone: Tone, increased: Tone? = nil) {
        self.init(light: tone, dark: tone, lightIncreased: increased, darkIncreased: increased)
    }

    func resolved(dark isDark: Bool, increased: Bool) -> Tone {
        switch (isDark, increased) {
        case (false, false): return light
        case (true, false):  return dark
        case (false, true):  return lightIncreased
        case (true, true):   return darkIncreased
        }
    }

    var nsColor: NSColor {
        let tone = self
        return NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return tone.resolved(
                dark: isDark,
                increased: InterfaceContrastPolicy.systemPrefersIncreasedContrast
            ).nsColor
        }
    }

    var color: Color { Color(nsColor: nsColor) }
}

extension InterfaceContrastPolicy.Tone {
    static func black(_ alpha: Double) -> Self { Self(hex: 0x000000, alpha: alpha) }
    static func white(_ alpha: Double) -> Self { Self(hex: 0xFFFFFF, alpha: alpha) }
}

/// Apple's system hues (Human Interface Guidelines, "Color"), light and dark.
/// Text that must clear 4.5:1 on a light ground uses the darker `…Text`
/// variant; the published light values are marks and fills only.
enum SystemHue {
    static let orangeLight: UInt32 = 0xFF9500
    static let orangeDark: UInt32 = 0xFF9F0A
    static let orangeTextLight: UInt32 = 0xA85A00
    static let orangeTextLightIncreased: UInt32 = 0x8A4A00
    static let orangeTextDarkIncreased: UInt32 = 0xFFB340

    static let redLight: UInt32 = 0xD70015
    static let redDark: UInt32 = 0xFF6961
    static let redLightIncreased: UInt32 = 0xB00012
    static let redDarkIncreased: UInt32 = 0xFF8A84

    static let greenTextLight: UInt32 = 0x1E7B34
    static let greenDark: UInt32 = 0x30D158
    static let greenTextLightIncreased: UInt32 = 0x16632A
    static let greenDarkIncreased: UInt32 = 0x4CE070

    /// The system blue Apple uses for text on dark surfaces when contrast
    /// matters (about 7:1 on black).
    static let blueDarkAccessible: UInt32 = 0x409CFF
    /// Blue as text on a light window: the published `#007AFF` is about
    /// 4:1 on white, so text takes a deeper blue, and Increase Contrast
    /// Apple's accessible light blue. Dark windows take `blueDarkAccessible`,
    /// one step lighter under Increase Contrast.
    static let blueTextLight: UInt32 = 0x0066CC
    static let blueTextLightIncreased: UInt32 = 0x0040DD
    static let blueTextDarkIncreased: UInt32 = 0x70B8FF
}
