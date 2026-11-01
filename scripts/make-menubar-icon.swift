import AppKit

// Export the same approved logo used throughout the app. These are full-color
// images; StatusItemController must not mark them as macOS template images.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let sourceURL = root.appendingPathComponent("scripts/assets/brand/dev-island-logo.png")
guard let artwork = NSImage(contentsOf: sourceURL) else {
    fatalError("Cannot read approved brand master")
}
var proposed = CGRect(origin: .zero, size: artwork.size)
guard let source = artwork.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
    fatalError("Cannot decode approved brand master")
}
for (pixels, name) in [(18, "MenuBarIcon.png"), (36, "MenuBarIcon@2x.png")] {
    guard let context = CGContext(data: nil, width: pixels, height: pixels,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        fatalError("Cannot create menu-bar image context")
    }
    context.interpolationQuality = .high
    let scale = min(CGFloat(pixels) / CGFloat(source.width), CGFloat(pixels) / CGFloat(source.height))
    let width = CGFloat(source.width) * scale
    let height = CGFloat(source.height) * scale
    context.draw(source, in: CGRect(x: (CGFloat(pixels) - width) / 2,
                                   y: (CGFloat(pixels) - height) / 2,
                                   width: width, height: height))
    guard let image = context.makeImage(),
          let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        fatalError("Cannot encode menu-bar image")
    }
    try data.write(to: root.appendingPathComponent("IslandApp/Resources/" + name))
    print("wrote " + name)
}
