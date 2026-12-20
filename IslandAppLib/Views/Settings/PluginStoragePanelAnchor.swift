import AppKit
import SwiftUI

/// The file chooser belongs to the row's actual Settings window. The island
/// may become key while an asynchronous connection check completes.
struct PluginStoragePanelAnchor: NSViewRepresentable {
    let view: PluginStoragePanelAnchorView

    func makeNSView(context: Context) -> PluginStoragePanelAnchorView { view }
    func updateNSView(_ nsView: PluginStoragePanelAnchorView, context: Context) {}
}

final class PluginStoragePanelAnchorView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
