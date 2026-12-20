import AppKit
import Carbon.HIToolbox
import IslandCore

/// User switch for the session switcher. Defaults on, as Vibe Island's does:
/// tap Control-G to open the list and choose with the arrows and Return, or
/// hold Control and press G again to go through the sessions and let go of
/// Control to jump to the highlighted one. The key is Vibe Island's (Option-G until
/// contract v7.2.52). While the switch is on, Control-G does not reach the
/// app in front: a terminal or an editor that uses it loses it.
public enum SessionSwitcherPreferences {
    public static let enabledKey = "island.shortcuts.sessionSwitcher"

    public static func registerDefaults(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [enabledKey: true])
    }

    public static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: enabledKey)
    }
}

/// The switcher's keys. Only `next` is registered while the switcher is
/// closed. `previous` and `cancel` exist only while it is open. The four
/// plain keys of the list (`listKeys`) exist only once Control has been let
/// go with the list left open, and they go when it closes: an arrow, Return
/// and Esc belong to the app in front at every other moment.
enum SessionSwitcherKey: UInt32, CaseIterable {
    case next = 1
    case previous = 2
    case cancel = 3
    case up = 4
    case down = 5
    case confirm = 6
    case dismiss = 7

    /// The keys that choose in the open list, with no modifier.
    static let listKeys: [SessionSwitcherKey] = [.up, .down, .confirm, .dismiss]

    var carbonKeyCode: UInt32 {
        switch self {
        case .next, .previous: UInt32(kVK_ANSI_G)
        case .cancel, .dismiss: UInt32(kVK_Escape)
        case .up: UInt32(kVK_UpArrow)
        case .down: UInt32(kVK_DownArrow)
        case .confirm: UInt32(kVK_Return)
        }
    }

    /// The switcher's modifier, in Carbon's bits and in AppKit's.
    static let carbonModifier = UInt32(controlKey)
    static let modifierFlag = NSEvent.ModifierFlags.control

    var carbonModifiers: UInt32 {
        switch self {
        case .next, .cancel: Self.carbonModifier
        case .previous: Self.carbonModifier | UInt32(shiftKey)
        case .up, .down, .confirm, .dismiss: 0
        }
    }
}

/// What the switcher does with each key. Kept apart from Carbon and the
/// island so it can be tested on its own.
///
/// The sessions are the island's own root sessions in the island's own
/// order: the one that needs you first. It works as Vibe Island's does:
///
/// - Tap Control-G (one press, then let go): the list opens with that
///   session ringed and stays open. Up and Down move, Return goes there,
///   Esc closes.
/// - Hold Control and press G again: every press moves on, and wraps;
///   letting go of Control goes to the ringed session, as Command-Tab does.
struct SessionSwitcherState: Equatable {
    enum Effect: Equatable {
        case none
        /// Show this session highlighted, or the empty island when nil.
        case highlight(TaskIdentity?)
        /// Control was let go after a single press: keep the list open on
        /// this session and let the plain keys choose.
        case list(TaskIdentity)
        /// Go to this session and close.
        case jump(TaskIdentity)
        /// Close without going anywhere.
        case close
    }

    private(set) var isOpen = false
    private(set) var highlighted: TaskIdentity?
    /// Control is down since a press that has not been let go yet.
    private(set) var isHolding = false
    /// Presses of G since Control went down.
    private(set) var pressesThisHold = 0
    /// The list is open with Control up: the plain keys choose.
    var isListing: Bool { isOpen && !isHolding }

    /// Control-G, or Control-Shift-G for `backwards`.
    mutating func press(candidates: [TaskIdentity], backwards: Bool = false) -> Effect {
        isHolding = true
        pressesThisHold += 1
        return step(candidates: candidates, backwards: backwards)
    }

    /// Up or Down in the open list. Ignored while Control is held (there G
    /// moves) and while the switcher is closed.
    mutating func move(candidates: [TaskIdentity], backwards: Bool) -> Effect {
        guard isListing else { return .none }
        return step(candidates: candidates, backwards: backwards)
    }

    private mutating func step(candidates: [TaskIdentity], backwards: Bool) -> Effect {
        guard !candidates.isEmpty else {
            isOpen = true
            highlighted = nil
            return .highlight(nil)
        }
        let next: TaskIdentity
        if isOpen, let current = highlighted, let index = candidates.firstIndex(of: current) {
            let step = backwards ? candidates.count - 1 : 1
            next = candidates[(index + step) % candidates.count]
        } else {
            // Opening, or the highlighted session has gone: start over.
            next = backwards ? candidates[candidates.count - 1] : candidates[0]
        }
        isOpen = true
        highlighted = next
        return .highlight(next)
    }

    /// Control was let go.
    mutating func release() -> Effect {
        guard isOpen, isHolding else { return .none }
        let presses = pressesThisHold
        isHolding = false
        pressesThisHold = 0
        guard let highlighted else {
            // No session to choose: the empty island closes again.
            isOpen = false
            return .close
        }
        if presses >= 2 {
            isOpen = false
            self.highlighted = nil
            return .jump(highlighted)
        }
        return .list(highlighted)
    }

    /// Return in the open list.
    mutating func confirm() -> Effect {
        guard isListing else { return .none }
        defer { reset() }
        return highlighted.map(Effect.jump) ?? .close
    }

    mutating func cancel() -> Effect {
        guard isOpen else { return .none }
        reset()
        return .close
    }

    private mutating func reset() {
        isOpen = false
        highlighted = nil
        isHolding = false
        pressesThisHold = 0
    }
}

/// The sessions the switcher goes through, in the island's order.
enum SessionSwitcherCandidates {
    static func identities(tasks: [AgentTask], requests: [AgentActionRequest], now: Date = .now) -> [TaskIdentity] {
        TaskPresentationPolicy.ordered(tasks, pendingActionRequests: requests, now: now)
            .filter { $0.parentIdentity == nil }
            .map(\.identity)
    }
}

/// Registers Control-G for the lifetime of the app and drives the island.
///
/// Carbon hot keys reach a background app without Accessibility access. The
/// release of Control is seen by reading the modifier state the system
/// reports to every app (`NSEvent.modifierFlags`), sixty times a second,
/// only while the switcher is open; it too needs no permission.
@MainActor
public final class SessionSwitcherService {
    public static let shared = SessionSwitcherService()

    private static let signature: OSType = 0x4476_5377 // 'DvSw'
    /// Two quick presses and a release jump without the island opening at
    /// all, as Command-Tab does not show its switcher for a quick flick. A
    /// single tap opens the list as soon as Control is let go.
    static let revealDelay: TimeInterval = 0.15
    /// Open this long without a key, the switcher gives up and closes,
    /// whatever the modifier state says.
    static let idleLimit: TimeInterval = 10

    private let defaults: UserDefaults
    private var state = SessionSwitcherState()
    private var handlerRef: EventHandlerRef?
    private var hotKeyRefs: [SessionSwitcherKey: EventHotKeyRef] = [:]
    private var defaultsObserver: NSObjectProtocol?
    private var releaseWatch: Timer?
    private var revealWork: DispatchWorkItem?
    private var isRevealed = false
    private var isStarted = false
    private var lastKeyAt = Date.distantPast

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        SessionSwitcherPreferences.registerDefaults(in: defaults)
        installHandlerIfNeeded()
        synchronizeRegistration()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.synchronizeRegistration()
            }
        }
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
            self.defaultsObserver = nil
        }
        finish()
        unregister(SessionSwitcherKey.allCases)
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }

    // MARK: - Keys

    func handle(_ key: SessionSwitcherKey) {
        let coordinator = IslandCoordinator.shared
        // The Welcome tour owns the island while it runs.
        guard coordinator.tutorialDemo == nil else { return }
        lastKeyAt = .now
        switch key {
        case .next, .previous:
            let store = TaskStore.shared
            // The sessions the island shows, so the highlight always lands
            // on a row the panel has.
            let candidates = SessionSwitcherCandidates.identities(
                tasks: IslandSessionList.shown(store.tasks), requests: store.pendingActionRequests
            )
            let wasOpen = state.isOpen
            apply(state.press(candidates: candidates, backwards: key == .previous))
            if !wasOpen { beginWatchingForRelease() }
        case .up, .down:
            let store = TaskStore.shared
            // The sessions the island shows, so the highlight always lands
            // on a row the panel has.
            let candidates = SessionSwitcherCandidates.identities(
                tasks: IslandSessionList.shown(store.tasks), requests: store.pendingActionRequests
            )
            apply(state.move(candidates: candidates, backwards: key == .up))
        case .confirm:
            apply(state.confirm())
        case .cancel, .dismiss:
            apply(state.cancel())
        }
    }

    private func apply(_ effect: SessionSwitcherState.Effect) {
        let coordinator = IslandCoordinator.shared
        switch effect {
        case .none:
            return
        case .highlight(let target):
            if isRevealed {
                coordinator.revealExplicitly(target)
            } else if revealWork == nil {
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.state.isOpen else { return }
                        self.isRevealed = true
                        self.revealWork = nil
                        IslandCoordinator.shared.revealExplicitly(self.state.highlighted)
                    }
                }
                revealWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.revealDelay, execute: work)
            }
        case .list(let target):
            // Control is up after a single press: the list stays open and
            // the arrows, Return and Esc are the switcher's until it closes.
            revealWork?.cancel()
            revealWork = nil
            if !isRevealed {
                isRevealed = true
                coordinator.revealExplicitly(target)
            }
            register(SessionSwitcherKey.listKeys)
        case .jump(let target):
            let revealed = isRevealed
            finish()
            if revealed {
                // The island's own path, with its failure notice.
                coordinator.requestSessionJump(to: target)
            } else {
                jumpWithoutTheIsland(to: target)
            }
        case .close:
            let revealed = isRevealed
            finish()
            if revealed { coordinator.collapse() }
        }
    }

    /// Two quick presses and a release: go there without opening the island. Only when that
    /// cannot be done does the island open on the session, to say so.
    private func jumpWithoutTheIsland(to target: TaskIdentity) {
        let store = TaskStore.shared
        guard let task = store.tasks.first(where: { $0.identity == target }) else { return }
        CompletionReadMarks.shared.markRead(target)
        Task { @MainActor in
            let result = await store.navigateToTaskAwaitingHandoff(task)
            if result == .unavailable {
                IslandCoordinator.shared.revealExplicitly(target)
            }
        }
    }

    private func finish() {
        revealWork?.cancel()
        revealWork = nil
        isRevealed = false
        releaseWatch?.invalidate()
        releaseWatch = nil
        unregister([.previous, .cancel])
        unregister(SessionSwitcherKey.listKeys)
        if state.isOpen { _ = state.cancel() }
    }

    // MARK: - Release of Control

    private func beginWatchingForRelease() {
        register([.previous, .cancel])
        releaseWatch?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state.isOpen else { return }
                if self.state.isHolding,
                   !NSEvent.modifierFlags.contains(SessionSwitcherKey.modifierFlag) {
                    // Jumps, or leaves the list open for the plain keys.
                    self.apply(self.state.release())
                }
                // The list may stay open with Control up, so these two are
                // checked whether or not it is held.
                guard self.state.isOpen else { return }
                if self.isRevealed, IslandCoordinator.shared.mode == .collapsed {
                    // The island was closed some other way: the switcher with it.
                    self.apply(self.state.cancel())
                } else if Date.now.timeIntervalSince(self.lastKeyAt) > Self.idleLimit {
                    self.apply(self.state.cancel())
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        releaseWatch = timer
    }

    // MARK: - Registration

    private func synchronizeRegistration() {
        if SessionSwitcherPreferences.isEnabled(in: defaults) {
            register([.next])
        } else {
            finish()
            unregister(SessionSwitcherKey.allCases)
        }
    }

    private func register(_ keys: [SessionSwitcherKey]) {
        for key in keys where hotKeyRefs[key] == nil {
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: key.rawValue)
            let status = RegisterEventHotKey(
                key.carbonKeyCode, key.carbonModifiers, hotKeyID,
                GetApplicationEventTarget(), 0, &ref
            )
            if status == noErr, let ref { hotKeyRefs[key] = ref }
        }
    }

    private func unregister(_ keys: [SessionSwitcherKey]) {
        for key in keys {
            if let ref = hotKeyRefs.removeValue(forKey: key) { UnregisterEventHotKey(ref) }
        }
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
                )
                // Another service's keys pass through untouched.
                guard status == noErr,
                      hotKeyID.signature == SessionSwitcherService.signature,
                      let key = SessionSwitcherKey(rawValue: hotKeyID.id) else {
                    return OSStatus(eventNotHandledErr)
                }
                let service = Unmanaged<SessionSwitcherService>.fromOpaque(userData).takeUnretainedValue()
                MainActor.assumeIsolated { service.handle(key) }
                return noErr
            },
            1, &eventType, userData, &handlerRef
        )
    }
}
