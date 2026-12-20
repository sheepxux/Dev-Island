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
/// - Panel hover OUT     → `scheduleCollapse()` (fires after `collapseDelay`;
///                         never while `IslandCollapseOnLeave` is off)
/// - Panel hover IN      → `cancelCollapse()`
/// - Esc / click outside → `collapse()` (installed by AppDelegate); a click
///                         outside leaves a brief reveal alone unless the
///                         owner chose otherwise (`collapseForOutsideClick`)
/// - A result, a failure → `expandBriefly`: opens, stays for its dwell,
///                         folds again (`IslandBriefReveal`)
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

    /// Whether leaving the panel folds it at all (`IslandCollapseOnLeave`,
    /// on by default). Read when a fold is scheduled and again when it
    /// fires, so the switch takes effect at once. Tests set their own.
    @ObservationIgnored var collapsesOnLeave: () -> Bool = { IslandCollapseOnLeave.isOn() }

    /// The panel opened by itself to show a result or a failure and folds
    /// again when its dwell is over (`IslandBriefReveal`). Over as soon as
    /// the user points at the panel, or anything else opens or closes it.
    public private(set) var isBriefReveal = false

    /// The panel now open, or the one that has just folded, was opened as a
    /// brief reveal. Unlike `isBriefReveal` it outlasts the dwell and the
    /// fold, and ends only when the panel is opened some other way: the
    /// window uses it to keep a reveal out of a full-screen app for the
    /// whole of its closing, not just until the flag above drops.
    public private(set) var openedAsBriefReveal = false

    /// The one session a brief reveal opened for. While it is set the panel
    /// shows only that session's row, with a row to see every session, as
    /// Vibe Island shows one card for a finished task. It outlives the
    /// dwell (a panel the user took over keeps its layout) and ends with
    /// the next open or close.
    public private(set) var briefRevealFocus: TaskIdentity?

    /// How long a folding brief reveal keeps its one row: until the panel
    /// is out of sight, so the full list does not flash back in while the
    /// island closes. The hidden panel then returns to the full list, ready
    /// for the next open. Tests set zero to clear at once.
    @ObservationIgnored var briefFocusLinger: TimeInterval = 0.5
    @ObservationIgnored private var briefFocusLingerGeneration = UUID()
    /// The session the panel's one-row layout shows, as it last reported.
    @ObservationIgnored private var briefFocusShown: TaskIdentity?
    @ObservationIgnored private var briefRevealTimer: Timer?
    /// A brief reveal's time ran out while a request held the panel: it
    /// folds as soon as nothing holds it and the pointer is away, whatever
    /// "Close When the Pointer Leaves" says (the reveal was never the
    /// pointer's). Any other open, a close, or the user taking the panel
    /// over cancels the debt.
    @ObservationIgnored private var briefFoldOwed = false
    @ObservationIgnored private var briefRevealGeneration = UUID()

    /// Whether the pointer is on the island right now. A reveal the user is
    /// pointing at when its time is up stays, and folds when they leave.
    /// Tests set their own.
    @ObservationIgnored var pointerIsOnIsland: () -> Bool = { IslandWindow.pointerIsOnAnIsland() }

    /// Whether a click outside ends a brief reveal. Tests set their own.
    @ObservationIgnored var outsideClickEndsBriefReveal: () -> Bool = {
        IslandBriefReveal.closesOnOutsideClick()
    }

    /// The panel opened by itself for something that waits on the user (an
    /// approval, a question): it shows only that request, with a row to see
    /// every session, as Vibe Island's approval focus does. Any other open,
    /// and every collapse, ends it; so does an open panel that no longer
    /// shows a focus (`noteAttentionFocus`).
    public private(set) var focusesAttention = false

    /// Whether the panel is showing a focused request right now, as it last
    /// reported, and whether it has shown one since this focus began.
    @ObservationIgnored private(set) var attentionFocusShown = false
    @ObservationIgnored private var attentionFocusHasShown = false

    /// A focused open first lays the hidden panel out focused, then opens a
    /// frame later, so the silhouette morphs to the focused height in one
    /// spring instead of heading for the full list and shrinking. Tests set
    /// zero to open at once.
    @ObservationIgnored var attentionOpenDelay: TimeInterval = 1.0 / 30

    /// How long an open focus waits for its first request to show. A hook's
    /// waiting signal arrives before its request is stored, so the card can
    /// land after the panel opens; a focus that never shows by then is over.
    @ObservationIgnored var attentionFocusGrace: TimeInterval = 1.0

    /// How long a focused open may wait, still collapsed, for its card to
    /// arrive before it opens anyway: long enough for a hook request to be
    /// stored, short enough that the island never feels late.
    @ObservationIgnored var attentionCardWait: TimeInterval = 0.25

    /// Every session a focus was opened for. Those that wait without a
    /// card keep their row in the focus, wherever the highlight moves.
    public private(set) var attentionFocusSessions: Set<TaskIdentity> = []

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

    /// The user's own pointer opened the panel and its look draws the
    /// system's glass, which macOS draws in full only for a window that
    /// holds the keyboard. AppKit-side plumbing, as above.
    @ObservationIgnored
    public var onPointerOpenWantsKeyboard: (() -> Void)?

    public static let expandDelay: TimeInterval = 0.12
    /// How long the panel stays after the pointer leaves it: 0.15 s, the
    /// pause measured on Vibe Island (0.1 to 0.2 s, hands-on notes A5).
    /// Long enough that a pointer cutting a corner of the panel on its way
    /// back in cancels it, short enough that the panel is gone when the
    /// pointer arrives where it was going. It was 0.6 s, chosen to forgive
    /// a diagonal exit; that kept the panel over the work for most of a
    /// second after the user had left it.
    public static let collapseDelay: TimeInterval = 0.15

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

    /// Collapse runs on its own curve, quick away and slow to rest; see
    /// `Motion.islandCollapse`.
    public static func modeAnimation(expanding: Bool) -> Animation {
        Motion.respectingReducedMotion(
            Motion.systemPrefersReducedMotion,
            preferred: Motion.islandMorph(expanding: expanding)
        )
    }

    @ObservationIgnored private var expandTimer: Timer?
    @ObservationIgnored private var attentionOpenTimer: Timer?
    @ObservationIgnored private var attentionGraceTimer: Timer?
    /// A fired timer may already have queued its main-actor work; each
    /// schedule gets a new generation, so stale work does nothing.
    @ObservationIgnored private var attentionOpenGeneration = UUID()
    /// When a pending focused open stops waiting for its card, on the
    /// monotonic clock, so a clock change or a burst of joining triggers
    /// cannot hold the island back.
    @ObservationIgnored private var attentionOpenDeadline: TimeInterval = 0
    @ObservationIgnored private var attentionGraceGeneration = UUID()
    @ObservationIgnored private var collapseTimer: Timer?
    @ObservationIgnored private var collapseGeneration = UUID()
    @ObservationIgnored private var automaticCollapseHolds: Set<UUID> = []
    @ObservationIgnored private var navigationCancellation: (owner: UUID, cancel: @MainActor () -> Void)?

    init() {}

    // MARK: - Direct control

    public func expand() {
        cancelAllTimers()
        automaticCollapseArmed = false
        endAttentionFocus()
        openedAsBriefReveal = false
        setMode(.expanded)
    }

    /// Open by itself for a request that waits on the user. From a collapsed
    /// island the panel focuses on the request; a panel that is showing a
    /// focused request stays focused for the next one; a panel the user is
    /// reading in full stays as they left it.
    public func expandForAttention(highlighting task: TaskIdentity? = nil) {
        guard mode == .collapsed else {
            // The flag is only ever set while a focus shows or waits for its
            // first request (`noteAttentionFocus` ends it otherwise), so it
            // says whether this panel is in focus.
            let focuses = focusesAttention
            let sessions = attentionFocusSessions
            let keepsGrace = attentionGraceTimer
            let graceGeneration = attentionGraceGeneration
            attentionGraceTimer = nil
            if let task { expand(highlighting: task) } else { expand() }
            focusesAttention = focuses
            if focuses {
                attentionGraceTimer = keepsGrace
                attentionGraceGeneration = graceGeneration
                attentionFocusSessions = sessions.union(task.map { [$0] } ?? [])
            } else {
                keepsGrace?.invalidate()
            }
            return
        }
        // A second trigger before the open joins the same focus.
        let joins = focusesAttention && attentionOpenTimer != nil
        cancelAllTimers()
        automaticCollapseArmed = false
        // A request outranks a result that was about to open the island.
        if briefRevealFocus != nil { briefRevealFocus = nil }
        if let task { highlightedTask = task }
        if !joins {
            attentionFocusSessions = []
            attentionFocusShown = false
            attentionFocusHasShown = false
        }
        if let task { attentionFocusSessions.insert(task) }
        focusesAttention = true
        guard attentionOpenDelay > 0 else { return finishAttentionOpen(generation: attentionOpenGeneration) }
        // A joining trigger keeps the first trigger's deadline.
        if !joins { attentionOpenDeadline = ProcessInfo.processInfo.systemUptime + attentionCardWait }
        scheduleAttentionOpen()
    }

    private func scheduleAttentionOpen() {
        let generation = UUID()
        attentionOpenGeneration = generation
        attentionOpenTimer = Self.commonModesTimer(after: attentionOpenDelay) { [weak self] in
            self?.finishAttentionOpen(generation: generation)
        }
    }

    /// Opens once the hidden panel shows the focused card, or when the card
    /// is late, so the silhouette morphs straight to the focused height.
    private func finishAttentionOpen(generation: UUID) {
        guard generation == attentionOpenGeneration else { return }
        attentionOpenTimer = nil
        guard mode == .collapsed, focusesAttention else { return }
        if !attentionFocusShown, attentionOpenDelay > 0,
           ProcessInfo.processInfo.systemUptime < attentionOpenDeadline {
            return scheduleAttentionOpen()
        }
        let hasShown = attentionFocusHasShown
        let shown = attentionFocusShown
        let sessions = attentionFocusSessions
        if let task = highlightedTask { expand(highlighting: task) } else { expand() }
        focusesAttention = true
        attentionFocusHasShown = hasShown
        attentionFocusShown = shown
        attentionFocusSessions = sessions
    }

    /// The panel says whether it is showing a focused request. A focus that
    /// showed and no longer does (its requests answered, Show all) is over at
    /// once, so a later request leaves the full list alone. An open focus
    /// that has not shown yet waits `attentionFocusGrace` for its request,
    /// then ends. While collapsed the report only records.
    func noteAttentionFocus(shown: Bool) {
        attentionFocusShown = shown
        if shown {
            attentionFocusHasShown = true
            attentionGraceTimer?.invalidate(); attentionGraceTimer = nil
            attentionGraceGeneration = UUID()
            return
        }
        guard mode == .expanded, focusesAttention else { return }
        if attentionFocusHasShown {
            endAttentionFocus()
        } else if attentionGraceTimer == nil {
            let generation = UUID()
            attentionGraceGeneration = generation
            attentionGraceTimer = Self.commonModesTimer(after: attentionFocusGrace) { [weak self] in
                guard let self, generation == self.attentionGraceGeneration else { return }
                self.attentionGraceTimer = nil
                if !self.attentionFocusShown, self.mode == .expanded { self.endAttentionFocus() }
            }
        }
    }

    private func endAttentionFocus() {
        focusesAttention = false
        attentionFocusSessions = []
        // Every open and every close starts from the full list; a brief
        // reveal sets its own focus again after it.
        if briefRevealFocus != nil { briefRevealFocus = nil }
    }

    /// A one-shot main-thread timer that also fires while a menu tracks the
    /// mouse, as the island's own opens must.
    private static func commonModesTimer(after interval: TimeInterval,
                                         _ action: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: false) { _ in
            Task { @MainActor in action() }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    /// Expand from a direct click on the compact island. The pointer has
    /// already engaged with the surface, so leaving it may auto-collapse.
    public func expandFromPointer() {
        cancelAllTimers()
        automaticCollapseArmed = true
        endAttentionFocus()
        openedAsBriefReveal = false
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
        endAttentionFocus()
        openedAsBriefReveal = false
        setMode(.expanded)
    }

    /// Open by itself for something that does not wait on the user, and
    /// fold again after `dwell` unless the user has taken the panel over by
    /// then. Returns false when the island was left as it was.
    ///
    /// A result yields: it does not interrupt the Welcome tour, a request
    /// that waits (or is about to open the island), or a panel that is
    /// open for any other reason. A failure does not yield: it opens or
    /// retargets the panel as it always did, and only gets a dwell when the
    /// island was shut or already showing a brief reveal.
    @discardableResult
    public func expandBriefly(highlighting task: TaskIdentity, dwell: TimeInterval,
                              yields: Bool = true) -> Bool {
        let wasShut = mode == .collapsed
        let wasShutOrBrief = wasShut || isBriefReveal
        if yields {
            guard wasShutOrBrief, tutorialDemo == nil, attentionOpenTimer == nil,
                  automaticCollapseHolds.isEmpty else { return false }
        }
        // A failure opens the full list as it always did when the panel is
        // open for something else, or a request is on its way to opening it.
        guard wasShutOrBrief, attentionOpenTimer == nil, !focusesAttention else {
            expand(highlighting: task)
            return true
        }
        guard wasShut, attentionOpenDelay > 0 else {
            openBriefReveal(for: task, dwell: dwell)
            return true
        }
        // Lay the hidden panel out on this one session first and open
        // once it shows it, so the silhouette morphs straight to that
        // height instead of heading for the full list and shrinking.
        cancelAllTimers()
        endAttentionFocus()
        highlightedTask = task
        briefFocusLingerGeneration = UUID()
        briefRevealFocus = task
        let deadline = ProcessInfo.processInfo.systemUptime + attentionCardWait
        scheduleBriefOpen(for: task, dwell: dwell, deadline: deadline)
        return true
    }

    /// Opens once the hidden panel reports the one session laid out, or
    /// when that is late (`attentionCardWait`, as a focused request waits
    /// for its card).
    private func scheduleBriefOpen(for task: TaskIdentity, dwell: TimeInterval, deadline: TimeInterval) {
        let generation = UUID()
        briefRevealGeneration = generation
        briefRevealTimer = Self.commonModesTimer(after: attentionOpenDelay) { [weak self] in
            guard let self, generation == self.briefRevealGeneration, self.mode == .collapsed else { return }
            if self.briefFocusShown != task, ProcessInfo.processInfo.systemUptime < deadline {
                return self.scheduleBriefOpen(for: task, dwell: dwell, deadline: deadline)
            }
            self.openBriefReveal(for: task, dwell: dwell)
        }
    }

    /// The panel says which session its one-row layout shows, or none.
    func noteBriefFocus(shown: TaskIdentity?) {
        briefFocusShown = shown
    }

    private func openBriefReveal(for task: TaskIdentity, dwell: TimeInterval) {
        // As `expand(highlighting:)`, but the focus is in place before the
        // mode changes: the window lays the panel out as it opens, and a
        // moment without the focus would measure the full list.
        cancelAllTimers()
        automaticCollapseArmed = false
        if let tutorialDemo, !tutorialDemo.owns(task) { endTutorialDemo() }
        highlightedTask = task
        focusesAttention = false
        attentionFocusSessions = []
        briefFocusLingerGeneration = UUID()
        briefRevealFocus = task
        openedAsBriefReveal = true
        setMode(.expanded)
        isBriefReveal = true
        let generation = UUID()
        briefRevealGeneration = generation
        briefRevealTimer = Self.commonModesTimer(after: dwell) { [weak self] in
            self?.finishBriefReveal(generation: generation)
        }
    }

    private func finishBriefReveal(generation: UUID) {
        guard generation == briefRevealGeneration, isBriefReveal else { return }
        endBriefReveal()
        guard mode == .expanded else { return }
        // A request arrived meanwhile, or a receipt is showing: the panel
        // is about that now and stays. The fold is owed: armed, the panel
        // folds once the request is answered and the pointer is away.
        guard automaticCollapseHolds.isEmpty else {
            automaticCollapseArmed = true
            briefFoldOwed = true
            return
        }
        if pointerIsOnIsland() {
            // The user is pointing at it: it is theirs, and folds when the
            // pointer leaves.
            automaticCollapseArmed = true
        } else {
            collapse()
        }
    }

    private func endBriefReveal() {
        briefRevealTimer?.invalidate(); briefRevealTimer = nil
        briefRevealGeneration = UUID()
        isBriefReveal = false
        briefFoldOwed = false
    }

    /// A click somewhere else on the screen. It closes the panel, except a
    /// brief reveal the user has not touched: that arrived while they were
    /// working elsewhere, and goes by itself.
    public func collapseForOutsideClick() {
        if isBriefReveal, !outsideClickEndsBriefReveal() { return }
        collapse()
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
        // A brief reveal folds with its one row still in place.
        let folding = mode == .expanded && briefFocusLinger > 0 ? briefRevealFocus : nil
        endAttentionFocus()
        highlightedTask = nil
        explicitRevealIntent = nil
        if let folding {
            briefRevealFocus = folding
            let generation = UUID()
            briefFocusLingerGeneration = generation
            _ = Self.commonModesTimer(after: briefFocusLinger) { [weak self] in
                guard let self, generation == self.briefFocusLingerGeneration,
                      self.mode == .collapsed, self.briefRevealFocus == folding else { return }
                self.briefRevealFocus = nil
            }
        }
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
        // island between its beats; the tour decides when it closes. Nor
        // does it fold while the owner has turned folding on leave off.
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
            if briefFoldOwed, automaticCollapseHolds.isEmpty, mode == .expanded, !pointerIsOnIsland() {
                collapse()
            }
        }
    }

    private var canAutomaticallyCollapse: Bool {
        mode == .expanded && automaticCollapseArmed && tutorialDemo == nil
            && automaticCollapseHolds.isEmpty && collapsesOnLeave()
    }

    public func armAutomaticCollapse() {
        guard mode == .expanded else { return }
        automaticCollapseArmed = true
        // The user took the panel over: it no longer goes by itself.
        endBriefReveal()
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
        attentionOpenTimer?.invalidate(); attentionOpenTimer = nil
        attentionOpenGeneration = UUID()
        attentionGraceTimer?.invalidate(); attentionGraceTimer = nil
        attentionGraceGeneration = UUID()
        endBriefReveal()
        cancelCollapse()
    }
}
