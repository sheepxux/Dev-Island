import AppKit
import CoreGraphics

/// Whether another app's window fills a whole display: an app in its own
/// full-screen space, or a window stretched over the screen (a browser's
/// video). That is when "Hide in Full Screen" keeps the island away.
///
/// Read from the window server's public list of on-screen windows. Only
/// each window's layer, owning process and frame are looked at; titles and
/// contents are not requested (they would need Screen Recording access),
/// and nothing is kept.
enum FullscreenCover {
    /// How often to look for a window that filled the display without a
    /// change of space or of front app.
    static let watchInterval: TimeInterval = 4

    struct Window: Equatable {
        var ownerPID: pid_t
        var layer: Int
        var bounds: CGRect
    }

    /// A normal-layer window of another process whose frame is the whole
    /// display, menu bar included. A zoomed window stops under the menu
    /// bar, the desktop sits on a layer below, and overlays (the island
    /// itself, the menu bar) sit on layers above.
    static func covers(displayBounds: CGRect, windows: [Window], ownPID: pid_t) -> Bool {
        guard displayBounds.width > 0, displayBounds.height > 0 else { return false }
        return windows.contains { window in
            window.layer == 0 && window.ownerPID != ownPID
                && abs(window.bounds.minX - displayBounds.minX) < 1
                && abs(window.bounds.minY - displayBounds.minY) < 1
                && abs(window.bounds.width - displayBounds.width) < 1
                && abs(window.bounds.height - displayBounds.height) < 1
        }
    }

    static func onScreenWindows() -> [Window] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { entry in
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  let frame = entry[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: frame as CFDictionary) else { return nil }
            return Window(ownerPID: pid, layer: layer, bounds: bounds)
        }
    }

    @MainActor
    static func coversDisplay(of screen: NSScreen?) -> Bool {
        guard let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return false
        }
        return covers(displayBounds: CGDisplayBounds(CGDirectDisplayID(number.uint32Value)),
                      windows: onScreenWindows(), ownPID: ProcessInfo.processInfo.processIdentifier)
    }
}
