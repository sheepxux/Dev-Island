import AppKit
import IslandCore
import Observation
import SwiftUI

/// The usage items in the menu bar (`MenuBarUsage`, contract v7.2.105):
/// one `NSStatusItem` for each provider that has something to show.
///
/// Event-driven like the status item beside it: the items follow the two
/// usage controllers through observation and the preferences through the
/// defaults notification. No timer of their own.
///
/// A click opens the island. A secondary click offers the island and
/// Usage & Limits.
@MainActor
public final class MenuBarUsageController: NSObject {
    private struct Entry {
        let item: NSStatusItem
        let host: MenuBarUsageHostingView
    }

    private var entries: [String: Entry] = [:]
    private var shown: [MenuBarUsage] = []
    private var defaultsObserver: NSObjectProtocol?

    public override init() {
        super.init()
        observeUsage()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    // No deinit: created once in applicationDidFinishLaunching, it lives
    // for the app's lifetime.

    /// Observation tracking is one-shot: reinstall it after each change.
    private func observeUsage() {
        withObservationTracking {
            refresh()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observeUsage()
            }
        }
    }

    /// What the menu bar should hold now, from the preferences and the
    /// two controllers.
    static func current(defaults: UserDefaults = .standard) -> [MenuBarUsage] {
        MenuBarUsage.items(
            isOn: defaults.object(forKey: MenuBarUsage.preferenceKey) as? Bool ?? MenuBarUsage.defaultValue,
            readings: IslandBarUsage.readings(),
            threshold: defaults.object(forKey: UsagePreferences.alertThresholdKey) as? Int
                ?? UsagePreferences.defaultThreshold,
            showsProvider: { MenuBarUsage.showsProvider($0, in: defaults) })
    }

    private func refresh() {
        let usages = Self.current()
        // The defaults notification fires for every preference in the
        // app; the menu bar is touched only when what it shows changed.
        guard usages != shown else { return }
        shown = usages

        let sources = Set(usages.map(\.source))
        for (source, entry) in entries where !sources.contains(source) {
            NSStatusBar.system.removeStatusItem(entry.item)
            entries[source] = nil
        }
        for usage in usages {
            let entry = entries[usage.source] ?? makeEntry(for: usage)
            entries[usage.source] = entry
            entry.host.rootView = MenuBarUsageLabel(usage: usage)
            entry.item.length = Self.length(for: usage)
            if let button = entry.item.button {
                let language = DevIslandLanguage.current
                button.toolTip = "\(usage.name) · \(usage.summary)"
                button.setAccessibilityLabel(
                    String(format: L10n.string("%@ usage", language: language), usage.name))
                button.setAccessibilityValue(usage.summary)
                button.setAccessibilityHelp(L10n.string("Opens the island", language: language))
            }
        }
    }

    /// The item is as wide as its label, measured before it is laid out.
    static func length(for usage: MenuBarUsage) -> CGFloat {
        let host = NSHostingView(rootView: MenuBarUsageLabel(usage: usage))
        return ceil(host.fittingSize.width)
    }

    private func makeEntry(for usage: MenuBarUsage) -> Entry {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Its own place in the menu bar is the user's: ⌘-drag moves it,
        // and macOS keeps where it was put under this name.
        item.autosaveName = "DevIslandUsage-\(usage.source)"
        let host = MenuBarUsageHostingView(rootView: MenuBarUsageLabel(usage: usage))
        if let button = item.button {
            button.identifier = NSUserInterfaceItemIdentifier(usage.source)
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            host.frame = button.bounds
            host.autoresizingMask = [.width, .height]
            button.addSubview(host)
        }
        return Entry(item: item, host: host)
    }

    // MARK: - Actions

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let secondary = event?.type == .rightMouseUp
            || (event?.modifierFlags.contains(.control) ?? false)
        guard secondary, let source = sender.identifier?.rawValue, let item = entries[source]?.item else {
            openIsland()
            return
        }
        // A status item with a menu opens it on every click; this one has
        // a menu only for as long as the secondary click shows it.
        item.menu = contextMenu()
        sender.performClick(nil)
        item.menu = nil
    }

    private func contextMenu() -> NSMenu {
        let language = DevIslandLanguage.current
        let menu = NSMenu()
        let open = NSMenuItem(title: L10n.string("Open Island", language: language),
                              action: #selector(openIsland), keyEquivalent: "")
        let usage = NSMenuItem(title: L10n.string("Usage & Limits…", language: language),
                               action: #selector(openUsageSettings), keyEquivalent: "")
        for item in [open, usage] {
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    @objc private func openIsland() {
        IslandCoordinator.shared.expand()
    }

    @objc private func openUsageSettings() {
        NotificationCenter.default.post(name: .islandOpenSettingsRequested,
                                        object: nil, userInfo: ["showUsage": true])
    }
}

/// The label inside the status item's button. The button takes the
/// clicks: the label is only looked at.
final class MenuBarUsageHostingView: NSHostingView<MenuBarUsageLabel> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
