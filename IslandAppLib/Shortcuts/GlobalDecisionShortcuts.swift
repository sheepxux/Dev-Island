import AppKit
import Carbon.HIToolbox
import Combine
import IslandCore

/// User switch for the decision keys. Defaults on: the whole point of the
/// island is that a blocked agent never makes you leave the app you are
/// working in.
public enum GlobalDecisionShortcutPreferences {
    public static let enabledKey = "island.shortcuts.globalDecisions"

    public static func registerDefaults(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [enabledKey: true])
    }

    public static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: enabledKey)
    }
}

/// The two decision keys, Vibe Island's: Control-Y allows, Control-N denies.
///
/// They are registered through Carbon `RegisterEventHotKey`, which delivers
/// the key press to this background app no matter which app is frontmost
/// and, unlike an `NSEvent` global monitor, needs no Accessibility
/// authorization.
///
/// Control-Y and Control-N are editing keys everywhere else (yank and next
/// line in a shell, in Emacs and in every macOS text field), so they are
/// Dev Island's only while a card that prints them is on screen
/// (`DecisionKeyClaims`). The rest of the time they are not registered at
/// all and reach the app in front as they always did.
public enum GlobalDecisionShortcut: UInt32, CaseIterable, Sendable {
    case allow = 1
    case deny = 2

    /// Control alone, expressed in Carbon modifier bits.
    static let carbonModifiers = UInt32(controlKey)

    var carbonKeyCode: UInt32 {
        switch self {
        case .allow: UInt32(kVK_ANSI_Y)
        case .deny: UInt32(kVK_ANSI_N)
        }
    }

    public var decision: AgentActionDecision {
        switch self {
        case .allow: .allow
        case .deny: .deny
        }
    }

    /// Glyph form printed on the buttons and used in Settings and Help copy.
    public var displayString: String {
        switch self {
        case .allow: "⌃Y"
        case .deny: "⌃N"
        }
    }
}

/// Which card's Allow and Deny buttons are on screen with their keys.
///
/// The panel's keyboard-primary card claims the keys while its two decision
/// buttons are showing and gives them up when they are not: the panel
/// closed, the card left, a reason is being written, the card is being held
/// because it only just arrived. `GlobalDecisionShortcutService` registers
/// Control-Y and Control-N for exactly as long as a claim stands, so a key
/// only ever decides what its button would.
@MainActor
final class DecisionKeyClaims {
    static let shared = DecisionKeyClaims()

    /// A key press handed to a card that answers through its own buttons
    /// (a Codex desktop approval; hook requests are answered by the store).
    struct Press: Equatable {
        var owner: IslandAttentionItem.ID
        var shortcut: GlobalDecisionShortcut
    }

    private(set) var owner: IslandAttentionItem.ID?
    /// Called after the owner changed, for whoever registers the keys.
    var onChange: (() -> Void)?
    let presses = PassthroughSubject<Press, Never>()

    init() {}

    func claim(_ id: IslandAttentionItem.ID) {
        guard owner != id else { return }
        owner = id
        onChange?()
    }

    /// Only the owner can give the keys up: when they pass from one card to
    /// the next, the old card's release may arrive after the new claim.
    func release(_ id: IslandAttentionItem.ID) {
        guard owner == id else { return }
        owner = nil
        onChange?()
    }

    /// Whatever claimed them, the keys go back (the service is stopping, or
    /// a press found the island closed).
    func releaseAll() {
        guard owner != nil else { return }
        owner = nil
        onChange?()
    }
}

/// What a shortcut press does given the current queue.
public enum GlobalDecisionShortcutAction: Equatable, Sendable {
    /// Hand the decision to the agent without opening the island.
    case respond(requestID: UUID, decision: AgentActionDecision)
    /// Open the island (highlighting the owning session when there is one)
    /// because the front request needs the user to read or type something.
    case revealIsland(TaskIdentity?)
}

/// Pure decision rule, kept separate from Carbon so it is unit-testable.
///
/// Only the oldest unresolved request owns the keys, the same request whose
/// buttons print them in the panel (`ActionRequestPresentationPolicy`).
/// A key may decide a plain permission request. It never approves a plan
/// or answers a question from another app: those show the island instead,
/// and are answered in the panel.
public enum GlobalDecisionShortcutPolicy {
    /// Whether the keys should be registered at all: the switch is on and a
    /// card is showing its decision buttons.
    static func registersKeys(isEnabled: Bool, owner: IslandAttentionItem.ID?) -> Bool {
        isEnabled && owner != nil
    }

    /// What a press is for, given whose buttons are on screen.
    enum Target: Equatable {
        /// The claim is out of date (the island is closed, or what claimed
        /// the keys has gone): the keys go back to the app in front.
        case stale
        /// The card on screen is real but is not what a key may decide
        /// right now. The press is dropped and the claim stands.
        case nothing
        /// A hook request, answered through the store.
        case request(UUID)
        /// A card that answers through its own buttons.
        case card(IslandAttentionItem.ID)
    }

    /// A press decides only the request at the front of the queue, and only
    /// while that same request's buttons are the ones on screen.
    static func target(
        owner: IslandAttentionItem.ID?,
        pendingRequestIDs: [UUID],
        codexApprovalIDs: Set<String>,
        islandIsExpanded: Bool,
        tourIsRunning: Bool
    ) -> Target {
        guard let owner, islandIsExpanded, !tourIsRunning else { return .stale }
        switch owner {
        case .action(let id):
            if pendingRequestIDs.first == id { return .request(id) }
            return pendingRequestIDs.contains(id) ? .nothing : .stale
        case .codexApproval(let id):
            return codexApprovalIDs.contains(id) ? .card(owner) : .stale
        case .nativeQuestion, .hermesApproval, .openClawApproval:
            return .stale
        }
    }

    /// How long after the front request left on its own a chord shows the
    /// island instead of deciding: the press was aimed at the request that
    /// is gone, not at the one that took its place.
    public static let unattendedDepartureGrace: TimeInterval = RequestShortcutHold.graceSeconds
    /// How long after a request arrives a chord shows the island instead of
    /// deciding: the press was already on its way when the request came.
    public static let arrivalGrace: TimeInterval = RequestArrivalHold.seconds

    public static func action(
        for shortcut: GlobalDecisionShortcut,
        in requests: [AgentActionRequest],
        frontLeftUnattendedAt: Date? = nil,
        now: Date = .now
    ) -> GlobalDecisionShortcutAction {
        guard let front = requests.first else {
            return .revealIsland(nil)
        }
        switch front.kind {
        case .permission:
            if let left = frontLeftUnattendedAt,
               abs(now.timeIntervalSince(left)) < unattendedDepartureGrace {
                return .revealIsland(front.taskIdentity)
            }
            if now.timeIntervalSince(front.createdAt) < arrivalGrace {
                return .revealIsland(front.taskIdentity)
            }
            return .respond(requestID: front.id, decision: shortcut.decision)
        case .question, .planReview:
            return .revealIsland(front.taskIdentity)
        }
    }
}

public extension Notification.Name {
    /// Posted on the main queue after a shortcut has successfully handed a
    /// decision to the agent, so the panel can show the same receipt it shows
    /// for an in-island click. `userInfo` carries
    /// `GlobalDecisionShortcutService.requestUserInfoKey` and
    /// `GlobalDecisionShortcutService.decisionUserInfoKey`.
    static let islandGlobalDecisionApplied = Notification.Name(
        "island.globalDecisionApplied"
    )
}

/// Registers the keys while a card claims them and routes presses to
/// `TaskStore`. Registration follows the Settings switch and the claim live.
@MainActor
public final class GlobalDecisionShortcutService {
    public static let shared = GlobalDecisionShortcutService()

    public static let requestUserInfoKey = "request"
    public static let decisionUserInfoKey = "decision"

    private static let signature: OSType = 0x4476_4973 // 'DvIs'

    private let defaults: UserDefaults
    private let claims: DecisionKeyClaims
    private var handlerRef: EventHandlerRef?
    private var hotKeyRefs: [GlobalDecisionShortcut: EventHotKeyRef] = [:]
    private var defaultsObserver: NSObjectProtocol?
    private var isStarted = false

    init(defaults: UserDefaults = .standard, claims: DecisionKeyClaims = .shared) {
        self.defaults = defaults
        self.claims = claims
    }

    /// Whether the keys are currently registered with the system.
    public var isRegistered: Bool { !hotKeyRefs.isEmpty }

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        GlobalDecisionShortcutPreferences.registerDefaults(in: defaults)
        installHandlerIfNeeded()
        claims.onChange = { [weak self] in self?.synchronizeRegistration() }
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
        claims.onChange = nil
        unregisterAll()
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }

    // MARK: - Registration

    private func synchronizeRegistration() {
        guard isStarted else { return }
        if GlobalDecisionShortcutPolicy.registersKeys(
            isEnabled: GlobalDecisionShortcutPreferences.isEnabled(in: defaults),
            owner: claims.owner
        ) {
            registerAll()
        } else {
            unregisterAll()
        }
    }

    private func registerAll() {
        for shortcut in GlobalDecisionShortcut.allCases where hotKeyRefs[shortcut] == nil {
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: shortcut.rawValue)
            let status = RegisterEventHotKey(
                shortcut.carbonKeyCode,
                GlobalDecisionShortcut.carbonModifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeyRefs[shortcut] = ref
            }
        }
    }

    private func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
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
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr,
                      hotKeyID.signature == GlobalDecisionShortcutService.signature,
                      let shortcut = GlobalDecisionShortcut(rawValue: hotKeyID.id) else {
                    return OSStatus(eventNotHandledErr)
                }
                let service = Unmanaged<GlobalDecisionShortcutService>
                    .fromOpaque(userData)
                    .takeUnretainedValue()
                MainActor.assumeIsolated {
                    service.handle(shortcut)
                }
                return noErr
            },
            1,
            &eventType,
            userData,
            &handlerRef
        )
    }

    // MARK: - Dispatch

    func handle(_ shortcut: GlobalDecisionShortcut) {
        let store = TaskStore.shared
        let coordinator = IslandCoordinator.shared
        switch GlobalDecisionShortcutPolicy.target(
            owner: claims.owner,
            pendingRequestIDs: store.pendingActionRequests.map(\.id),
            codexApprovalIDs: Set(store.codexQuestions.nativeApprovals.map(\.id)),
            islandIsExpanded: coordinator.mode == .expanded,
            tourIsRunning: coordinator.tutorialDemo != nil
        ) {
        case .stale:
            // Nothing on screen prints the keys any more. Give them back so
            // the next press reaches the app in front.
            claims.releaseAll()
        case .nothing:
            break
        case .card(let owner):
            claims.presses.send(.init(owner: owner, shortcut: shortcut))
        case .request:
            decideFrontRequest(with: shortcut, store: store)
        }
    }

    private func decideFrontRequest(with shortcut: GlobalDecisionShortcut, store: TaskStore) {
        switch GlobalDecisionShortcutPolicy.action(
            for: shortcut, in: store.pendingActionRequests,
            frontLeftUnattendedAt: store.frontActionRequestLeftUnattendedAt
        ) {
        case let .respond(requestID, decision):
            guard let request = store.pendingActionRequests.first(where: { $0.id == requestID }),
                  store.respond(to: requestID, decision: decision) else { return }
            NotificationCenter.default.post(
                name: .islandGlobalDecisionApplied,
                object: nil,
                userInfo: [
                    Self.requestUserInfoKey: request,
                    Self.decisionUserInfoKey: decision,
                ]
            )
        case .revealIsland:
            // The rule says "show the island, do not decide": the press came
            // too soon after the request arrived or took the front. The
            // island is already open on that request, so the press is
            // simply dropped; rearranging the panel would move the buttons
            // under a hand that is about to press again.
            break
        }
    }
}
