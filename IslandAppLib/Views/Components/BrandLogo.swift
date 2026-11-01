import AppKit
import SwiftUI

/// The Dev Island logo exactly as drawn (`scripts/assets/brand`), never
/// tinted, masked or redrawn. Falls back to the app icon where the bundle
/// carries no logo (`swift run`, previews).
struct BrandLogo: View {
    var size: CGFloat = 64

    var body: some View {
        Image(nsImage: Self.image)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityLabel(Text(verbatim: "Dev Island"))
    }

    @MainActor
    static var image: NSImage {
        if let image = NSImage(named: "BrandLogo") { return image }
        #if DEBUG
        if let directory = AgentBrand.resourceDirectoryOverride,
           let image = NSImage(contentsOf: directory.appendingPathComponent("BrandLogo@2x.png")) {
            return image
        }
        #endif
        return NSApplication.shared.applicationIconImage
    }
}
