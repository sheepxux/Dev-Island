import AppKit
import Foundation
import IslandCore
import Observation
import SwiftUI

/// Orchestrates the bar ⇄ panel transition.
///
/// Owns hover-dwell timers and the current display mode; the AppDelegate
/// listens to `onModeChange` and toggles which NSWindow is visible.
///
/// Trigger semantics (current — deviates from CLAUDE_CLIENT.md §2):
/// - Bar **click**       → `expandFromPointer()`
/// - Bar hover           → widens the bar at once; resting on it for the
///                         chosen time (`IslandHoverOpen`, 0.4 s by
///                         default) opens it as a click does
/// - Panel hover OUT     → `scheduleCollapse()` (fires after `collapseDelay`)
/// - Panel hover IN      → `cancelCollapse()`
/// - Esc / click outside → `collapse()` (installed by AppDelegate)
/// - Welcome demo active → hover OUT never collapses (`tutorialDemo`)
///
/// `scheduleExpand` / `cancelExpand` are retained for symmetry but are not
/// called from production paths: the root view owns the hover rest, since
/// only it knows when the pointer is over the bar.
@Observable @MainActor
public final class IslandCoordinator {
    public static let shared = IslandCoordinator()

    public enum Mode: Equatable {
        case collapsed
        case expanded
    }

    public private(set) var mode: Mode = .collapsed

    /// Task the expanded panel should reveal and visually emphasize. This is
    /// set by notification clicks, then cleared when the user leaves the
    /// panel or opens the task.
    public private(set) var highlightedTask: TaskIdentity?

    /// A request to go to a session's terminal, made from outside the
    /// panel (the session switcher). The island carries it out through the
    /// same path as a click on the session's row.
    public struct SessionJumpRequest: Equatable {
        public let id = UUID()
        public let target: TaskIdentity
    }

    public private(set) var sessionJumpRequest: SessionJumpRequest?

    public func requestSessionJump(to target: TaskIdentity) {
        sessionJumpRequest = SessionJumpRequest(target: target)
    }

    /// A user-requested navigation is separate from background attention.
    /// Its identity changes even when the same notification is opened twice.
    public struct ExplicitRevealIntent: Equatable, Sendable {
        public let id: UUID
        public let target: TaskIdentity?
    }

    public private(set) var explicitRevealIntent: ExplicitRevealIntent?

    /// Programmatic opens stay put until the user explicitly engages with
    /// the panel. A synthetic hover-out can arrive when a view first grows
    /// under the pointer; keeping the arming bit here (rather than in view
    /// state) makes that event unable to dismiss notification/onboarding
    /// opens before they are readable.
    public private(set) var automaticCollapseArmed = false

    /// Example sessions the Welcome tutorial shows on the real island instead
    /// of TaskStore content; nil outside the tour. Orthogonal to `mode`:
    /// expand()/collapse() never touch it. `IslandRootView` reads it inside
    /// `body`, so assigning it re-renders the bar and panel like a store
    /// change, and routes answers to demo requests back here.
    private(set) var tutorialDemo: IslandTutorialDemo?

    /// The latest answer the user gave on the island to demo content. The
    /// tour observes it; it is never forwarded to TaskStore or an Agent.
    private(set) var tutorialDemoResponse: IslandTutorialDemo.Response?
    @ObservationIgnored private var tutorialDemoResponseSequence = 0

    /// Called on the main thread whenever `mode` actually changes. Kept for
    /// AppKit-side window plumbing (e.g. installing event monitors). SwiftUI
    /// views can observe `mode` directly via Observation.
    @ObservationIgnored
    public var onModeChange: ((Mode) -> Void)?

    public static let expandDelay: TimeInterval = 0.12
    /// A forgiving exit grace period. 300ms was short enough that moving
    /// diagonally from a card toward the panel edge could collapse the
    /// island before the user corrected their pointer. 450ms still feels
    /// immediate, while making the surface much harder to dismiss by
    /// accident.
    public static let collapseDelay: TimeInterval = 0.60

    /// Animation applied to every mode flip. Used by SwiftUI views
    /// observing `mode` so the bar↔panel morph feels like a single shape
    /// breathing.
    ///
    /// Resolved per access rather than stored, so toggling "Reduce motion"
    /// in System Settings takes effect on the next expand instead of
    /// needing a relaunch. `Motion.islandMorph` is the shared token — the
    /// views that ride along on this morph reach for the same one, and
    /// this used to be a second, slightly different curve of its own.
    public static var modeAnimation: Animation {
        modeAnimation(expanding: true)
    }

    /// Collapse runs on the shorter exit curve; see `Motion.islandCollapse`.
    public static func modeAnimation(expanding: Bool) -> Animation {
        Motion.respectingReducedMotion(
            Motion.systemPrefersReducedMotion,
            preferred: Motion.islandMorph(expanding: expanding)
        )
    }

    @ObservationIgnored private var expandTimer: Timer?
    @ObservationIgnored private var collapseTimer: Timer?
    @ObservationIgnored private var collapseGeneration = UUID()
    @ObservationIgnored private var automaticCollapseHolds: Set<UUID> = []
    @ObservationIgnored private var navigationCancellation: (owner: UUID, cancel: @MainActor () -> Void)?

    init() {}

    // MARK: - Direct control

    public func expand() {
        cancelAllTimers()
        automaticCollapseArmed = false
        setMode(.expanded)
    }

    /// Expand from a direct click on the compact island. The pointer has
    /// already engaged with the surface, so leaving it may auto-collapse.
    public func expandFromPointer() {
        cancelAllTimers()
        automaticCollapseArmed = true
        setMode(.expanded)
    }

    /// Bring attention to a task without leaving the current editor.
    /// A real session asking for attention always wins over the Welcome
    /// demo: the island shows the real request at once.
    public func expand(highlighting task: TaskIdentity) {
        cancelAllTimers()
        automaticCollapseArmed = false
        if let tutorialDemo, !tutorialDemo.owns(task) {
            endTutorialDemo()
        }
        highlightedTask = task
        setMode(.expanded)
    }

    /// Notification clicks and reveal shortcuts deliberately return to the
    /// sessions list. Editors keep their drafts in their own coordinators.
    public func revealExplicitly(_ task: TaskIdentity? = nil) {
        explicitRevealIntent = ExplicitRevealIntent(id: UUID(), target: task)
        cancelNavigationOperation()
        if let task {
            expand(highlighting: task)
        } else {
            endTutorialDemo()
            highlightedTask = nil
            expand()
        }
    }

    public func collapse() {
        cancelNavigationOperation()
        cancelAllTimers()
        automaticCollapseArmed = false
        highlightedTask = nil
        explicitRevealIntent = nil
        setMode(.collapsed)
    }

    public func clearHighlight() {
        highlightedTask = nil
    }

    /// Host activation must be cancelled at the input boundary, before
    /// SwiftUI's next observation pass can update the presentation state.
    func setNavigationCancellation(owner: UUID, cancel: @escaping @MainActor () -> Void) {
        if navigationCancellation?.owner != owner { cancelNavigationOperation() }
        navigationCancellation = (owner, cancel)
    }

    func clearNavigationCancellation(owner: UUID) {
        guard navigationCancellation?.owner == owner else { return }
        navigationCancellation = nil
    }

    private func cancelNavigationOperation() {
        let pending = navigationCancellation
        navigationCancellation = nil
        pending?.cancel()
    }

    public func toggle() {
        switch mode {
        case .collapsed: expand()
        case .expanded:  collapse()
        }
    }

    // MARK: - Welcome tutorial demo

    func beginTutorialDemo(_ demo: IslandTutorialDemo) {
        tutorialDemo = demo
    }

    /// Replaces the demo content while a demo is running (the next beat, or
    /// the same beat in another language). A demo that already ended stays
    /// ended so a late beat cannot cover real content.
    func updateTutorialDemo(_ demo: IslandTutorialDemo) {
        guard tutorialDemo != nil else { return }
        tutorialDemo = demo
    }

    public func endTutorialDemo() {
        guard tutorialDemo != nil else { return }
        if let highlightedTask, tutorialDemo?.owns(highlightedTask) == true {
            self.highlightedTask = nil
        }
        tutorialDemo = nil
        tutorialDemoResponse = nil
    }

    /// Records an answer given on the island. Returns true when the demo owned
    /// the request or session, in which case the caller must not forward the
    /// event to TaskStore.
    @discardableResult
    func recordTutorialDemoResponse(_ event: IslandTutorialDemo.Event) -> Bool {
        guard let tutorialDemo, tutorialDemo.owns(event) else { return false }
        tutorialDemoResponseSequence += 1
        tutorialDemoResponse = .init(sequence: tutorialDemoResponseSequence, event: event)
        return true
    }

    // MARK: - Hover-driven scheduling

    public func scheduleExpand() {
        guard mode == .collapsed else { return }
        cancelCollapse()
        expandTimer?.invalidate()
        expandTimer = Timer.scheduledTimer(
            withTimeInterval: Self.expandDelay,
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor in self?.expand() }
        }
    }

    public func cancelExpand() {
        expandTimer?.invalidate()
        expandTimer = nil
    }

    public func scheduleCollapse() {
        // While the Welcome demo owns the panel, a hover-out must not fold the
        // island between its beats; the tour decides when it closes.
        guard canAutomaticallyCollapse else { return }
        expandTimer?.invalidate(); expandTimer = nil
        cancelCollapse()
        let generation = collapseGeneration
        collapseTimer = Timer.scheduledTimer(
            withTimeInterval: Self.collapseDelay,
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.collapseGeneration == generation,
                      self.canAutomaticallyCollapse else { return }
                self.collapse()
            }
        }
    }

    public func cancelCollapse() {
        collapseTimer?.invalidate()
        collapseTimer = nil
        // Timer may already have enqueued its MainActor task.
        collapseGeneration = UUID()
    }

    /// Every display owns its hold, so a hidden panel cannot release another
    /// display's visible receipt. Explicit Escape/outside-click still closes.
    func setAutomaticCollapseSuppressed(_ suppressed: Bool, owner: UUID) {
        if suppressed {
            automaticCollapseHolds.insert(owner)
            cancelCollapse()
        } else {
            automaticCollapseHolds.remove(owner)
        }
    }

    private var canAutomaticallyCollapse: Bool {
        mode == .expanded && automaticCollapseArmed && tutorialDemo == nil
            && automaticCollapseHolds.isEmpty
    }

    public func armAutomaticCollapse() {
        guard mode == .expanded else { return }
        automaticCollapseArmed = true
    }

    // MARK: - Private

    private func setMode(_ newMode: Mode) {
        guard mode != newMode else { return }
        // Wrap the property change in withAnimation so every SwiftUI view
        // observing `mode` (e.g. IslandRootView) interpolates its
        // dependent properties — width, height, corner radius, opacity —
        // with the shared `modeAnimation` spring.
        if Motion.systemPrefersReducedMotion {
            // A shorter curve would still animate the capsule's width and
            // height. Snap geometry instead; IslandRootView keeps a quiet
            // content-opacity transition so the state change remains clear.
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) {
                mode = newMode
            }
        } else {
            withAnimation(Motion.islandMorph(expanding: newMode == .expanded)) {
                mode = newMode
            }
        }
        onModeChange?(mode)
    }

    private func cancelAllTimers() {
        expandTimer?.invalidate(); expandTimer = nil
        cancelCollapse()
    }
}
