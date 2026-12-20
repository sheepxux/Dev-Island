import Foundation

/// What the island's window needs to know to decide whether to keep out of
/// sight. Reported by the root view on every change.
struct IslandPresence: Equatable {
    /// Something waits on the user: a request, a question, a session that
    /// waits for input.
    var needsUser = false
    /// A session is working.
    var working = false
    /// The panel is open, opening or closing.
    var panelOpen = false
    /// The panel opened by itself for a result or a failure and will fold
    /// again (`IslandCoordinator.isBriefReveal`).
    var briefReveal = false
}

/// When the island keeps out of sight, as Vibe Island's General settings
/// have it: "Hide in fullscreen" (on by default) and "Auto-hide when idle"
/// (off by default).
///
/// Neither ever hides something that waits on the user: a request brings
/// the island back over a full-screen app and out of its idle rest.
enum IslandVisibility {
    static let hideInFullscreenKey = "island.visibility.hideInFullscreen"
    static let hideInFullscreenDefault = true
    static let hideWhenIdleKey = "island.visibility.hideWhenIdle"
    static let hideWhenIdleDefault = false

    /// How long nothing has to be going on before the island fades out.
    static let idleDelay: TimeInterval = 30
    /// The fade, out and in.
    static let fadeDuration: TimeInterval = 0.25

    static func hidesInFullscreen(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: hideInFullscreenKey) as? Bool ?? hideInFullscreenDefault
    }

    static func hidesWhenIdle(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: hideWhenIdleKey) as? Bool ?? hideWhenIdleDefault
    }

    /// Whether the island may show while another app's window fills the
    /// display (`FullscreenCover`). It does for a request, and for a panel
    /// the user opened (the shortcut or the menu bar reach it from there);
    /// a brief reveal stays out.
    static func showsOverFullscreen(hideInFullscreen: Bool, presence: IslandPresence) -> Bool {
        !hideInFullscreen || presence.needsUser || (presence.panelOpen && !presence.briefReveal)
    }

    /// Nothing to show: no session works or waits, and the panel is shut.
    static func isIdle(_ presence: IslandPresence) -> Bool {
        !presence.needsUser && !presence.working && !presence.panelOpen
    }

    /// Faded out once it has been idle for `idleDelay` with the pointer
    /// away. The pointer reaching the island's place counts as activity,
    /// so the island is there to be opened.
    static func hidesForIdle(enabled: Bool, idleFor: TimeInterval?, pointerOnIsland: Bool) -> Bool {
        guard enabled, let idleFor, !pointerOnIsland else { return false }
        return idleFor >= idleDelay
    }
}
