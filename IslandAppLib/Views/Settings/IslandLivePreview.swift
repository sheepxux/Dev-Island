import AppKit
import ImageIO
import SwiftUI

/// The island as it is now, over this Mac's desktop picture: the top of
/// Settings › Display, where Vibe Island has its own (seen hands-on on
/// 1.0.56 and 1.0.57). It draws the island's own bar from the island's own
/// values (`IslandBarMirror`), so states and counts change here as they
/// change on the island.
struct IslandLivePreview: View {
    /// Deterministic inputs for tests and snapshots.
    var snapshotOverride: IslandBarSnapshot? = nil
    var wallpaperOverride: CGImage?? = nil

    @State private var mirror = IslandBarMirror.shared
    @State private var wallpaper: CGImage?
    @AppStorage(IslandDisplayChoice.key) private var displayChoice = IslandDisplayChoice.mainValue
    @Environment(\.devIslandLanguage) private var language

    static let height: CGFloat = 104
    static let cornerRadius: CGFloat = 10

    var body: some View {
        let snapshot = snapshotOverride ?? mirror.snapshot ?? .idle(layout: NotchMetrics.current())
        let picture = wallpaperOverride ?? wallpaper
        ZStack(alignment: .top) {
            if let picture {
                // The island sits at the top of the screen: show the top
                // of the picture, not its middle.
                Color.clear.overlay(alignment: .top) {
                    Image(decorative: picture, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                }
            } else {
                Self.fallback
            }
            snapshot.bar(drawsBackdrop: true, liveIsAnimated: true)
                .environment(\.colorScheme, .dark)
                .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.string("Live preview of the island", language: language))
        .accessibilityValue(L10n.string(snapshot.title, language: language))
        // The picture is the one on the island's display, and follows
        // Display › Display.
        .task(id: displayChoice) {
            guard wallpaperOverride == nil else { return }
            let url = IslandWallpaper.url()
            wallpaper = await Task.detached(priority: .utility) {
                url.flatMap { IslandWallpaper.thumbnail(at: $0) }
            }.value
        }
    }

    /// Shown where the desktop picture cannot be read (a folder of
    /// pictures, a dynamic one macOS does not name, a missing file).
    static let fallback = LinearGradient(
        colors: [Color(red: 0.30, green: 0.42, blue: 0.60), Color(red: 0.62, green: 0.71, blue: 0.82)],
        startPoint: .top, endPoint: .bottom)
}

/// This Mac's desktop picture, for the preview only. The file is read on
/// this Mac and drawn in this window; nothing about it is kept or sent.
enum IslandWallpaper {
    /// Large enough for the preview at 2x; the picture itself can be 6K.
    static let maxPixelSize = 1_600

    @MainActor
    static func url(screen: NSScreen? = IslandDisplays.screen() ?? NSScreen.main) -> URL? {
        guard let screen else { return nil }
        return NSWorkspace.shared.desktopImageURL(for: screen)
    }

    /// A reduced copy of the picture at `url`, or nil when it is not one
    /// picture file that can be decoded.
    static func thumbnail(at url: URL, maxPixelSize: Int = maxPixelSize) -> CGImage? {
        var isDirectory: ObjCBool = false
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
