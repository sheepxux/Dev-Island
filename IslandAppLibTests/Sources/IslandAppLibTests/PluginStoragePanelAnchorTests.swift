import AppKit
import XCTest
@testable import IslandAppLib

@MainActor
final class PluginStoragePanelAnchorTests: XCTestCase {
    func testAnchorKeepsItsOwningWindowWhenAnotherWindowBecomesKey() {
        _ = NSApplication.shared
        let settings = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                                styleMask: [.titled], backing: .buffered, defer: false)
        let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                             styleMask: [.titled], backing: .buffered, defer: false)
        settings.isReleasedWhenClosed = false
        other.isReleasedWhenClosed = false
        defer { other.close(); settings.close() }
        let anchor = PluginStoragePanelAnchorView(frame: .zero)
        settings.contentView?.addSubview(anchor)
        other.makeKey()
        XCTAssertTrue(anchor.window === settings)
        XCTAssertFalse(anchor.window === other)
        anchor.removeFromSuperview()
        XCTAssertNil(anchor.window, "An unmounted row must not create a detached chooser")
    }

    func testInvisibleAnchorCannotInterceptTheRowsControls() {
        let anchor = PluginStoragePanelAnchorView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        XCTAssertNil(anchor.hitTest(NSPoint(x: 10, y: 10)))
    }
}
