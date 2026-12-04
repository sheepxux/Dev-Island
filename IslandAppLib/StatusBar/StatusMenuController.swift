import AppKit
import IslandCore

/// Dev Island's status menu: how it is doing, then the island, Settings,
/// the welcome tour, updates and Quit.
///
/// It used to hang from a Dev Island logo in the menu bar. The owner took
/// the logo out of the menu bar on 2026-12-04 (contract v7.2.106), so the
/// menu has no item of its own: it opens from a secondary click on a
/// usage item (`MenuBarUsageController`). Everything in it can also be
/// reached from the island: the panel's gear opens Settings, which has
/// the tour, updates and Quit.
///
/// The menu is rebuilt each time it opens (`menuNeedsUpdate`).
@MainActor
public final class StatusMenuController: NSObject, NSMenuDelegate {
    /// The one menu, filled in when it is about to open.
    public let menu = NSMenu()

    public override init() {
        super.init()
        menu.delegate = self
    }

    // No deinit: created once in applicationDidFinishLaunching, it lives
    // for the app's lifetime.

    // MARK: - NSMenuDelegate

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let store = TaskStore.shared
        let language = DevIslandLanguage.current
        let snapshot = StatusMenuPresentation.snapshot(
            tasks: store.tasks,
            localAgentStatus: store.localHookServiceStatus,
            apiKeyStatus: store.apiKeyStatus,
            connectionStatus: store.connectionStatus,
            language: language
        )

        // Status lines: disabled items, purely informational.
        menu.addItem(disabledItem(snapshot.overview))
        if let today = DailyActivityPresentation.summaryLine(
            store.todayActivity,
            language: language
        ) {
            menu.addItem(disabledItem(today))
        }
        menu.addItem(disabledItem(snapshot.localAgents))
        if let notice = LocalAgentReportingPresentation.notice(
            store.reportingHealth,
            language: language
        ) {
            menu.addItem(disabledItem(notice.title))
        }
        menu.addItem(disabledItem(snapshot.manus))
        // Numbers shown above come from the last refresh; start the next one
        // so the following open is current without ever polling.
        Task {
            await store.refreshTodayActivity()
            await store.refreshReportingHealth()
        }

        menu.addItem(.separator())

        menu.addItem(actionItem(
            L10n.string("Open Island", language: language),
            #selector(openPanel),
            key: "p"
        ))
        menu.addItem(actionItem(
            L10n.string("Settings…", language: language),
            #selector(openSettings),
            key: ","
        ))
        menu.addItem(actionItem(
            L10n.string("Welcome Tour…", language: language),
            #selector(openWelcomeTour),
            key: ""
        ))

        let updates = AppUpdateController.shared
        let updateItem = actionItem(
            L10n.string("Check for Updates…", language: language),
            #selector(checkForUpdates),
            key: ""
        )
        updateItem.isEnabled = updates.canCheckForUpdates
        updateItem.toolTip = StatusMenuPresentation.updateHelp(
            status: updates.status,
            canCheckForUpdates: updates.canCheckForUpdates,
            language: language
        )
        menu.addItem(updateItem)

        menu.addItem(.separator())

        menu.addItem(actionItem(
            L10n.string("Quit Dev Island", language: language),
            #selector(quit),
            key: "q"
        ))
    }

    // MARK: - Actions

    @objc private func openPanel() {
        IslandCoordinator.shared.expand()
    }

    @objc private func openSettings() {
        NotificationCenter.default.post(name: .islandOpenSettingsRequested, object: nil)
    }

    @objc private func openWelcomeTour() {
        NotificationCenter.default.post(name: .islandOpenOnboardingRequested, object: nil)
    }

    @objc private func checkForUpdates() {
        AppUpdateController.shared.checkForUpdates()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - Helpers

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func actionItem(_ title: String, _ action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }
}
