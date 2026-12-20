import AppKit
import SwiftUI

public extension Notification.Name {
    /// Posted by the island when a row tap activated the session's host app,
    /// so the collapse that follows leaves activation with that app.
    static let islandActivationHandedOff = Notification.Name("island.activationHandedOff")
}
import IslandCore

/// Single borderless NSWindow that hosts both bar and panel modes via
/// `IslandRootView`. Sized to the LARGEST possible visible state (panel
/// width + shadow padding × panel height) so the SwiftUI shape inside can
/// freely morph without triggering an NSWindow frame animation (which is
/// jankier than SwiftUI's own spring).
///
/// **Click-through model.** This window is much taller than the actual
/// visible silhouette (the bar's ~28pt vs. the window's allowance for a
/// full-height expanded panel). The empty area is fully transparent, but
/// a transparent NSWindow still intercepts every mouse event in its frame
/// — that means clicks across the upper-middle of the screen get
/// silently swallowed unless we opt out. We do that by tracking the
/// cursor position and toggling `ignoresMouseEvents` based on whether it
/// is inside the silhouette's screen-coords rect. Cursor inside
/// silhouette: window receives events normally (bar is clickable, panel
/// buttons work). Cursor anywhere else (including the transparent area of
/// our own window): events fall through to the app below.
///
/// Tracking is driven by mouse-move monitors, so a boundary crossing takes
/// effect on the very event that caused it, with a low-frequency timer
/// behind them as a safety net.
public final class IslandWindow: NSPanel {
    private var hostingView: FirstMouseHostingView<LocalizedAppRoot<IslandRootView>>!
    public private(set) var layout: NotchMetrics.Layout = NotchMetrics.current()

    /// The borderless island must stay non-key during launch and automatic
    /// attention opens so a background Agent never steals focus from the
    /// editor. Once initial presentation is complete, an intentional click
    /// may make the window key so Tab, VoiceOver navigation, and the visible
    /// action shortcuts reach the real SwiftUI controls.
    private var keyboardInteractionEnabled = false
    private let textEditingCollapseOwner = UUID()
    private var holdsCollapseForTextEditing = false

    /// Whether the most recent consenting click had to activate the app (see
    /// `sendEvent`), and which app owned activation before it. Collapse
    /// consults them to hand activation back even when the island itself
    /// never became key.
    private var activatedByDirectEngagement = false
    private var applicationToRestoreAfterEngagement: NSRunningApplication?
    /// Set when a row tap activated the session's host app: the next release
    /// must leave activation with that app rather than restoring or
    /// deactivating (either hands the front back to the previous app).
    private var activationHandedOff = false
    /// Whether AppKit's views in this window still take it for the key
    /// window: set when it becomes key, cleared only when a loss of the
    /// keyboard is passed on to them (see `resignKey`).
    private var keyAppearanceIsLive = false

    public override var canBecomeKey: Bool {
        keyboardInteractionEnabled
    }

    /// Display › Panel Size as it applies on this window's screen. The
    /// window is as large as the largest panel that allows, plus room for
    /// the shadow, so the SwiftUI shape inside never touches its edges.
    private var panelSize = IslandPanelSize.standard
    private var containerWidth: CGFloat { panelSize.containerSize.width }
    private var containerHeight: CGFloat { panelSize.containerSize.height }

    /// The stored panel size, kept on the screen: the tallest panel ends
    /// at least this far above the screen's bottom edge.
    private static let panelBottomMargin: CGFloat = 24

    /// The screen the island belongs on: Display › Display's choice, or
    /// the main display while the chosen one is not connected.
    private static func targetScreen() -> NSScreen? {
        IslandDisplays.screen() ?? NSScreen.main
    }

    /// The display the window was last placed on.
    private var placedDisplay: String?

    private static func panelSize(on screen: NSScreen?, layout: NotchMetrics.Layout) -> IslandPanelSize {
        let stored = IslandPanelSize.stored()
        guard let screen else { return stored }
        return stored.fitted(toAvailableHeight: screen.frame.height - layout.topMargin - panelBottomMargin)
    }

    /// Cached silhouette rect in absolute screen coordinates. Updated
    /// whenever the SwiftUI side reports a new silhouette (mode flip /
    /// hover widen) or whenever the window is repositioned. The
    /// mouse-tracking timer reads this every tick; the Welcome tutorial
    /// points at it.
    ///
    /// `reportedLocalRect` is SwiftUI's last report, in its own coordinates.
    var reportedLocalRect: CGRect?
    public private(set) var silhouetteScreenRect: CGRect = .zero {
        didSet {
            guard silhouetteScreenRect != oldValue else { return }
            onSilhouetteScreenRectChanged?(silhouetteScreenRect)
        }
    }

    /// Observers of the visible silhouette (the Welcome tutorial follows the
    /// island as it opens and closes). Called on the main thread.
    public var onSilhouetteScreenRectChanged: ((CGRect) -> Void)?

    private var mouseTrackingTimer: Timer?
    private var mouseMoveMonitors: [Any] = []
    private var mouseTrackingStarted = false
    private var pointerWasInsideSilhouette: Bool?
    /// Interval the live timer was scheduled with, so a tick only pays for
    /// rescheduling when the cursor actually crosses the boundary.
    private var mouseTrackingInterval: TimeInterval =
        IslandWindowMouseTrackingPolicy.idleWatchdogInterval

    // MARK: Keeping out of sight (`IslandVisibility`)

    private var presence = IslandPresence()
    /// When the island last had nothing to show; nil while it has.
    private var idleSince: Date?
    private var idleHideTimer: Timer?
    private var visibilityDefaultsObserver: NSObjectProtocol?
    /// Faded out because nothing is going on.
    public private(set) var isHiddenForIdle = false
    /// Faded out because another app's window fills this display.
    public private(set) var isHiddenForFullscreen = false
    private var isOutOfSight = false
    private var fullscreenWatchTimer: Timer?
    private var fullscreenObservers: [NSObjectProtocol] = []

    /// Whether the pointer is over the island's place right now.
    private var pointerIsOnSilhouette: Bool {
        silhouetteScreenRect.width > 0 && silhouetteScreenRect.contains(NSEvent.mouseLocation)
    }

    /// The one place the root view is built: launch and every reposition
    /// install the same callbacks. (A reposition that left the presence
    /// callback out kept the window from ever learning that something
    /// waited, so hiding in full screen hid requests too.)
    private func makeRootView(layout: NotchMetrics.Layout) -> LocalizedAppRoot<IslandRootView> {
        LocalizedAppRoot {
            IslandRootView(
                baseLayout: layout,
                containerWidth: containerWidth,
                panelSize: panelSize,
                onSilhouetteRectChanged: { [weak self] rect in
                    self?.reportedLocalRect = rect
                    self?.cacheSilhouetteScreenRect(localRect: rect)
                },
                onPresenceChanged: { [weak self] presence in
                    self?.updatePresence(presence)
                }
            )
        }
    }

    func updatePresence(_ new: IslandPresence) {
        guard new != presence else { return }
        presence = new
        applyVisibility()
    }

    /// Bring both switches' effect in line with what is going on now.
    private func applyVisibility(now: Date = .now) {
        // Full screen: another app's window covers this whole display.
        let hidesInFullscreen = IslandVisibility.hidesInFullscreen()
        scheduleFullscreenWatch(hidesInFullscreen)
        let covered = hidesInFullscreen && FullscreenCover.coversDisplay(of: screen ?? NSScreen.main)
        let hiddenForFullscreen = covered
            && !IslandVisibility.showsOverFullscreen(hideInFullscreen: true, presence: presence)

        // Idle: the clock runs while nothing is going on.
        let enabled = IslandVisibility.hidesWhenIdle()
        idleHideTimer?.invalidate(); idleHideTimer = nil
        if enabled, IslandVisibility.isIdle(presence) {
            if idleSince == nil { idleSince = now }
        } else {
            idleSince = nil
        }
        let idleFor = idleSince.map { now.timeIntervalSince($0) }
        let hiddenForIdle = IslandVisibility.hidesForIdle(enabled: enabled, idleFor: idleFor,
                                                          pointerOnIsland: pointerIsOnSilhouette)
        if let idleFor, !hiddenForIdle {
            // Look again when the rest is over (or a second later, when
            // only the pointer kept it).
            let wait = max(1, IslandVisibility.idleDelay - idleFor)
            let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.applyVisibility() }
            }
            RunLoop.main.add(timer, forMode: .common)
            idleHideTimer = timer
        }
        isHiddenForIdle = hiddenForIdle
        isHiddenForFullscreen = hiddenForFullscreen
        setOutOfSight(hiddenForIdle || hiddenForFullscreen)
    }

    /// While "Hide in Full Screen" is on, look again whenever the space or
    /// the front app changes (and a moment later, once the transition has
    /// settled), and every few seconds for a window that fills the display
    /// without a space of its own (a browser's video).
    private func scheduleFullscreenWatch(_ enabled: Bool) {
        guard enabled != (fullscreenWatchTimer != nil) else { return }
        fullscreenWatchTimer?.invalidate(); fullscreenWatchTimer = nil
        for observer in fullscreenObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        fullscreenObservers = []
        guard enabled else { return }
        let recheck: (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applyVisibility()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.applyVisibility() }
            }
        }
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            fullscreenObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: name, object: nil, queue: .main, using: recheck))
        }
        let timer = Timer(timeInterval: FullscreenCover.watchInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyVisibility() }
        }
        RunLoop.main.add(timer, forMode: .common)
        fullscreenWatchTimer = timer
    }

    private func setOutOfSight(_ hidden: Bool) {
        guard hidden != isOutOfSight else { return }
        isOutOfSight = hidden
        let target: CGFloat = hidden ? 0 : 1
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            alphaValue = target
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = IslandVisibility.fadeDuration
                animator().alphaValue = target
            }
        }
    }

    /// The pointer reached the island's place while it rested: it is there
    /// to be opened, and its rest starts over.
    private func wakeFromIdleForPointer() {
        guard isHiddenForIdle else { return }
        idleSince = .now
        applyVisibility()
    }

    /// Whether the poll below last set the pointing-hand cursor. Cursor
    /// writes happen only on transitions, so panel sub-elements (task
    /// cards, buttons) remain free to set their own cursor while expanded.
    private var cursorShowsPointingHand = false

    public init() {
        let initialLayout = NotchMetrics.current()
        let initialSize = Self.panelSize(on: Self.targetScreen(), layout: initialLayout)
        panelSize = initialSize

        super.init(
            contentRect: NSRect(origin: .zero, size: initialSize.containerSize),
            // A panel that does not activate its app (contract v7.2.96):
            // only such a window keeps the look of holding the keyboard,
            // and with it the system's glass in full, after the keyboard
            // has gone back to another app (see `resignKey`).
            styleMask: IslandWindowKeyboardFocusPolicy.styleMask,
            backing: .buffered,
            defer: false
        )

        // A panel hides when its app stops being active unless told not
        // to; the island is always there.
        hidesOnDeactivate = false
        isFloatingPanel = false
        becomesKeyOnlyIfNeeded = false
        isOpaque = false
        backgroundColor = .clear
        // Borderless windows otherwise expose an empty AX title (just
        // "window"). The title is never drawn; it gives assistive technology
        // a stable product-level destination. A borderless status-level
        // window is not promised as a standard Window-menu entry.
        let accessibleWindowName = L10n.string("Dev Island")
        title = accessibleWindowName
        setAccessibilityLabel(accessibleWindowName)
        // No system shadow, ever. The window is as large as the largest
        // panel and its visible shape changes on every frame of the morph;
        // the window server computes a shadow once, when asked, and keeps
        // it. The surface casts its own shadow inside the window
        // (`IslandMorphSurface`), which grows and fades with it.
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        // Default to click-through. The mouse-tracking timer below
        // toggles this back to `false` when the cursor is over the
        // silhouette so the bar / panel respond to clicks normally.
        ignoresMouseEvents = true
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none

        let host = FirstMouseHostingView(rootView: makeRootView(layout: initialLayout))
        self.hostingView = host
        contentView = host

        layout = initialLayout
        reposition()

        // Must precede any cursor writes from the poll below — without it
        // macOS discards NSCursor.set() from non-active apps entirely
        // (the hand only flashed during clicks, never on hover).
        BackgroundCursor.enable()
        startMouseTracking()

        // The two visibility switches take effect as soon as they change.
        visibilityDefaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applyVisibility()
                self?.applyCaptureExclusion()
                self?.applyDisplayChoice()
                self?.applyPanelSize()
                self?.applyBarLayout()
            }
        }
        applyVisibility()
        applyCaptureExclusion()
    }

    /// Display › Panel Size takes effect as soon as it changes: the window
    /// is resized around the same top-centre point.
    private func applyPanelSize() {
        guard Self.panelSize(on: Self.targetScreen(), layout: layout) != panelSize else { return }
        reposition()
    }

    /// Display › Display takes effect as soon as it changes: the island
    /// moves to the top of the chosen display.
    private func applyDisplayChoice() {
        guard let target = Self.targetScreen(), IslandDisplays.uuid(of: target) != placedDisplay else { return }
        reposition()
    }

    /// Display › Layout takes effect as soon as it changes: the collapsed
    /// island is redrawn at the other width.
    private func applyBarLayout() {
        guard (IslandBarLayoutStyle.stored() == .detailed) != layout.isDetailed else { return }
        reposition()
    }

    /// Quiet scenes › When Recording or Sharing the Screen (contract v7.2.87).
    private func applyCaptureExclusion() {
        let type = QuietScenes.sharingType()
        if sharingType != type { sharingType = type }
    }

    deinit {
        idleHideTimer?.invalidate()
        fullscreenWatchTimer?.invalidate()
        for observer in fullscreenObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        if let visibilityDefaultsObserver { NotificationCenter.default.removeObserver(visibilityDefaultsObserver) }
        mouseTrackingTimer?.invalidate()
        for monitor in mouseMoveMonitors {
            NSEvent.removeMonitor(monitor)
        }
    }

    /// Arm click-to-focus only after AppDelegate has completed the historical
    /// makeKeyAndOrderFront -> accessory-policy launch sequence. Keeping this
    /// as a separate lifecycle edge prevents a newly launched background App
    /// from becoming key merely because the always-on island was ordered.
    public func enableKeyboardInteraction() {
        keyboardInteractionEnabled = true
    }

    /// Release focus when the panel collapses. If another Dev Island window
    /// (Settings, onboarding, or the DEBUG sandbox) is key, leave it alone.
    ///
    /// Activation completes asynchronously after the consenting click, so
    /// AppKit may have keyed some other window of ours (or none) by the time
    /// the panel collapses. The island still owes the user's editor its focus
    /// back in that case; only a conventional surface the user moved on to
    /// may keep the app active.
    /// A row tap just activated the session's host app (`TaskStore.jumpToTask`).
    /// The collapse that follows must not hand activation back to whatever
    /// was frontmost before the click, or the jump is undone.
    public func handOffActivation() {
        applicationToRestoreAfterEngagement = nil
        activationHandedOff = true
    }

    public func releaseKeyboardInteraction() {
        releaseTextEditingHold()
        let keyWindow = NSApp.keyWindow
        let conventionalSurface = Self.visibleConventionalSurface()
        // Every fold ends what the last click or jump set up. Left behind, a
        // jump made while Settings was open (or from the switcher) would
        // stop a later fold from handing the keyboard back.
        defer {
            applicationToRestoreAfterEngagement = nil
            activatedByDirectEngagement = false
            activationHandedOff = false
        }
        guard IslandWindowKeyboardFocusPolicy.shouldReleaseActivation(
            islandIsKey: keyWindow === self,
            activatedByDirectEngagement: activatedByDirectEngagement,
            conventionalSurfaceIsOpen: conventionalSurface != nil
        ) else {
            // Settings, the tour or the sandbox stays in charge; if the island
            // borrowed the keyboard for the panel, hand it straight back.
            if keyWindow === self, let conventionalSurface {
                conventionalSurface.makeKey()
            }
            return
        }

        if keyWindow === self {
            resignKey()
        }
        let application = applicationToRestoreAfterEngagement
        let handedOff = activationHandedOff
        // After a jump the host app already holds our yielded activation;
        // both restoring the previous app and `deactivate()` would hand the
        // front straight back to it (seen live 2026-09-24: the row's session
        // came forward, then the editor took it back).
        if handedOff {
            return
        }
        // A one-sided deactivate leaves Dev Island frontmost on macOS 14+.
        // Mirror AppDelegate's Dock-lease release: yield to the app that had
        // focus, then ask it to take activation from us.
        if let application, !application.isTerminated {
            NSApp.yieldActivation(to: application)
            if application.activate(from: NSRunningApplication.current, options: []) {
                return
            }
        }
        NSApp.deactivate()
    }

    public override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let accepted = super.makeFirstResponder(responder)
        reconcileTextEditingHold()
        return accepted
    }

    public override func becomeKey() {
        super.becomeKey()
        keyAppearanceIsLive = true
        reconcileTextEditingHold()
    }

    /// While a glass look is drawn, losing the keyboard is not passed on
    /// to AppKit's views (contract v7.2.96). Being told is what makes them
    /// frost the system's glass: measured on macOS 27.2, glass in a
    /// non-activating panel that keeps this to itself stays drawn in full,
    /// bending what is behind it, after another app has taken the
    /// keyboard, and so does glass added later. `isKeyWindow` still
    /// reports the truth and the keyboard goes where macOS sends it; only
    /// the look of being key stays. The price: a text field left focused
    /// in the panel keeps its caret.
    public override func resignKey() {
        if IslandWindowKeyboardFocusPolicy.keepsKeyAppearance(
            drawsSystemGlass: Self.drawsSystemGlass(), keyAppearanceIsLive: keyAppearanceIsLive
        ) {
            reconcileTextEditingHold()
            return
        }
        super.resignKey()
        keyAppearanceIsLive = false
        reconcileTextEditingHold()
    }

    public override func close() {
        releaseTextEditingHold()
        super.close()
    }

    private func releaseTextEditingHold() {
        holdsCollapseForTextEditing = false
        IslandCoordinator.shared.setAutomaticCollapseSuppressed(false, owner: textEditingCollapseOwner)
    }

    private func reconcileTextEditingHold() {
        // Preserve keyboard editing when only the pointer leaves. Reuse the
        // receipt hold mechanism; explicit Escape/outside-click still closes.
        let coordinator = IslandCoordinator.shared
        let editor = firstResponder as? NSTextView
        let editing = coordinator.mode == .expanded && isVisible && isKeyWindow
            && editor?.window === self && editor?.isEditable == true
            && editor?.isHiddenOrHasHiddenAncestor == false
        guard editing != holdsCollapseForTextEditing else { return }
        holdsCollapseForTextEditing = editing
        coordinator.setAutomaticCollapseSuppressed(editing, owner: textEditingCollapseOwner)
        if !editing {
            reconcileAutomaticCollapse(pointerInside: silhouetteScreenRect.contains(NSEvent.mouseLocation))
        }
    }

    private static func isConventionalSurface(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        #if DEBUG
        if window is DebugSandboxWindow { return true }
        #endif
        return window is SettingsWindow || window is OnboardingWindow
    }

    private static func visibleConventionalSurface() -> NSWindow? {
        NSApp.windows.first { $0.isVisible && isConventionalSurface($0) }
    }

    public override func sendEvent(_ event: NSEvent) {
        if IslandWindowKeyboardFocusPolicy.shouldActivate(
            eventType: event.type,
            interactionEnabled: keyboardInteractionEnabled,
            ignoresMouseEvents: ignoresMouseEvents
        ) {
            // Click is the consent boundary: programmatic expansion remains
            // passive, while direct engagement unlocks the keyboard path.
            //
            // A borderless accessory window never activates its app on its
            // own, and SwiftUI buttons inside the panel (gear, history, task
            // rows, decisions) only act on clicks that reach a key window of
            // the active app — the compact bar's tap gesture is the one
            // control that does not care. Without activation the first
            // engagement expanded the panel but every button inside stayed
            // inert until some other surface (Settings, the tour) had made
            // the app active. Activate here, on the same consenting click;
            // collapse hands activation back through releaseKeyboardInteraction.
            engageKeyboard()
        }
        super.sendEvent(event)
    }

    /// The panel opened under the user's own pointer and draws the system's
    /// glass (contract v7.2.94). macOS draws that glass in full only in a
    /// window that holds the keyboard, and frosts it anywhere else; the
    /// owner wants the one look whether or not they click. So a pointer
    /// open engages the island the way a click does, and collapse hands
    /// the keyboard back the same way (`releaseKeyboardInteraction`).
    /// An open the island makes by itself never comes here.
    public func engageForPointerOpen() {
        guard IslandWindowKeyboardFocusPolicy.shouldEngageOnPointerOpen(
            interactionEnabled: keyboardInteractionEnabled, keyAppearanceIsLive: keyAppearanceIsLive
        ) else { return }
        engageKeyboard()
    }

    /// Whether the open panel's look draws the system's glass now.
    static func drawsSystemGlass(defaults: UserDefaults = .standard) -> Bool {
        IslandPanelLook.glass(
            storedLook: defaults.string(forKey: IslandPanelLook.preferenceKey) ?? IslandPanelLook.defaultValue.rawValue,
            storedLevel: "", storedReadability: "",
            reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        ) != nil
    }

    /// Hold the keyboard once, for about a third of a second, as the app
    /// starts (contract v7.2.96). macOS draws its glass in full in a window
    /// that holds the keyboard and frosts it once the window's views are
    /// told it was lost. This panel keeps that to itself while a glass
    /// look is drawn (`resignKey`), so having been key once is enough: the
    /// glass is in full for every later open, however the panel opens,
    /// and the keyboard is not taken again. If this does not make the
    /// window key, the first open under the user's pointer does
    /// (`engageForPointerOpen`).
    public func primeKeyAppearance() {
        guard keyboardInteractionEnabled, !keyAppearanceIsLive, Self.drawsSystemGlass() else { return }
        let me = ProcessInfo.processInfo.processIdentifier
        var other = NSWorkspace.shared.frontmostApplication
        if other?.processIdentifier == me { other = Self.applicationBehind() }
        if !NSApp.isActive { NSApp.activate() }
        makeKey()
        DispatchQueue.main.asyncAfter(deadline: .now() + IslandWindowKeyboardFocusPolicy.primingHold) { [weak self] in
            guard let self else { return }
            // A window of ours the user is in takes the keyboard instead.
            if let surface = Self.visibleConventionalSurface() {
                if NSApp.keyWindow === self { surface.makeKey() }
                return
            }
            // A panel opened meanwhile keeps it; collapse hands it back.
            guard IslandCoordinator.shared.mode == .collapsed else { return }
            if let other, !other.isTerminated {
                NSApp.yieldActivation(to: other)
                if other.activate(from: NSRunningApplication.current, options: []) { return }
            }
            NSApp.deactivate()
        }
    }

    /// The app that owns the frontmost ordinary window other than ours:
    /// who to hand the keyboard back to when this app is already in front
    /// as it starts. Reads window owners and layers only, never titles.
    private static func applicationBehind() -> NSRunningApplication? {
        let me = ProcessInfo.processInfo.processIdentifier
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        for window in windows {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t, pid != me else { continue }
            return NSRunningApplication(processIdentifier: pid)
        }
        return nil
    }

    private func engageKeyboard() {
        activationHandedOff = false
        if !NSApp.isActive {
            let frontmost = NSWorkspace.shared.frontmostApplication
            applicationToRestoreAfterEngagement =
                frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier
                    ? nil
                    : frontmost
            activatedByDirectEngagement = true
            NSApp.activate()
        }
        makeKey()
    }

    // MARK: - Click-through tracking

    /// Convert a SwiftUI-local silhouette rect (top-left origin, in
    /// content-view coords) to absolute screen coordinates (bottom-left
    /// origin) and cache it for the mouse tracker.
    private func cacheSilhouetteScreenRect(localRect: CGRect) {
        // Top-left → window-local (bottom-left) Y flip.
        let contentH = containerHeight
        let windowLocalY = contentH - localRect.origin.y - localRect.height

        // Window-local → screen by adding the window's frame origin
        // (which is itself in screen coords, bottom-left).
        let origin = self.frame.origin
        silhouetteScreenRect = CGRect(
            x: origin.x + localRect.origin.x,
            y: origin.y + windowLocalY,
            width: localRect.width,
            height: localRect.height
        )

        // A phase completion can grow the accepted region under a stationary
        // pointer. Reconcile immediately so the first click never waits for
        // the 250ms idle safety timer and falls through to the app below.
        if mouseTrackingStarted {
            tickMouseTracking(forceCollapseReconciliation: true)
        }
    }

    private func startMouseTracking() {
        installMouseMoveMonitors()
        scheduleMouseTrackingTimer(
            interval: IslandWindowMouseTrackingPolicy.idleWatchdogInterval
        )
        mouseTrackingStarted = true
        tickMouseTracking(forceCollapseReconciliation: true)
    }

    /// Mouse-move monitors make boundary crossings synchronous with the
    /// event that caused them. On a timer alone, `ignoresMouseEvents`
    /// lagged the cursor by up to one interval, so a fast move-then-click
    /// landed while the window was still click-through and the first click
    /// on the bar went silently to the app underneath.
    ///
    /// Mouse events need no accessibility authorization (unlike keyDown),
    /// so this works without prompting. The global monitor covers the
    /// normal case where another app is active; the local one covers our
    /// own (Settings open, notification click).
    private func installMouseMoveMonitors() {
        let mask: NSEvent.EventTypeMask = [
            .mouseMoved,
            .leftMouseDragged,
            .rightMouseDragged,
            .otherMouseDragged,
        ]

        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.tickMouseTracking()
        }) {
            mouseMoveMonitors.append(global)
        }

        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.tickMouseTracking()
            return event
        }) {
            mouseMoveMonitors.append(local)
        }
    }

    private func scheduleMouseTrackingTimer(interval: TimeInterval) {
        mouseTrackingTimer?.invalidate()
        mouseTrackingInterval = interval
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.tickMouseTracking()
        }
        // Run during scrolling / dragging too — without .common mode the
        // timer pauses while the user is actively moving the cursor in
        // certain UI contexts.
        RunLoop.main.add(timer, forMode: .common)
        mouseTrackingTimer = timer
    }

    private func tickMouseTracking(forceCollapseReconciliation: Bool = false) {
        // Also notices a removed or newly read-only editor without a new timer.
        reconcileTextEditingHold()
        // Skip work until we have a real silhouette to compare against.
        guard silhouetteScreenRect.width > 0, silhouetteScreenRect.height > 0 else { return }
        let cursor = NSEvent.mouseLocation  // already screen coords (bottom-left)
        let inside = silhouetteScreenRect.contains(cursor)
        let crossedBoundary = pointerWasInsideSilhouette != inside
        pointerWasInsideSilhouette = inside
        if inside { wakeFromIdleForPointer() }
        // Out of sight over a full-screen app, the island is not there to
        // be hovered or clicked either: the top of the screen is the app's.
        let shouldIgnore = !inside || isHiddenForFullscreen
        if ignoresMouseEvents != shouldIgnore {
            ignoresMouseEvents = shouldIgnore
        }

        // Spin fast only while the cursor is on the silhouette — that's the
        // only time the cursor re-assert below has anything to do. Away
        // from the island (nearly always) a one-second watchdog is enough,
        // because move monitors and silhouette changes own the immediate
        // transitions.
        let coordinatorMode = IslandCoordinator.shared.mode
        let hoveringControl = IslandCursorAffordance.wantsPointingHand
        let wantedInterval = IslandWindowMouseTrackingPolicy.interval(
            pointerInside: inside,
            mode: coordinatorMode,
            hoveringControl: hoveringControl
        )
        if wantedInterval != mouseTrackingInterval {
            scheduleMouseTrackingTimer(interval: wantedInterval)
        }

        // Pointing-hand affordance for the collapsed bar (the whole bar is
        // one big "open the panel" button) and for any panel control that
        // reports hover. Driven from this poll — the SwiftUI-side NSCursor
        // push/pop was unreliable in this borderless, non-key window (AppKit
        // cursorUpdate kept resetting to arrow, and the pop leg never ran
        // after click-to-expand), and a one-shot set() from a row's onHover
        // was clobbered by the active app within a second.
        let wantsHand = inside && !isHiddenForFullscreen
            && (coordinatorMode == .collapsed || hoveringControl)
        if wantsHand {
            // Re-assert EVERY tick, not just on the transition: as a
            // non-active app our set() can be clobbered whenever the
            // system or the active app touches the cursor, and there's no
            // notification for that. set() is idempotent and cheap at
            // 25Hz, so continuous re-assert is the reliable option.
            NSCursor.pointingHand.set()
            cursorShowsPointingHand = true
        } else if cursorShowsPointingHand {
            cursorShowsPointingHand = false
            NSCursor.arrow.set()
        }

        // Direct-click opens are already armed. Reconcile on real boundary
        // crossings and whenever a newly published phase rect changes under
        // a stationary pointer; repeated outside mouse moves do not reset the
        // grace-period timer.
        if crossedBoundary || forceCollapseReconciliation {
            reconcileAutomaticCollapse(pointerInside: inside)
        }
    }

    /// Whether the pointer is on any display's island right now, read
    /// fresh rather than from the last poll.
    static func pointerIsOnAnIsland() -> Bool {
        let cursor = NSEvent.mouseLocation
        return (NSApp?.windows ?? []).contains { window in
            // An island that is out of sight is not being pointed at.
            guard let island = window as? IslandWindow, island.isVisible, !island.isOutOfSight else { return false }
            return island.silhouetteScreenRect.contains(cursor)
        }
    }

    private func reconcileAutomaticCollapse(pointerInside: Bool) {
        let coordinator = IslandCoordinator.shared
        guard coordinator.mode == .expanded,
              coordinator.automaticCollapseArmed else { return }
        if pointerInside {
            coordinator.cancelCollapse()
        } else {
            coordinator.scheduleCollapse()
        }
    }

    // MARK: - Window plumbing

    /// Re-measure the island's screen and pin the window. The window itself
    /// stays at `containerWidth × containerHeight`, which change only with
    /// Display › Panel Size; otherwise only its position changes here. The
    /// morph happens inside SwiftUI.
    public func reposition() {
        guard let screen = Self.targetScreen() else { return }
        placedDisplay = IslandDisplays.uuid(of: screen)
        let newLayout = NotchMetrics.layout(for: screen)
        layout = newLayout
        panelSize = Self.panelSize(on: screen, layout: newLayout)
        hostingView.rootView = makeRootView(layout: newLayout)

        let frame = screen.frame
        let origin = NSPoint(
            x: frame.midX - containerWidth / 2,
            // Window's TOP edge sits `topMargin` below the screen's top.
            // Notched: 0 → bar wraps the hardware notch at screen top.
            // Synthetic: menu-bar-height → bar floats just below the
            //   menu bar, in normal drawable area (macOS 26's menu bar
            //   refuses to host arbitrary windows on top of itself).
            y: frame.maxY - containerHeight - newLayout.topMargin
        )
        setFrame(NSRect(origin: origin, size: NSSize(width: containerWidth, height: containerHeight)),
                 display: true)

        // Re-compute the cached silhouette in screen coords now that the
        // window has a new origin. SwiftUI reports its rect only when it
        // changes, so what it last reported still stands: a panel that is
        // open while a display comes or goes keeps taking clicks. The idle
        // layout is the seed until the first report.
        cacheSilhouetteScreenRect(localRect: reportedLocalRect ?? idleLocalRect(for: newLayout))
    }

    /// Silhouette rect in CONTENT VIEW local coords (top-left origin) for
    /// the COLLAPSED, NOT-HOVERED state. Mirrors
    /// `IslandRootView.silhouetteRect`'s math.
    private func idleLocalRect(for layout: NotchMetrics.Layout) -> CGRect {
        let w = layout.totalWidth
        let h = layout.barHeight
        return CGRect(
            x: (containerWidth - w) / 2,
            y: 0,
            width: w,
            height: h
        )
    }
}

/// Hosts the island content and accepts the first click.
///
/// Once `enableKeyboardInteraction()` lets the window become key, AppKit's
/// default for a non-key window is to spend the first click on activation and
/// deliver nothing to the view, so a hover-then-click on the island needed a
/// second click to expand. Accepting first mouse keeps the focus consent
/// boundary (the click still makes the window key in `sendEvent`) while the
/// same click reaches the SwiftUI tap gesture.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Pure focus policy kept outside AppKit event delivery so launch/focus
/// semantics remain regression-testable without changing the active app.
enum IslandWindowKeyboardFocusPolicy {
    static func shouldActivate(
        eventType: NSEvent.EventType,
        interactionEnabled: Bool,
        ignoresMouseEvents: Bool
    ) -> Bool {
        interactionEnabled
            && !ignoresMouseEvents
            && eventType == .leftMouseDown
    }

    /// Whether a panel the user opened with the pointer, without a click,
    /// takes the keyboard. Only once the launch sequence has armed it, the
    /// same edge a click waits for.
    ///
    /// And only until the window has held the keyboard once (contract
    /// v7.2.96): after that the glass stays drawn in full without it.
    static func shouldEngageOnPointerOpen(interactionEnabled: Bool, keyAppearanceIsLive: Bool) -> Bool {
        interactionEnabled && !keyAppearanceIsLive
    }

    /// Whether a loss of the keyboard is kept from AppKit's views, so the
    /// system's glass stays drawn in full. Only while a glass look is drawn
    /// and the views do take the window for key; the black panel is told
    /// as any window is.
    static func keepsKeyAppearance(drawsSystemGlass: Bool, keyAppearanceIsLive: Bool) -> Bool {
        drawsSystemGlass && keyAppearanceIsLive
    }

    /// The island is a borderless panel that does not activate its app.
    static let styleMask: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]
    /// How long the island holds the keyboard as the app starts.
    static let primingHold: TimeInterval = 0.35

    /// Whether the island asks for the keyboard when the user's pointer
    /// opens it. Only for a look that draws the system's glass: the black
    /// panel looks the same either way and leaves the keyboard where it is.
    static func pointerOpenWantsKeyboard(drawsSystemGlass: Bool, tutorialIsRunning: Bool) -> Bool {
        drawsSystemGlass && !tutorialIsRunning
    }

    /// Whether collapsing the panel must give activation back to the user's
    /// app. An open conventional surface (Settings, the tour, the DEBUG
    /// sandbox) keeps the app active and takes the keyboard back instead.
    /// Otherwise the island releases when it is key, and also when a
    /// consenting click took activation but AppKit keyed no window of ours
    /// (or an incidental one): the editor is still owed its focus.
    static func shouldReleaseActivation(
        islandIsKey: Bool,
        activatedByDirectEngagement: Bool,
        conventionalSurfaceIsOpen: Bool
    ) -> Bool {
        !conventionalSurfaceIsOpen && (islandIsKey || activatedByDirectEngagement)
    }
}

/// Pure cadence policy kept outside `NSWindow` so the energy/latency contract
/// can be tested without creating a real window or reading the live cursor.
///
/// Mouse-move monitors and silhouette updates own boundary responsiveness.
/// The idle timer is only a watchdog for a starved monitor or a stationary
/// pointer after an out-of-band window move, so it must not wake the process at
/// interactive cadence for the overwhelming majority of app uptime.
enum IslandWindowMouseTrackingPolicy {
    /// Fast cadence over the compact silhouette keeps re-asserting the
    /// pointing-hand cursor against AppKit/system resets.
    static let activeInterval: TimeInterval = 0.04
    /// Boundary crossings are event-driven. This only catches state changes
    /// that arrive without a mouse event or while a monitor is starved. The
    /// expanded panel uses this cadence except while a control reports
    /// hover: polling at the compact island's 25 Hz while the user is only
    /// reading would be pure main-thread work.
    static let idleWatchdogInterval: TimeInterval = 1.0

    static func interval(
        pointerInside: Bool,
        mode: IslandCoordinator.Mode,
        hoveringControl: Bool = false
    ) -> TimeInterval {
        // The expanded panel spins fast only while a control reports hover
        // (the hand has to survive the active app's cursor writes); while
        // the user reads, the watchdog is enough.
        (pointerInside && mode == .collapsed) || (pointerInside && hoveringControl)
            ? activeInterval
            : idleWatchdogInterval
    }

    static var maximumIdleWakeupsPerMinute: Int {
        Int((60 / idleWatchdogInterval).rounded(.up))
    }
}
