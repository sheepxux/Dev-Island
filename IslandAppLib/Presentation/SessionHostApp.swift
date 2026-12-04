import AppKit
import IslandCore

/// The app a session runs in, as its card shows it at the right end
/// (contract v7.2.107): the terminal or editor, by its own icon.
///
/// Vibe Island's cards carry a host label beside the Agent's (hands-on,
/// 2026-11-21) and have a switch that draws it as an icon; what that looks
/// like was not seen. Showing the icon alone, without the Agent's name
/// beside it, is the owner's choice of 2026-12-04: the tile at the card's
/// left already is the Agent's mark.
///
/// Nothing new is read from a session: the host is the bundle identifier
/// its managed Hook already reports for the jump back (`SessionJumpContext`),
/// and the icon is the one macOS has for that app.
struct SessionHostApp {
    var bundleIdentifier: String
    /// The app's name as Finder shows it, for the tooltip and VoiceOver.
    var name: String
    var icon: NSImage

    /// Which app a session is in, if that is known:
    ///
    /// 1. the terminal or editor its Hook reported, when that app is on
    ///    this Mac (an app that is not has no icon to show);
    /// 2. else, for an Agent that never runs in a terminal (Cursor), its
    ///    own app, when it is installed.
    ///
    /// An Agent with a command line that reported no terminal gets no
    /// icon, also when it has a desktop app as well (Codex): the session
    /// may be in either, and a guess would be a wrong statement.
    static func bundleIdentifier(source: String, jumpContext: SessionJumpContext?,
                                 isInstalled: (String) -> Bool) -> String? {
        if let reported = jumpContext?.terminalBundleIdentifier, !reported.isEmpty {
            return isInstalled(reported) ? reported : nil
        }
        guard let agent = LocalAgentRegistry.descriptor(for: source), !agent.usesTerminalFallback else {
            return nil
        }
        return agent.appCandidates.first(where: isInstalled)
    }
}

/// Looks the host apps up once each. A card is drawn again every second
/// while its session works; Launch Services is not asked that often.
@MainActor
enum SessionHostApps {
    /// How long "not on this Mac" is believed. An app that is found stays
    /// found; one that is missing may be installed later.
    static let missRetryInterval: TimeInterval = 60

    /// Stands in for Launch Services in tests and offscreen renders.
    static var lookupOverride: ((String) -> SessionHostApp?)? {
        didSet { cache.removeAll() }
    }

    private static var cache: [String: (app: SessionHostApp?, checkedAt: Date)] = [:]

    /// The host of a session, with its icon; nil when it is not known.
    static func host(source: String, jumpContext: SessionJumpContext?, now: Date = .now) -> SessionHostApp? {
        guard let identifier = SessionHostApp.bundleIdentifier(
            source: source, jumpContext: jumpContext,
            isInstalled: { app(bundleIdentifier: $0, now: now) != nil }) else { return nil }
        return app(bundleIdentifier: identifier, now: now)
    }

    static func app(bundleIdentifier: String, now: Date = .now) -> SessionHostApp? {
        if let cached = cache[bundleIdentifier],
           cached.app != nil || now.timeIntervalSince(cached.checkedAt) < missRetryInterval {
            return cached.app
        }
        let found: SessionHostApp?
        if let lookupOverride {
            found = lookupOverride(bundleIdentifier)
        } else {
            found = installedApp(bundleIdentifier)
        }
        cache[bundleIdentifier] = (found, now)
        return found
    }

    private static func installedApp(_ bundleIdentifier: String) -> SessionHostApp? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier),
              url.isFileURL, url.pathExtension.lowercased() == "app" else { return nil }
        return SessionHostApp(bundleIdentifier: bundleIdentifier, name: displayName(of: url),
                              icon: NSWorkspace.shared.icon(forFile: url.path))
    }

    /// "Ghostty", not "Ghostty.app": Finder's name with the extension off.
    static func displayName(of url: URL) -> String {
        let shown = (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName
            ?? url.lastPathComponent
        return shown.lowercased().hasSuffix(".app") ? String(shown.dropLast(4)) : shown
    }
}
