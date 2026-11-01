import SwiftUI

extension Palette {
    /// Dev Island's brand colors, from the app icon: cream paper, terminal
    /// ink and the phosphor of its `Dev_` prompt.
    ///
    /// Accents only. Windows take their grounds, text and controls from the
    /// system so they follow Light and Dark; brand color marks what is live
    /// or what the product is saying, never a whole surface.
    enum Brand {
        static let creamHex: UInt32 = 0xF5F1E5
        static let inkHex: UInt32 = 0x171B16
        static let phosphorHex: UInt32 = 0xA8FF73

        static let cream = Color(hex: creamHex)
        static let ink = Color(hex: inkHex)
        /// Light enough that it is a fill, never text, on a light ground.
        static let phosphor = Color(hex: phosphorHex)

        /// Brand-voiced type: ink on a light window, cream on a dark one.
        static let voice = AppearanceTone(
            light: .init(hex: inkHex),
            dark: .init(hex: creamHex)
        ).color
    }
}
