import Foundation
import Observation
import AppKit

/// Low-cardinality state for the user-opened local history surface. Error
/// details stay in private logs so Settings never renders database paths or
/// raw SQLite messages.
public enum StoredTaskHistoryStatus: Equatable, Sendable {
    case loading
    case available
    case unavailable
}

/// A successful polling request proves the API is reachable, but it cannot
/// prove that public webhook registration exists. Keep the two facts separate
/// so polling never upgrades a failed realtime lifecycle to `connected`.
enum ManusConnectionStatusPolicy {
    static func restoredStatus(pollingOnlyReason: String?) -> ConnectionStatus {
        if let pollingOnlyReason {
            return .degraded(reason: pollingOnlyReason)
        }
        return .connected
    }
}

/// A failed remote cleanup is recoverable only while the credential and the
/// manager that owns the persisted webhook ID are retained for another
/// explicit Disconnect attempt. The existing degraded state carries that
/// distinction without adding a second account-state model.
public enum ManusCredentialRemovalPolicy {
    public static let cleanupPendingReason =
        "Remote callback cleanup pending; retry disconnect"
}

/// Bounded outcome reported to the app-termination coordinator. Detailed
/// transport failures remain private; the caller only needs to know whether
/// a persisted remote callback still requires a later cleanup retry.
public enum TaskStoreShutdownResult: Equatable, Sendable {
    case completed
    case cleanupPending
}

/// Internal dependency boundary for deterministic Manus account-lifecycle
/// tests. Shipping construction always uses the live API client and the
/// device-only Keychain store.
struct TaskStoreManusDependencies: Sendable {
    let makeClient: @Sendable (String) -> any ManusServiceClientProtocol
    let saveAPIKey: @Sendable (String) throws -> Void
    let loadAPIKey: @Sendable () throws -> String?
    let deleteAPIKey: @Sendable () throws -> Void
    /// Test-only launch boundary for the interval after a Disconnect operation
    /// is registered but before its cleanup body begins.
    let awaitCredentialRemovalPermission: @Sendable () async -> Void
    /// Test-only suspension boundary for proving that immediate Quit owns an
    /// in-flight cold bootstrap. Shipping construction uses the no-op default.
    let awaitBootstrapPermission: @Sendable () async -> Void
    /// `nil` keeps inert tests away from the shipping preferences domain.
    /// Live construction shares the same ledger with every TunnelManager.
    let webhookPreferencesSuiteName: String?

    init(
        makeClient: @escaping @Sendable (String) -> any ManusServiceClientProtocol,
        saveAPIKey: @escaping @Sendable (String) throws -> Void,
        loadAPIKey: @escaping @Sendable () throws -> String?,
        deleteAPIKey: @escaping @Sendable () throws -> Void,
        awaitCredentialRemovalPermission: @escaping @Sendable () async -> Void = {},
        awaitBootstrapPermission: @escaping @Sendable () async -> Void = {},
        webhookPreferencesSuiteName: String? = nil
    ) {
        self.makeClient = makeClient
        self.saveAPIKey = saveAPIKey
        self.loadAPIKey = loadAPIKey
        self.deleteAPIKey = deleteAPIKey
        self.awaitCredentialRemovalPermission = awaitCredentialRemovalPermission
        self.awaitBootstrapPermission = awaitBootstrapPermission
        self.webhookPreferencesSuiteName = webhookPreferencesSuiteName
    }

    static let live = TaskStoreManusDependencies(
        makeClient: { ManusAPIClient(apiKey: $0) },
        saveAPIKey: { try KeychainStore.save($0) },
        loadAPIKey: { try KeychainStore.load() },
        deleteAPIKey: { try KeychainStore.delete() },
        webhookPreferencesSuiteName: "app.devisland.Island"
    )
}

@MainActor
@Observable
public final class TaskStore {
    /// A broken or hostile local Hook must not retain unbounded synchronous
    /// continuations or flood the island. Overflow fails neutral so the Agent
    /// immediately falls back to its native prompt.
    static let maximumPendingActionRequests = 32
    static let maximumPendingActionRequestsPerSession = 4

    public static let shared: TaskStore = {
        #if DEV_ISLAND_PERFORMANCE_QA
        let store = TaskStore(bootstrap: false)
        store.tasks = PerformanceFixture.makeTasks()
        store.connectionStatus = .connected
        store.apiKeyStatus = .notConfigured
        if let request = PerformanceFixture.makeActionRequest() {
            Task { @MainActor [weak store] in
                guard let store else { return }
                _ = await store.awaitActionResponse(for: request)
            }
        }
        return store
        #else
        if HermeticAppLaunchMode.isEnabledForCurrentProcess {
            // The repository-owned Production launch smoke renders the real
            // shipping surfaces from a frozen App snapshot, but must not read
            // Keychain/SQLite or create a listener/authorization file. The
            // exact argument + environment pair is validated centrally and
            // grants no capability; it only selects this inert store.
            return TaskStore(bootstrap: false)
        }
        return TaskStore()
        #endif
    }()

    // MARK: - Public state (observed by C's SwiftUI views)

    public private(set) var tasks: [AgentTask] = []
    /// When the request at the front of `pendingActionRequests` last left
    /// without the user answering it or handing it back (it expired, was
    /// answered in the Agent, or its session ended). The request behind it
    /// is now at the front, and a decision chord already on its way was not
    /// meant for it.
    @ObservationIgnored public private(set) var frontActionRequestLeftUnattendedAt: Date?

    /// User decisions currently blocking a local agent. The array preserves
    /// arrival order so the island can present a stable attention queue.
    public private(set) var pendingActionRequests: [AgentActionRequest] = [] {
        didSet {
            onCodexCompletionReminderContextChange?()
            stopHermesReconciliationForApprovals()
        }
    }
    /// Hook requests that left without the user's answer, oldest first: the
    /// panel shows each as a receipt with a way to its session (contract
    /// v7.2.86). In memory only, and never more than the queue could hold.
    public private(set) var lapsedActionRequests: [AgentActionRequestLapse] = []
    @ObservationIgnored private var lapseExpiryTask: Task<Void, Never>?
    public private(set) var connectionStatus: ConnectionStatus = .disconnected
    public private(set) var apiKeyStatus: APIKeyStatus = .notConfigured
    /// Read-only persisted snapshots. These records are deliberately separate
    /// from `tasks`: reopening history can never create notifications, reorder
    /// the island, or resurrect a stale Waiting state.
    public private(set) var storedTaskHistory: [AgentTask] = []
    public private(set) var storedTaskHistoryTotalCount = 0
    public private(set) var storedTaskHistoryStatus: StoredTaskHistoryStatus = .loading
    /// Content-free numbers for the current local day, refreshed on demand by
    /// the surfaces that show them. `nil` until the first successful refresh
    /// or while storage is unavailable.
    public private(set) var todayActivity: DailyActivitySummary?
    /// Day-bucketed Allow counter behind `todayActivity.approvalCount`.
    private let decisionCounter = DailyDecisionCounter()
    /// Health of the local-only HTTP listener shared by every CLI connector.
    /// This is separate from `connectionStatus`, which describes Manus.
    public private(set) var localHookServiceStatus: LocalHookServiceStatus = .stopped
    /// Whether each connected Agent's Hooks are actually delivering events,
    /// judged against the vendor's own on-disk activity. Refreshed on demand
    /// by the surfaces that show it; never polled.
    public private(set) var reportingHealth: LocalAgentReportingSnapshot?
    /// Passive local session discovery remains useful before Hooks are trusted.
    public private(set) var codexSessionMonitoringEnabled = true
    public private(set) var codexSessionMonitorStatus: CodexSessionMonitorStatus = .stopped
    /// Separate opt-in: monitoring alone does not retain assistant replies.
    public private(set) var codexCompletionRecapsEnabled = false
    public private(set) var codexCompletionRecaps: [TaskIdentity: CodexCompletionRecap] = [:]
    @ObservationIgnored private var codexRecapExpiryTask: Task<Void, Never>?
    private static let codexRecapsPreference = "island.codex.completionRecaps"
    /// Source-confirmed, current-turn progress. This content has no Codable,
    /// history, notification or diagnostics representation.
    public private(set) var codexTaskChecklistsEnabled = true
    public private(set) var codexTaskChecklists: [TaskIdentity: CodexTaskChecklist] = [:]
    /// The model and effort each observed Codex session's latest turn runs
    /// with, read from its own session log. In memory only, and empty
    /// whenever the log monitor is off.
    public var codexSessionModels: [TaskIdentity: AgentModelLabel] {
        Dictionary(codexSessionObservations.compactMap { observation in
            observation.model.map { (observation.task.identity, $0) }
        }, uniquingKeysWith: { _, last in last })
    }
    /// How fast each observed Codex session's current turn was written,
    /// measured from its own session log. In memory only, and empty
    /// whenever the log monitor is off.
    public var codexSessionOutputSpeeds: [TaskIdentity: AgentOutputSpeed] {
        Dictionary(codexSessionObservations.compactMap { observation in
            observation.outputSpeed.map { (observation.task.identity, $0) }
        }, uniquingKeysWith: { _, last in last })
    }
    @ObservationIgnored private var codexChecklistExpiryTask: Task<Void, Never>?
    @ObservationIgnored private var codexChecklistConfigurationRevision: UInt64 = 0
    @ObservationIgnored private var codexEarliestPlanCallAt: Date?
    internal var codexTaskChecklistConfiguration: CodexTaskChecklistConfiguration {
        CodexTaskChecklistConfiguration(revision: codexChecklistConfigurationRevision,
            isEnabled: codexTaskChecklistsEnabled, earliestPlanCallAt: codexEarliestPlanCallAt)
    }
    private static let codexChecklistsPreference = "island.codex.taskChecklists"
    /// Whether the session log reader keeps the step a running Codex turn is
    /// on (a command line with secrets masked, a file name, a tool name) for
    /// the island's live line. In memory only, like the checklist.
    public private(set) var codexToolActivityEnabled = true
    private static let codexToolActivityPreference = "island.codex.toolActivity"
    /// A prompt Hook can precede its rollout record. Keep only a bounded
    /// identity/time fence so the previous plan cannot reappear in that gap.
    private var codexChecklistHookBoundaries: [TaskIdentity: Date] = [:]
    private static let maximumChecklistHookBoundaries = 4_096

    /// Native Desktop questions have their own lifetime and memory-only drafts.
    /// Receiving an async question never changes a task's execution status.
    public let codexQuestions = CodexQuestionCoordinator()
    @ObservationIgnored private var codexDesktopQuestions: CodexDesktopQuestionService?
    /// Optional native decisions are separate from Hermes lifecycle consent.
    /// Commands and choices remain only in the coordinator's process memory.
    public let hermesApprovals = HermesNativeApprovalCoordinator()
    public var hermesNativeApprovalsEnabled: Bool { hermesApprovals.isEnabled }
    private static let hermesApprovalsPreference = "hermesNativeApprovalsEnabled"
    @ObservationIgnored private var hermesApprovalRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var hermesApprovalSuspension: Task<Void, Never>?
    private var hermesApprovalRefreshGeneration: UInt64 = 0
    @ObservationIgnored private var hermesPluginStorageMutationID: UUID?
    @ObservationIgnored private var hermesPluginStorageFinishWaiter: CheckedContinuation<Void, Never>?
    public let openClawApprovals = OpenClawApprovalCoordinator()
    public let openClawQuestionService = OpenClawQuestionService()
    public var openClawQuestions: CodexQuestionCoordinator { openClawQuestionService.questions }
    public var openClawNativeApprovalsEnabled: Bool { openClawApprovals.isEnabled }
    private static let openClawApprovalsPreference = "openClawNativeApprovalsEnabled"
    @ObservationIgnored private var openClawApprovalRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var openClawApprovalSuspension: Task<Void, Never>?
    private var openClawApprovalGeneration: UInt64 = 0
    @ObservationIgnored private var openClawPluginStorageMutationID: UUID?
    @ObservationIgnored private var openClawPluginStorageFinishWaiter: CheckedContinuation<Void, Never>?
    private var openClawHookPipelineGeneration: UInt64 = 0
    private var openClawConnectorPublication: UInt64 = 0
    @ObservationIgnored private var openClawStorageConfigURL = LocalAgentDescriptor.openClaw.configURL
    @ObservationIgnored private var openClawStorageVolumeInspector: ManagedPluginVolumeInspector = ManagedPluginStorageVolume.live
    @ObservationIgnored private var openClawActivityStorage: OpenClawStorageAdmission.Snapshot?
    @ObservationIgnored private var openClawStorageMonitor: Task<Void, Never>?
    @ObservationIgnored private var openClawStorageMonitorID: UUID?
    /// Arrival time of the last Hook event per source. Memory only.
    private var lastLocalHookEventAt: [String: Date] = [:]
    /// A reset also invalidates scans made before any receipt existed.
    private var localHookEvidenceGeneration: UInt64 = 0
    @ObservationIgnored let localHookBuildReceiptAuthority = LocalHookBuildReceiptAuthority()
    private var currentOpenClawPluginReceipt: LocalHookBuildReceiptAuthority.Permit?

    /// Task status-transition callback (contract v1.4.0, J1). B side assigns
    /// once at app startup and maps transitions to notifications.
    /// Fires on the main actor after `tasks` is already updated; one call per
    /// changed task; newly appeared tasks fire with `oldStatus == nil`;
    /// removals don't fire. Debug mutators fire too (Debug Sandbox testing).
    public var onTaskTransition: ((TaskTransition) -> Void)?

    /// Notification cleanup must also see silent task replacements and Hook
    /// decision changes, without depending on a mounted SwiftUI surface.
    @ObservationIgnored public var onCodexCompletionReminderContextChange: (() -> Void)?

    /// Content-free nudge after a validated live Codex log-change publication.
    /// Optional usage observation reuses the existing watcher, without polling.
    @ObservationIgnored public var onCodexUsageActivity: (() -> Void)?

    /// Native turn/read evidence stays in the coordinator. This separate gate
    /// prevents a newer Hook, pending decision, sleep or stopped monitor from
    /// emitting a reminder for an older completed projection.
    public func permitsCodexCompletionReminder(for identity: TaskIdentity, turnID: String? = nil,
                                              now: Date = .now) -> Bool {
        guard !shutdownRequested, !isSystemSleeping, codexSessionMonitoringEnabled,
              identity.source == "codex",
              let task = tasks.first(where: { $0.identity == identity }),
              task.parentIdentity == nil, task.status == .completed,
              !pendingActionRequests.contains(where: { $0.taskIdentity == identity && $0.expiresAt > now }),
              !codexQuestions.nativeApprovals.contains(where: { $0.taskIdentity == identity && $0.isCurrent })
        else { return false }
        if let turnID, let observed = codexSessionObservations.first(where: { $0.task.identity == identity })?.turnID,
           observed != turnID { return false }
        return !codexQuestions.entries.contains { entry in
            entry.group.hostID == "local" && entry.group.conversationID == identity.id
                && entry.availability != .turnEnded
                && (entry.availability == .unsupported
                    || !entry.group.questions.allSatisfy { entry.states[$0.id]?.isTerminal == true })
        }
    }

    // MARK: - Private internals

    private var connectors: [any AgentConnector] = []
    private var tunnelManager: (any ManusTunnelLifecycleProtocol)?
    private var pollingFallback: PollingFallback?
    private var sqliteStore: SQLiteStore?
    private var pollingOnlyReason: String?
    /// Invalidates delayed tunnel callbacks from a prior Manus configuration.
    /// Main-actor isolation makes this a cheap lifecycle token rather than a
    /// second synchronization primitive.
    private var manusServiceGeneration: UInt64 = 0
    /// Orders user-owned configure/disconnect operations across their network
    /// suspension points. The most recent operation is the only one allowed
    /// to persist a key or publish account state.
    private var manusConfigurationGeneration: UInt64 = 0
    /// Concurrent Disconnect requests share the complete removal transaction.
    /// Without this barrier, a second request could observe a detached manager
    /// and erase the credential while the first deletion is unresolved.
    private struct ManusCredentialRemovalOperation {
        let id: UUID
        let task: Task<Void, Error>
    }
    private var manusCredentialRemovalOperation: ManusCredentialRemovalOperation?
    /// App termination is a terminal, single-flight transaction. Retaining
    /// the completed task makes every later caller observe the exact same
    /// result without stopping a resource twice.
    private struct ShutdownOperation {
        let task: Task<TaskStoreShutdownResult, Never>
    }
    private var shutdownOperation: ShutdownOperation?
    /// Set before the first cleanup suspension so an already-running
    /// Disconnect can preserve its original tunnel failure for the shutdown
    /// barrier instead of converting it to an obsolete-generation cancel.
    private var shutdownRequested = false
    private let manusDependencies: TaskStoreManusDependencies
    /// Opens validated task/deep-link destinations through Launch Services.
    /// Fixed native-app recovery uses SourceAppResolver instead. Injectable
    /// only through inert DEBUG fixtures.
    private let openDestination: (URL) -> Bool
    private let taskNavigation: TaskNavigationDependencies
    private var activeTaskNavigation: TaskNavigationCancellation?
    /// Retired workers remain owned until their bounded subprocess cleanup
    /// finishes. Shutdown joins them even after another request took over.
    private var taskNavigationOperations: [UUID: Task<TaskNavigationResult, Never>] = [:]
    /// Actor hop used by manual local-listener recovery. Injectable only by an
    /// inert lifecycle fixture so shutdown ordering can be proven without
    /// binding a real port.
    private let restartLocalHookServer: @Sendable (LocalHookServer) async -> Void

    // Local agent pipeline (Claude Code, Codex, Cursor) — independent of the
    // Manus API key and of the tunnel/polling lifecycle: it runs for the
    // app's lifetime.
    private var localHookServer: LocalHookServer?
    /// Shared with the listener; tickets are internal metadata, never part of
    /// AgentActionRequest identity, hashing, JSON or persistence.
    let localActionAdmission = LocalHookActionAdmission()
    /// Both cold-bootstrap ownership and the actor hop that arms the local
    /// listener are retained so Quit can prove neither can outlive its barrier.
    private var bootstrapTask: Task<Void, Never>?
    private var localHookStartTask: Task<Void, Never>?
    private var localConnectors: [String: LocalAgentConnector] = [:]
    /// Pacing for activity-only local refreshes (see `LocalActivityPublishThrottle`).
    private var localActivityThrottle = LocalActivityPublishThrottle()
    private var localActivityFlushTasks: [String: Task<Void, Never>] = [:]
    /// Periodic check that live terminal sessions still have a terminal.
    private var terminalLivenessTask: Task<Void, Never>?
    /// Consecutive vacant verdicts per session; two are needed to end one.
    /// Findings in a row that a session's Agent is gone, and the session's
    /// last event when they began. An event in between starts them over.
    private struct LivenessStrikes {
        let count: Int
        let observedUpdatedAt: Date
    }
    /// What one sweep read for one quiet session.
    private struct LivenessReading: Sendable {
        let agentIsGone: Bool
        /// Set when the session's process was seen alive at an age no
        /// helper reaches, and so is now known to be its Agent.
        let established: AgentProcessIdentity?
    }
    private var vacantTerminalStrikes: [TaskIdentity: LivenessStrikes] = [:]
    private var hermesRecoveryTask: Task<Void, Never>?
    private var hermesSamplerWaitTask: Task<Void, Error>?
    private var hermesSamplerRunID: UUID?
    private var hermesRecoveryGeneration: UInt64 = 0
    private var hermesHookPipelineGeneration: UInt64 = 0
    private var hermesHookRevision: UInt64 = 0
    private var hermesHookSnapshot: [AgentTask] = []
    private var hermesRecoveredTasks: [AgentTask] = []
    private var hermesRecoveryRefresh = HermesRecoveryRefreshPolicy()
    private var hermesHookReconciliation = HermesHookReconciliationPolicy()
    private var hermesConnectorPublication: UInt64 = 0
    private var hermesRawReceiptCounter: UInt64 = 0
    private var hermesRawReceipts: [TaskIdentity: UInt64] = [:]
    private var hermesPendingReceipts: [TaskIdentity: Set<UUID>] = [:]
    private var hermesRecoveryNextDue: ContinuousClock.Instant?
    private var hermesLastReadStart: ContinuousClock.Instant?
    private var hermesDiscoveryPending = false
    private var hermesDiscoveryRevision: UInt64 = 0
    private let hermesRecoveryDependencies: HermesRecoveryRefreshDependencies
    private let permitsHermesRecovery: Bool
    private let permitsSessionMonitoring: Bool
    private var codexSessionMonitorTask: Task<Void, Never>?
    private var codexMonitorGeneration: UInt64 = 0
    /// Wakes the current monitor generation without a filesystem event, e.g.
    /// when a Codex Hook proves Codex exists on a Mac whose sessions root was
    /// missing at start-up.
    private var codexSessionMonitorNudge: (@Sendable () -> Void)?
    private var codexHookSnapshot: [AgentTask] = []
    private var codexSessionObservations: [CodexSessionObservation] = []
    private var codexContinuousRunningTurns: Set<CodexDesktopRunningTurn> = []
    private var codexContinuousRunningCandidates: [CodexDesktopRunningCandidate] = []
    private var codexRunningReferenceDate = Date.distantPast
    private var handlingCodexRunningProofChange = false
    private var pendingCodexRunningProofChange = false
    private var codexContinuityFileWatching = true
    private var codexRunningHookBoundaries: [TaskIdentity: Date] = [:]
    private struct CodexNeutralWithdrawal {
        let updatedAt: Date
        let turnID: String?
    }
    private var codexNeutralWithdrawalBoundaries: [TaskIdentity: CodexNeutralWithdrawal] = [:]
    private var codexSessionPublicationPending = false
    private var lastPersistedCodexRows: [CodexPersistedRow] = []
    private var codexSubagentParents = CodexSubagentRelationshipCache()
    private var cleanedCodexChildIdentities: Set<TaskIdentity> = []
    private var codexPersistenceRevision: UInt64 = 0
    private var codexPersistenceTail: Task<Bool, Never>?
    #if DEBUG
    private var beforeCodexHistoryWriteForTesting: (@MainActor (UInt64) async -> Void)?
    @ObservationIgnored private var beforeCodexSessionPublicationForTesting: (@MainActor () async -> Void)?
    #endif
    private var codexEndedSessions: [String: Date] = [:]
    private static let codexMonitoringPreference = "island.codex.sessionMonitoring"
    private var actionContinuations: [
        UUID: CheckedContinuation<AgentActionResponse?, Never>
    ] = [:]
    private var actionTimeoutTasks: [UUID: Task<Void, Never>] = [:]

    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var appTerminateObserver: NSObjectProtocol?
    private var appLaunchObserver: NSObjectProtocol?
    /// One pending "this app quit" check per app (`HostAppExitPolicy`).
    private var hostExitTasks: [String: Task<Void, Never>] = [:]
    /// A wake must never overtake the suspend launched by the preceding sleep
    /// notification. The task is retained until exactly one current wake has
    /// observed its completion; duplicate wakes remain idempotent.
    private struct ManusSleepSuspension {
        let id: UUID
        let task: Task<Void, Never>
    }
    private var manusSleepSuspension: ManusSleepSuspension?
    /// Supersedes wake recovery when a newer sleep/shutdown arrives while an
    /// async tunnel or polling operation is still in flight.
    private var systemPowerGeneration: UInt64 = 0
    private var isSystemSleeping = false

    // MARK: - Init

    /// `bootstrap: false` builds an inert store (previews / unit tests) that
    /// never touches SQLite, Keychain, or the local hook server.
    private init(
        bootstrap: Bool = true,
        manusDependencies: TaskStoreManusDependencies = .live,
        hermesRecoveryDependencies: HermesRecoveryRefreshDependencies? = nil,
        openDestination: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) },
        taskNavigation: TaskNavigationDependencies? = nil,
        restartLocalHookServer: @escaping @Sendable (LocalHookServer) async -> Void = {
            $0.restart()
        }
    ) {
        self.manusDependencies = manusDependencies
        self.hermesRecoveryDependencies = hermesRecoveryDependencies ?? .live
        self.permitsHermesRecovery = bootstrap || hermesRecoveryDependencies != nil
        self.openDestination = openDestination
        self.taskNavigation = taskNavigation ?? .live
        self.restartLocalHookServer = restartLocalHookServer
        self.permitsSessionMonitoring = bootstrap
        codexQuestions.onDesktopRunningProofChange = { [weak self] in
            self?.codexDesktopRunningProofChanged()
        }
        if bootstrap {
            hermesApprovals.setEnabled(UserDefaults.standard.bool(forKey: Self.hermesApprovalsPreference))
            openClawApprovals.setEnabled(UserDefaults.standard.bool(forKey: Self.openClawApprovalsPreference))
            codexSessionMonitoringEnabled = UserDefaults.standard.object(
                forKey: Self.codexMonitoringPreference
            ) as? Bool ?? true
            codexCompletionRecapsEnabled = UserDefaults.standard.bool(forKey: Self.codexRecapsPreference)
            codexTaskChecklistsEnabled = UserDefaults.standard.object(
                forKey: Self.codexChecklistsPreference
            ) as? Bool ?? true
            codexToolActivityEnabled = UserDefaults.standard.object(
                forKey: Self.codexToolActivityPreference
            ) as? Bool ?? true
            localHookServiceStatus = .starting
            bootstrapTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.bootstrap()
            }
        }
    }

    #if DEBUG
    /// Inert state container for SwiftUI previews and visual snapshot tests.
    /// It never opens SQLite, Keychain, ports, tunnels, or provider clients.
    public static func presentationFixture(
        tasks: [AgentTask] = [],
        storedTaskHistory: [AgentTask] = [],
        storedTaskHistoryStatus: StoredTaskHistoryStatus = .available
    ) -> TaskStore {
        let store = TaskStore(bootstrap: false)
        store.tasks = tasks
        store.storedTaskHistory = storedTaskHistory
        store.storedTaskHistoryTotalCount = storedTaskHistory.count
        store.storedTaskHistoryStatus = storedTaskHistoryStatus
        store.localHookServiceStatus = .listening
        return store
    }

    /// Starts only an explicitly injected recovery loop. Every other native
    /// service remains disabled, as in the ordinary presentation fixture.
    static func hermesRecoveryLifecycleFixture(
        dependencies: HermesRecoveryRefreshDependencies
    ) -> TaskStore {
        TaskStore(bootstrap: false, hermesRecoveryDependencies: dependencies)
    }

    static func hermesHookReconciliationFixture(dependencies: HermesRecoveryRefreshDependencies) -> TaskStore {
        let store = TaskStore(bootstrap: false, hermesRecoveryDependencies: dependencies)
        store.localHookServiceStatus = .listening
        store.localConnectors["hermes"] = LocalAgentConnector(descriptor: .hermes)
        return store
    }

    var hermesRawTasksForTesting: [AgentTask] { hermesHookSnapshot }
    var hermesOverlayCountForTesting: Int { hermesHookReconciliation.overlaidIdentities.count }
    var hermesHookCandidateCountForTesting: Int { hermesHookReconciliation.candidateCount }
    func hermesAttemptsForTesting(sessionID: String, turnID: String) -> Int {
        hermesHookReconciliation.attempts(for: TaskIdentity(source: "hermes", id: sessionID), turnID: turnID)
    }
    private var beforeHermesConnectorApplyForTesting: (@MainActor (LocalAgentEvent) async -> Void)?
    private var afterHermesConnectorApplyForTesting: (@MainActor (LocalAgentEvent) async -> Void)?
    func holdHermesConnectorForTesting(before: (@MainActor (LocalAgentEvent) async -> Void)? = nil,
                                      after: (@MainActor (LocalAgentEvent) async -> Void)? = nil) {
        beforeHermesConnectorApplyForTesting = before
        afterHermesConnectorApplyForTesting = after
    }

    static func openClawStorageFixture(configURL: URL,
        volumeInspector: @escaping ManagedPluginVolumeInspector = ManagedPluginStorageVolume.live) -> TaskStore {
        let store = TaskStore(bootstrap: false)
        store.localHookServiceStatus = .listening
        store.localConnectors["openclaw"] = LocalAgentConnector(descriptor: .openClaw)
        store.openClawStorageConfigURL = configURL
        store.openClawStorageVolumeInspector = volumeInspector
        return store
    }

    private var afterOpenClawConnectorApplyForTesting: (@MainActor () async -> Void)?
    func holdOpenClawConnectorForTesting(after: (@MainActor () async -> Void)? = nil) {
        afterOpenClawConnectorApplyForTesting = after
    }

    func startHermesRecoveryForTesting() { scheduleHermesDesktopRecovery() }

    var hasHermesRecoveryRefreshForTesting: Bool { hermesRecoveryRefresh.hasCandidates }

    var hasScheduledHermesRecoveryForTesting: Bool { hermesRecoveryTask != nil }

    /// Inert store with injected Manus boundaries for account-lifecycle tests.
    /// It never opens SQLite, Keychain, local ports, or real network clients.
    static func manusLifecycleFixture(
        dependencies: TaskStoreManusDependencies,
        tasks: [AgentTask] = []
    ) -> TaskStore {
        let store = TaskStore(
            bootstrap: false,
            manusDependencies: dependencies
        )
        store.tasks = tasks
        return store
    }

    /// Cold-start fixture whose injected bootstrap boundary prevents real
    /// SQLite, Keychain, listener, and network work until a test releases it.
    static func bootstrapLifecycleFixture(
        dependencies: TaskStoreManusDependencies
    ) -> TaskStore {
        TaskStore(bootstrap: true, manusDependencies: dependencies)
    }

    /// Inert listener-retry fixture. The injected operation replaces the
    /// actual actor restart so tests never bind a port.
    static func localHookLifecycleFixture(
        precedingLifecycle: Task<Void, Never>? = nil,
        restart: @escaping @Sendable (LocalHookServer) async -> Void
    ) -> TaskStore {
        let store = TaskStore(
            bootstrap: false,
            restartLocalHookServer: restart
        )
        store.localHookServer = LocalHookServer(port: 0)
        store.localHookStartTask = precedingLifecycle
        store.localHookServiceStatus = .listening
        return store
    }

    /// Inert power-lifecycle fixture. It owns no listener, storage, Keychain,
    /// API client, or network resource; the injected tunnel is a test actor.
    static func sleepWakeFixture(
        tunnel: any ManusTunnelLifecycleProtocol,
        dependencies: TaskStoreManusDependencies = .live,
        tasks: [AgentTask] = [],
        apiKeyStatus: APIKeyStatus = .notConfigured
    ) -> TaskStore {
        let store = TaskStore(
            bootstrap: false,
            manusDependencies: dependencies
        )
        store.tunnelManager = tunnel
        store.tasks = tasks
        store.connectionStatus = .connected
        store.apiKeyStatus = apiKeyStatus
        return store
    }

    /// Deterministic synchronization point for lifecycle tests. Becoming true
    /// means the complete synchronous shutdown prefix has already run and the
    /// shared async cleanup operation has been installed.
    var shutdownStartedForTesting: Bool {
        shutdownOperation != nil
    }

    var ownsRuntimeResourcesForTesting: Bool {
        localHookServer != nil ||
            tunnelManager != nil ||
            pollingFallback != nil ||
            sleepObserver != nil ||
            wakeObserver != nil ||
            !localConnectors.isEmpty
            || codexSessionMonitorTask != nil
            || hermesRecoveryTask != nil
            || hermesApprovalRefreshTask != nil
            || hermesPluginStorageMutationID != nil
            || openClawPluginStorageMutationID != nil
            || openClawStorageMonitor != nil
    }
    #endif

    // MARK: - Task mutation funnel

    /// Every `tasks` write goes through here so status transitions are
    /// detected exactly once, in one place (contract v1.4.0).
    private func setTasks(
        _ newTasks: [AgentTask],
        suppressingTransitionsFor identities: Set<TaskIdentity> = [],
        transitionBaselines: [AgentTask] = []
    ) {
        let visible = Set(tasks.map(\.identity))
        let transitions = TaskTransition.diff(old: tasks + transitionBaselines.filter { !visible.contains($0.identity) }, new: newTasks)
        tasks = newTasks
        dropLapsesOfVanishedSessions()
        refreshCodexCompletionRecaps()
        refreshCodexTaskChecklists()
        codexDesktopQuestions?.updateTasks(newTasks,
            continuityCandidates: codexContinuousRunningCandidates)
        onCodexCompletionReminderContextChange?()
        guard let onTaskTransition else { return }
        for transition in transitions {
            // Children have their own live status inside their family, but do
            // not emit another session notification or automatic expansion.
            // Real pending requests retain their separate attention queue.
            guard transition.task.parentIdentity == nil,
                  !identities.contains(transition.task.identity) else { continue }
            onTaskTransition(transition)
        }
    }

    // MARK: - Public API

    /// Validate key, persist to Keychain, then start all services.
    public func configureAPIKey(_ key: String) async throws {
        guard !shutdownRequested else { throw CancellationError() }
        // A Disconnect already owns the old credential until its provider
        // cleanup settles. Joining it before creating a new configuration
        // generation prevents a candidate key from overwriting the only key
        // that can still remove an old remote callback.
        if let removal = manusCredentialRemovalOperation {
            try await awaitManusCredentialRemoval(removal)
            guard !shutdownRequested else { throw CancellationError() }
        }

        manusConfigurationGeneration &+= 1
        let configurationGeneration = manusConfigurationGeneration
        let previousKeyStatus = apiKeyStatus
        let client = manusDependencies.makeClient(key)

        // Validate by fetching tasks
        do {
            _ = try await client.listTasks()
        } catch ManusError.unauthorized {
            guard configurationGeneration == manusConfigurationGeneration else {
                throw CancellationError()
            }
            apiKeyStatus = .invalid
            throw ManusError.unauthorized
        } catch ManusError.invalidURL {
            guard configurationGeneration == manusConfigurationGeneration else {
                throw CancellationError()
            }
            apiKeyStatus = .invalid
            throw ManusError.invalidURL
        } catch {
            guard configurationGeneration == manusConfigurationGeneration else {
                throw CancellationError()
            }
            throw error
        }

        guard configurationGeneration == manusConfigurationGeneration else {
            throw CancellationError()
        }

        // Replacing a configured key has the same delete-before-release
        // requirement as Disconnect. The old manager retains its credential in
        // memory and must confirm every persisted webhook deletion first.
        if let existingTunnel = tunnelManager {
            do {
                try await existingTunnel.stop()
            } catch {
                guard configurationGeneration == manusConfigurationGeneration else {
                    throw CancellationError()
                }
                pollingOnlyReason = ManusCredentialRemovalPolicy.cleanupPendingReason
                apiKeyStatus = previousKeyStatus
                connectionStatus = .degraded(
                    reason: ManusCredentialRemovalPolicy.cleanupPendingReason
                )
                IslandLogger.store.error(
                    "Remote callback cleanup failed — existing credential retained"
                )
                throw error
            }
        }
        guard configurationGeneration == manusConfigurationGeneration else {
            throw CancellationError()
        }

        // The old callback is now confirmed deleted. Retire every service that
        // belonged to the old credential before replacing it so a persistence
        // failure cannot leave a stopped manager, live poller, or stale cloud
        // snapshot represented as connected.
        let retiredServices = detachManusServices()
        setTasks(tasks.filter { $0.source != "manus" })
        connectionStatus = .disconnected
        // Publish the detached state before this suspension. Otherwise an
        // obsolete Configure could resume after a newer one and erase the
        // newer credential's snapshots/status before noticing its generation
        // had been superseded.
        await retiredServices.poller?.stop()

        guard configurationGeneration == manusConfigurationGeneration else {
            throw CancellationError()
        }

        // Persist
        do {
            try manusDependencies.saveAPIKey(key)
        } catch {
            // Read back the source of truth: an injected backend may fail
            // before or after changing its stored value. Services stay
            // detached, so Configure or Disconnect can recover deterministically.
            do {
                let persistedKey = try manusDependencies.loadAPIKey()
                apiKeyStatus = persistedKey == nil ? .notConfigured : .valid
            } catch {
                apiKeyStatus = previousKeyStatus
            }
            connectionStatus = .disconnected
            IslandLogger.store.error(
                "API key persistence failed after previous services were retired"
            )
            throw error
        }
        apiKeyStatus = .valid
        IslandLogger.store.info("Manus API key configured and validated")
        try await startServices(client: client)

        guard configurationGeneration == manusConfigurationGeneration else {
            throw CancellationError()
        }
        if apiKeyStatus == .invalid {
            throw ManusError.unauthorized
        }
    }

    public func clearAPIKey() async throws {
        guard !shutdownRequested else { throw CancellationError() }
        if let removal = manusCredentialRemovalOperation {
            try await awaitManusCredentialRemoval(removal)
            return
        }

        let id = UUID()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.manusDependencies.awaitCredentialRemovalPermission()
            guard !self.shutdownRequested else { throw CancellationError() }
            try await self.performClearAPIKey()
        }
        let removal = ManusCredentialRemovalOperation(id: id, task: task)
        manusCredentialRemovalOperation = removal
        try await awaitManusCredentialRemoval(removal)
    }

    private func awaitManusCredentialRemoval(
        _ removal: ManusCredentialRemovalOperation
    ) async throws {
        do {
            try await removal.task.value
            clearManusCredentialRemovalOperation(ifMatching: removal.id)
        } catch {
            clearManusCredentialRemovalOperation(ifMatching: removal.id)
            throw error
        }
    }

    private func performClearAPIKey() async throws {
        guard !shutdownRequested else { throw CancellationError() }
        manusConfigurationGeneration &+= 1
        let configurationGeneration = manusConfigurationGeneration
        let previousKeyStatus = apiKeyStatus

        // Detach callbacks first, then stop polling and delete the remote
        // callback while its credential is still available.
        let services = detachManusServices()
        // The provider transport is detached even if its remote callback
        // still needs cleanup. Remove only cloud-owned snapshots now; local
        // agent sessions remain live and must never inherit Manus lifecycle.
        setTasks(tasks.filter { $0.source != "manus" })
        connectionStatus = .disconnected

        do {
            await services.poller?.stop()
            try await services.tunnel?.stop()
        } catch {
            // Shutdown has already detached every resource and deliberately
            // invalidated this Disconnect generation. Preserve a real tunnel
            // cleanup failure so the shared shutdown operation can report
            // `cleanupPending`; the credential and persisted webhook ledger
            // remain untouched for recovery on the next launch.
            if shutdownRequested {
                throw error
            }
            guard configurationGeneration == manusConfigurationGeneration else {
                throw CancellationError()
            }
            if tunnelManager == nil {
                tunnelManager = services.tunnel
            }
            apiKeyStatus = previousKeyStatus
            connectionStatus = .degraded(
                reason: ManusCredentialRemovalPolicy.cleanupPendingReason
            )
            IslandLogger.store.error(
                "Remote callback cleanup failed — credential retained for retry"
            )
            throw error
        }

        // A newer Configure owns the Keychain now. Never let an older,
        // suspended Disconnect delete the newly validated credential.
        guard configurationGeneration == manusConfigurationGeneration else {
            throw CancellationError()
        }

        let deletionError: Error?
        do {
            try manusDependencies.deleteAPIKey()
            deletionError = nil
        } catch {
            deletionError = error
        }
        connectionStatus = .disconnected

        if let deletionError {
            // Network ownership is already detached, but the Keychain item
            // may remain. Keep the prior configured state visible so the UI
            // never claims the credential was removed and can offer Retry.
            apiKeyStatus = previousKeyStatus
            IslandLogger.store.error("API key removal failed after Manus disconnect")
            throw deletionError
        }

        apiKeyStatus = .notConfigured
        IslandLogger.store.info("API key cleared")
    }

    private func clearManusCredentialRemovalOperation(ifMatching id: UUID) {
        guard manusCredentialRemovalOperation?.id == id else { return }
        manusCredentialRemovalOperation = nil
    }

    /// Resolve a local-agent request from the island. Repeated clicks and
    /// decisions that arrive after timeout are harmless and return `false`.
    @discardableResult
    public func respond(
        to requestID: UUID,
        decision: AgentActionDecision
    ) -> Bool {
        guard let request = pendingActionRequests.first(where: { $0.id == requestID }) else {
            return false
        }
        let response: AgentActionResponse
        switch request.kind {
        case .permission:
            response = .permission(decision)
        case .planReview:
            guard let review = request.planReview else { return false }
            response = .planReview(decision, review)
        case .question:
            return false
        }
        return finishActionRequest(
            requestID,
            response: response,
            restoreSession: true
        )
    }

    /// Deny a permission request or reject a plan, and tell the Agent why.
    /// Questions have no denial; they are answered or returned instead.
    @discardableResult
    public func respond(
        to requestID: UUID,
        denyingWith reason: AgentDenialReason
    ) -> Bool {
        guard let request = pendingActionRequests.first(where: { $0.id == requestID }) else {
            return false
        }
        let response: AgentActionResponse
        switch request.kind {
        case .permission:
            response = .permissionDeniedWithReason(reason)
        case .planReview:
            guard let review = request.planReview else { return false }
            response = .planRejectedWithReason(review, reason)
        case .question:
            return false
        }
        return finishActionRequest(
            requestID,
            response: response,
            restoreSession: true
        )
    }

    /// Allow a permission request and accept the allow rule the Agent itself
    /// suggested for it. Only the request's own suggestion is accepted: a
    /// rule from anywhere else, or a request that carries none, is refused.
    @discardableResult
    public func respond(
        to requestID: UUID,
        acceptingSuggestedRule rule: AgentPermissionRule
    ) -> Bool {
        guard let request = pendingActionRequests.first(where: { $0.id == requestID }),
              request.kind == .permission,
              let suggested = request.suggestedAllowRule,
              suggested == rule else {
            return false
        }
        return finishActionRequest(
            requestID,
            response: .permissionAllowingRule(suggested),
            restoreSession: true
        )
    }

    /// Answer a structured question request. The store revalidates and
    /// canonicalizes selections against the queued request so a stale or
    /// malformed UI submission can never be sent to the agent.
    @discardableResult
    public func respond(
        to requestID: UUID,
        answers: [AgentQuestionAnswer]
    ) -> Bool {
        guard let request = pendingActionRequests.first(where: { $0.id == requestID }),
              request.kind == .question,
              let submission = validatedSubmission(for: request, answers: answers) else {
            return false
        }
        return finishActionRequest(
            requestID,
            response: .question(submission),
            restoreSession: true
        )
    }

    /// Return control immediately to the vendor's native prompt. This is the
    /// explicit escape hatch for question types Dev Island cannot or should
    /// not answer; the session remains waiting until the vendor reports a
    /// subsequent lifecycle event.
    @discardableResult
    public func deferActionRequestToAgent(_ requestID: UUID) -> Bool {
        finishActionRequest(requestID, response: nil, restoreSession: false, returnedByUser: true)
    }

    /// Graceful app shutdown. The synchronous prefix detaches every ingress
    /// path and resolves in-flight hooks before the first suspension. The
    /// retained task then joins older account/power transactions and every
    /// owned service stop, so AppKit can hold termination until cleanup has a
    /// definitive bounded result.
    public func shutdown() async -> TaskStoreShutdownResult {
        if let shutdownOperation {
            return await shutdownOperation.task.value
        }

        shutdownRequested = true
        // Waiting decision Hooks are told the app is coming back, and their
        // launchers ask again once it is listening (an update, a reopen).
        localActionAdmission.depart()
        cancelAllLocalActivityFlushes()
        stopTerminalLivenessSweep()
        invalidateCurrentOpenClawPluginActivity()
        cancelTaskNavigation()
        let navigationOperations = Array(taskNavigationOperations.values)
        onCodexCompletionReminderContextChange?()
        suspendHermesNativeApprovals()
        let hermesApprovalStop = hermesApprovalSuspension
        suspendOpenClawNativeApprovals()
        let openClawApprovalStop = openClawApprovalSuspension
        let openClawStorageStop = openClawStorageMonitor
        codexDesktopQuestions?.stop()
        codexDesktopQuestions = nil
        codexQuestions.setDesktopRunningScope([])
        codexContinuousRunningTurns = []
        codexContinuousRunningCandidates = []
        codexRunningHookBoundaries = [:]
        codexNeutralWithdrawalBoundaries = [:]
        cancelAllActionRequests()
        manusConfigurationGeneration &+= 1
        systemPowerGeneration &+= 1
        let credentialRemoval = manusCredentialRemovalOperation
        let sleepSuspension = manusSleepSuspension
        manusSleepSuspension = nil
        let manusServices = detachManusServices()

        let server = localHookServer
        let serverStart = localHookStartTask
        let bootstrap = bootstrapTask
        let sessionMonitor = codexSessionMonitorTask
        let codexPersistence = codexPersistenceTail
        let hermesRecovery = hermesRecoveryTask
        hermesRecoveryGeneration &+= 1
        hermesRecoveryTask = nil
        hermesRecovery?.cancel()
        hermesSamplerWaitTask?.cancel()
        hermesSamplerWaitTask = nil
        hermesSamplerRunID = nil
        hermesHookReconciliation.invalidate()
        hermesRawReceipts.removeAll()
        hermesPendingReceipts.removeAll()
        hermesDiscoveryPending = false
        hermesRecoveryNextDue = nil
        hermesHookSnapshot = []
        hermesRecoveredTasks = []
        hermesRecoveryRefresh.reset()
        codexMonitorGeneration &+= 1
        codexSessionMonitorTask = nil
        codexSessionMonitorNudge = nil
        sessionMonitor?.cancel()
        codexSessionMonitorStatus = .stopped
        codexSessionObservations = []
        clearCodexCompletionRecaps()
        clearCodexTaskChecklists()
        codexChecklistHookBoundaries = [:]
        codexSessionPublicationPending = false
        lastPersistedCodexRows = []
        codexHookSnapshot = []
        codexEndedSessions = [:]
        localHookServer = nil
        localHookStartTask = nil
        bootstrapTask = nil
        localConnectors = [:]
        localHookServiceStatus = .stopped
        bootstrap?.cancel()

        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
            self.sleepObserver = nil
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        for observer in [appTerminateObserver, appLaunchObserver].compactMap({ $0 }) {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        appTerminateObserver = nil
        appLaunchObserver = nil
        for task in hostExitTasks.values { task.cancel() }
        hostExitTasks = [:]

        let task = Task<TaskStoreShutdownResult, Never> {
            var cleanupPending = false
            for operation in navigationOperations { _ = await operation.value }

            // A Disconnect that detached the manager before Quit still owns
            // the only in-memory cleanup transaction. Join it before stopping
            // resources captured directly by shutdown. Cancellation here is
            // the expected consequence of the generation advanced above; a
            // concrete error means remote callback cleanup did not complete.
            if let credentialRemoval {
                do {
                    try await credentialRemoval.task.value
                } catch is CancellationError {
                    // Tunnel cleanup completed, but shutdown prevented the
                    // obsolete Disconnect from deleting the credential.
                } catch {
                    cleanupPending = true
                }
            }

            // A tunnel must never be stopped while its pre-sleep suspension
            // is still mutating the same process/session state.
            await sleepSuspension?.task.value
            await manusServices.poller?.stop()
            do {
                try await manusServices.tunnel?.stop()
            } catch {
                cleanupPending = true
            }
            // If the actor hop that starts the local listener had not run yet,
            // stopping first would let it bind after the termination barrier.
            // Let that hop settle, then stop the concrete server it armed.
            await serverStart?.value
            await server?.stop()
            await sessionMonitor?.value
            _ = await codexPersistence?.value
            await hermesRecovery?.value
            await hermesApprovalStop?.value
            await openClawApprovalStop?.value
            await openClawStorageStop?.value
            // Bootstrap may be suspended in storage or provider I/O. Terminal
            // guards after each await prevent it from publishing state or
            // creating resources, while this join proves it has actually left.
            await bootstrap?.value
            // A file commit started by Settings outlives its row. Give it the
            // existing AppKit graceful-shutdown window before replying. The
            // hard timeout/forced exit still relies on its durable journal.
            await self.awaitHermesPluginStorageMutation()
            await self.awaitOpenClawPluginStorageMutation()

            return cleanupPending ? .cleanupPending : .completed
        }
        shutdownOperation = ShutdownOperation(task: task)
        return await task.value
    }

    /// Re-arm the local Agent listener immediately, cancelling any current
    /// retry backoff. Safe to call repeatedly from Settings.
    public func retryLocalHookService() {
        guard !shutdownRequested, let server = localHookServer else { return }
        invalidateCurrentOpenClawPluginActivity()
        let precedingLifecycle = localHookStartTask
        localHookStartTask = Task { @MainActor [weak self] in
            await precedingLifecycle?.value
            guard let self,
                  !self.shutdownRequested,
                  self.localHookServer === server else { return }
            self.lastLocalHookEventAt.removeAll()
            self.invalidateLocalHookReportingHealth()
            await self.restartLocalHookServer(server)
            self.scheduleHermesDesktopRecovery()
        }
    }

    /// Refresh the bounded, read-only local history page. The page is capped
    /// for predictable Settings performance while totalCount tells the user
    /// when older rows exist beyond the current view.
    @discardableResult
    public func refreshStoredTaskHistory() async -> Bool {
        guard let store = sqliteStore else {
            storedTaskHistoryStatus = .unavailable
            return false
        }
        storedTaskHistoryStatus = .loading
        do {
            let page = try await store.loadTaskHistory(limit: 200)
            storedTaskHistory = page.tasks
            storedTaskHistoryTotalCount = page.totalCount
            storedTaskHistoryStatus = .available
            return true
        } catch {
            storedTaskHistoryStatus = .unavailable
            IslandLogger.storage.error("Couldn't load stored history")
            return false
        }
    }

    /// Delete persisted task/progress rows without disturbing the current
    /// in-memory sessions. Returns false when storage is unavailable or the
    /// transaction fails, allowing Settings to present a recoverable error.
    @discardableResult
    public func clearStoredTaskHistory() async -> Bool {
        lastPersistedCodexRows = []
        cleanedCodexChildIdentities = []
        guard let store = sqliteStore else {
            IslandLogger.storage.error("Couldn't clear history: storage unavailable")
            return false
        }
        let write = enqueueCodexHistoryWrite { _ in
            do {
                try await store.clearStoredHistory()
                return true
            } catch {
                IslandLogger.storage.error("Couldn't clear stored history")
                return false
            }
        }
        let succeeded = await write.task.value
        if write.revision == codexPersistenceRevision { codexPersistenceTail = nil }
        if succeeded {
            storedTaskHistory = []
            storedTaskHistoryTotalCount = 0
            storedTaskHistoryStatus = .available
            decisionCounter.reset()
            todayActivity = nil
            return true
        }
        return false
    }

    /// Recompute today's session count and active time from persisted rows
    /// and pair them with the local approval counter. Cheap enough to call
    /// whenever a surface that shows the summary appears; never polled.
    @discardableResult
    public func refreshTodayActivity(now: Date = .now) async -> Bool {
        guard let store = sqliteStore else {
            todayActivity = nil
            return false
        }
        let window = DailyActivitySummary.dayWindow(containing: now)
        do {
            let aggregate = try await store.dailyActivity(
                dayStart: window.start,
                dayEnd: window.end
            )
            todayActivity = DailyActivitySummary(
                dayStart: window.start,
                sessionCount: aggregate.sessionCount,
                activeSeconds: aggregate.activeSeconds,
                approvalCount: decisionCounter.approvalCount(at: now)
            )
            return true
        } catch {
            IslandLogger.storage.error("Couldn't summarize today's activity")
            return false
        }
    }

    /// Compare each connected Agent's on-disk activity with the Hook events
    /// the island received. Config reads and directory enumeration run on a
    /// background task; only low-cardinality states return to the main actor.
    @discardableResult
    public func refreshReportingHealth(
        now: Date = .now,
        probe: LocalAgentActivityProbe = LocalAgentActivityProbe()
    ) async -> LocalAgentReportingSnapshot {
        refreshHermesNativeApprovals()
        refreshOpenClawNativeApprovals()
        return await refreshReportingHealth { [weak self] lastEvents, liveSources in
            // The enclosing pass captured the authority revision before this
            // sample; a retirement anywhere across these hops rejects commit.
            let currentOpenClawActivity = await self?.hasReceivedCurrentOpenClawPluginActivity == true
            return await Task.detached(priority: .utility) {
                let hooks = LocalAgentHookDiagnostics.snapshot(
                    descriptors: LocalAgentRegistry.all,
                    configURLsBySource: [:],
                    hookEventSources: Set(lastEvents.keys),
                    hasReceivedCurrentOpenClawPluginActivity: currentOpenClawActivity
                )
                var activity: [String: LocalAgentActivityProbe.Activity] = [:]
                for agent in hooks.agents where agent.state == .connected || agent.state == .configured {
                    activity[agent.source] = probe.activity(for: agent.source)
                }
                return LocalAgentReportingSnapshot.derive(
                    hooks: hooks,
                    activity: activity,
                    lastHookEventAt: lastEvents,
                    liveSources: liveSources,
                    now: now
                )
            }.value
        }
    }

    /// A delayed read cannot restore connection evidence cleared by a reset,
    /// nor overwrite a newer Hook observation. The internal closure keeps
    /// lifecycle regressions hermetic without changing the public probe API.
    @discardableResult
    internal func refreshReportingHealth(
        using inspect: @Sendable ([String: Date], Set<String>) async -> LocalAgentReportingSnapshot
    ) async -> LocalAgentReportingSnapshot {
        let lastEvents = lastLocalHookEventAt
        let liveSources = liveHookReportingSources
        let generation = localHookEvidenceGeneration
        let buildReceiptRevision = localHookBuildReceiptAuthority.revision
        let snapshot = await inspect(lastEvents, liveSources)
        guard !shutdownRequested,
              generation == localHookEvidenceGeneration,
              buildReceiptRevision == localHookBuildReceiptAuthority.revision,
              liveSources == liveHookReportingSources else { return snapshot }
        reportingHealth = snapshot
        return snapshot
    }

    /// Sources that delivered at least one Hook event in the current listener
    /// cycle and since their last configuration change. It is
    /// generic activity evidence. OpenClaw build confirmation is separate;
    /// compatible old handlers also contribute here. Desktop recovery and
    /// historical rows do not add receipts.
    public var localHookEventSources: Set<String> {
        Set(lastLocalHookEventAt.keys)
    }

    /// Historical activity from the current managed implementation path in
    /// this listener/configuration scope, not continued process liveness or
    /// proof that every old handler unloaded. Recheck synchronously so a
    /// listener revocation takes effect before its MainActor status callback.
    public var hasReceivedCurrentOpenClawPluginActivity: Bool {
        !shutdownRequested && !isSystemSleeping && openClawPluginStorageMutationID == nil
            && currentOpenClawPluginReceipt?.hasReceivedCurrentActivity == true
    }

    /// Content-free revision for rejecting asynchronous configuration scans
    /// from an earlier scope, including Boolean false/true/false ABA changes.
    public var openClawPluginActivityRevision: UInt64 {
        localHookBuildReceiptAuthority.revision
    }

    /// A completed noncurrent-installation scan may revoke only the scope it
    /// inspected. Compare and revoke under the same lock as listener changes.
    @discardableResult
    public func invalidateOpenClawPluginActivity(ifRevision expected: UInt64) -> Bool {
        guard !shutdownRequested,
              localHookBuildReceiptAuthority.advanceActivation(ifRevision: expected) else { return false }
        currentOpenClawPluginReceipt = nil
        invalidateLocalHookReportingHealth()
        return true
    }

    private func invalidateCurrentOpenClawPluginActivity() {
        openClawQuestionService.stop()
        localHookBuildReceiptAuthority.advanceActivation()
        currentOpenClawPluginReceipt = nil
        invalidateOpenClawStorageScope()
    }

    private func invalidateOpenClawStorageScope() {
        openClawHookPipelineGeneration &+= 1
        openClawConnectorPublication = 0
        openClawActivityStorage?.revoke()
        openClawActivityStorage = nil
        openClawStorageMonitor?.cancel()
    }

    private func withdrawOpenClawStorageAuthority() {
        invalidateCurrentOpenClawPluginActivity()
        lastLocalHookEventAt.removeValue(forKey: "openclaw")
        invalidateLocalHookReportingHealth()
        suspendOpenClawNativeApprovals()
        if localConnectors["openclaw"] != nil {
            localConnectors["openclaw"] = LocalAgentConnector(descriptor: .openClaw)
        }
        let withdrawn = Set(tasks.filter { $0.source == "openclaw" }.map(\.identity))
        for identity in withdrawn { cancelActionRequests(for: identity) }
        setTasks(tasks.filter { $0.source != "openclaw" }, suppressingTransitionsFor: withdrawn)
    }

    /// File and volume reads stay off MainActor. Failed reads revoke the
    /// snapshot's in-memory permit before the publication hop returns here.
    /// One loop is shared by every session and stops on sleep or source reset.
    private func monitorOpenClawStorage(_ snapshot: OpenClawStorageAdmission.Snapshot) {
        let preceding = openClawStorageMonitor
        preceding?.cancel()
        let id = UUID(), generation = openClawHookPipelineGeneration
        openClawStorageMonitorID = id
        openClawStorageMonitor = Task { @MainActor [weak self] in
            await preceding?.value
            defer {
                if self?.openClawStorageMonitorID == id {
                    self?.openClawStorageMonitor = nil
                    self?.openClawStorageMonitorID = nil
                }
            }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, !self.shutdownRequested, !self.isSystemSleeping,
                      self.openClawPluginStorageMutationID == nil,
                      self.openClawHookPipelineGeneration == generation,
                      self.openClawActivityStorage === snapshot else { return }
                let valid = await Task.detached(priority: .utility) {
                    do { try snapshot.validate(); return true } catch { return false }
                }.value
                guard !Task.isCancelled, !self.shutdownRequested,
                      self.openClawHookPipelineGeneration == generation,
                      self.openClawActivityStorage === snapshot else { return }
                if !valid { self.withdrawOpenClawStorageAuthority(); return }
            }
        }
    }

    /// Explicit presentation refreshes can check immediately instead of
    /// waiting for the bounded idle monitoring interval.
    public func revalidateOpenClawPluginActivity() async {
        guard let snapshot = openClawActivityStorage, !shutdownRequested,
              !isSystemSleeping, openClawPluginStorageMutationID == nil else { return }
        let generation = openClawHookPipelineGeneration
        let valid = await Task.detached(priority: .utility) {
            do { try snapshot.validate(); return true } catch { return false }
        }.value
        guard !shutdownRequested, openClawHookPipelineGeneration == generation,
              openClawActivityStorage === snapshot else { return }
        if !valid { withdrawOpenClawStorageAuthority() }
    }

    /// Explicit install/update/disconnect operations invalidate evidence from
    /// a previously loaded handler. Settings calls this after a successful edit.
    public func resetLocalHookActivationEvidence(for source: String? = nil) {
        if source == nil || source == "openclaw" { withdrawOpenClawStorageAuthority() }
        invalidateLocalHookReportingHealth()
        if let source {
            lastLocalHookEventAt.removeValue(forKey: source)
        } else {
            lastLocalHookEventAt.removeAll()
        }
        if source == nil || source == "hermes" {
            suspendHermesNativeApprovals()
            invalidateHermesSampler()
            scheduleHermesDesktopRecovery()
            refreshHermesNativeApprovals()
        }
        if source == nil || source == "openclaw" {
            refreshOpenClawNativeApprovals()
        }
    }

    /// The caller has already prepared a storage transaction without writes.
    /// Retire old runtime projections and decision permits before committing it.
    /// This lease changes no preference and is independent of a Settings row.
    public func beginHermesPluginStorageMutation() async -> UUID? {
        guard hermesPluginStorageMutationID == nil, !shutdownRequested,
              !isSystemSleeping, !Task.isCancelled else { return nil }
        let id = UUID()
        hermesPluginStorageMutationID = id
        resetLocalHookActivationEvidence(for: "hermes")
        // An actor publication already in flight still owns the old connector.
        // Replacing it prevents that publication from restoring withdrawn rows.
        if localConnectors["hermes"] != nil {
            localConnectors["hermes"] = LocalAgentConnector(descriptor: .hermes)
        }
        hermesConnectorPublication = 0
        hermesHookRevision &+= 1
        hermesHookSnapshot = []
        hermesRawReceipts = [:]
        hermesPendingReceipts = [:]
        publishHermesTasks()
        await hermesApprovalSuspension?.value
        guard hermesPluginStorageMutationID == id, !shutdownRequested,
              !isSystemSleeping, !Task.isCancelled else {
            finishHermesPluginStorageMutation(id)
            return nil
        }
        return id
    }

    /// A successful move and a rollback both invalidate the old loaded source.
    /// New discovery may recover native work; it never proves a plugin reload.
    public func finishHermesPluginStorageMutation(_ id: UUID) {
        guard hermesPluginStorageMutationID == id else { return }
        hermesPluginStorageMutationID = nil
        let waiter = hermesPluginStorageFinishWaiter
        hermesPluginStorageFinishWaiter = nil
        if !shutdownRequested { resetLocalHookActivationEvidence(for: "hermes") }
        waiter?.resume()
    }

    private func awaitHermesPluginStorageMutation() async {
        guard hermesPluginStorageMutationID != nil else { return }
        await withCheckedContinuation { hermesPluginStorageFinishWaiter = $0 }
    }

    /// Suspend the OpenClaw source before any file retirement. Replacing its
    /// connector and advancing the pipeline rejects actor work already in flight.
    public func beginOpenClawPluginStorageMutation() async -> UUID? {
        guard openClawPluginStorageMutationID == nil, !shutdownRequested,
              !isSystemSleeping, !Task.isCancelled else { return nil }
        let id = UUID()
        openClawPluginStorageMutationID = id
        resetLocalHookActivationEvidence(for: "openclaw")
        await openClawApprovalSuspension?.value
        guard openClawPluginStorageMutationID == id, !shutdownRequested,
              !isSystemSleeping, !Task.isCancelled else {
            finishOpenClawPluginStorageMutation(id)
            return nil
        }
        return id
    }

    public func finishOpenClawPluginStorageMutation(_ id: UUID) {
        guard openClawPluginStorageMutationID == id else { return }
        openClawPluginStorageMutationID = nil
        let waiter = openClawPluginStorageFinishWaiter
        openClawPluginStorageFinishWaiter = nil
        if !shutdownRequested { resetLocalHookActivationEvidence(for: "openclaw") }
        waiter?.resume()
    }

    private func awaitOpenClawPluginStorageMutation() async {
        guard openClawPluginStorageMutationID != nil else { return }
        await withCheckedContinuation { openClawPluginStorageFinishWaiter = $0 }
    }

    /// Passive Codex visibility and Hermes Desktop recovery are not proof
    /// that either Hook channel reports.
    internal var liveHookReportingSources: Set<String> {
        var sources = Set(tasks.filter { $0.source != "codex" && $0.source != "hermes" }.map(\.source))
        if !codexHookSnapshot.isEmpty { sources.insert("codex") }
        if !hermesHookSnapshot.isEmpty { sources.insert("hermes") }
        return sources
    }

    /// Fold one Allow into the visible summary without a storage round trip.
    private func recordApprovalForToday(now: Date = .now) {
        let count = decisionCounter.recordApproval(at: now)
        guard let current = todayActivity,
              current.dayStart == DailyActivitySummary.dayWindow(containing: now).start else {
            return
        }
        todayActivity = DailyActivitySummary(
            dayStart: current.dayStart,
            sessionCount: current.sessionCount,
            activeSeconds: current.activeSeconds,
            approvalCount: count
        )
    }

    /// Resolve one task without assuming session IDs are globally unique.
    public func task(with identity: TaskIdentity) -> AgentTask? {
        tasks.first(where: { $0.identity == identity })
    }

    public func openTask(_ task: AgentTask) {
        cancelTaskNavigation()
        guard !shutdownRequested, !isSystemSleeping, !Task.isCancelled else { return }
        _ = openTaskFallback(task)
    }

    private func openTaskFallback(_ task: AgentTask) -> TaskNavigationResult {
        guard let url = TaskDestinationPolicy.destination(for: task) else {
            IslandLogger.store.warning("Rejected unsafe task destination")
            return .unavailable
        }
        return openDestination(url) ? .fallbackOpened : .unavailable
    }

    public func openTaskInBrowser(source: String, id: String) {
        guard let task = task(with: TaskIdentity(source: source, id: id)) else { return }
        openTask(task)
    }

    /// Compatibility entry point for the v1.4 contract. It refuses an
    /// ambiguous cross-agent ID instead of opening an arbitrary task.
    public func openTaskInBrowser(id: String) {
        guard let task = uniquelyMatchingTask(id: id) else { return }
        openTask(task)
    }

    /// Synchronous compatibility handoff (contract v1.4.0, J2).
    /// Managed terminal Hooks prefer the actual host that emitted the event.
    /// This path only activates immediately; it never queues tmux work.
    /// Product views use `navigateToTaskAwaitingHandoff` for tmux selection.
    /// When the resolved host app has a reviewed deep link for this source
    /// (Codex Desktop threads, Claude Desktop Code sessions, Cursor
    /// workspaces), the link opens the exact session. OpenClaw's reviewed
    /// default local profile opens its exact Control UI conversation instead.
    /// Launch Services brings the app forward as part of that (v7.1.0).
    /// Without live context, falls
    /// back to the source app / running terminal, then to `openTaskInBrowser`
    /// (local task → Finder, Manus → browser). Returns true when a running
    /// host app was asked to activate, so the caller can leave activation
    /// with it (v7.0.0).
    @discardableResult
    public func jumpToTask(_ task: AgentTask) -> Bool {
        // Retain the legacy Bool's app-handoff meaning for existing callers.
        // New presentation code needs the separate fallback/failure outcome.
        navigateToTask(task) == .handoffRequested
    }

    public func navigateToTask(_ task: AgentTask) -> TaskNavigationResult {
        cancelTaskNavigation()
        guard !shutdownRequested, !isSystemSleeping, !Task.isCancelled else { return .cancelled }
        if permitsSessionMonitoring,
           let link = OpenClawSessionURLPolicy.defaultProfileURL(for: task),
           openDestination(link) {
            IslandLogger.store.debug("Opened OpenClaw Control UI session")
            return .handoffRequested
        }
        if let link = taskNavigation.sessionDeepLink(task),
           openDestination(link) {
            IslandLogger.store.debug(
                "Opened session deep link for \(task.source, privacy: .public) session"
            )
            return .handoffRequested
        }
        if taskNavigation.activateHost(task) {
            IslandLogger.store.debug(
                "Activated host app for \(task.source, privacy: .public) session"
            )
            return .handoffRequested
        }
        return openTaskFallback(task)
    }

    /// Await the complete local navigation before releasing the presentation.
    /// A newer request, a cancelled caller, sleep or shutdown retires it without
    /// activating another app or opening a fallback directory afterward.
    public func navigateToTaskAwaitingHandoff(_ task: AgentTask) async -> TaskNavigationResult {
        guard !shutdownRequested, !isSystemSleeping, !Task.isCancelled else { return .cancelled }
        cancelTaskNavigation()
        let cancellation = TaskNavigationCancellation()
        activeTaskNavigation = cancellation
        let operation = Task { @MainActor in
            await performTaskNavigation(task, cancellation: cancellation)
        }
        taskNavigationOperations[cancellation.id] = operation
        defer {
            taskNavigationOperations[cancellation.id] = nil
            if activeTaskNavigation === cancellation { activeTaskNavigation = nil }
        }
        return await withTaskCancellationHandler {
            await operation.value
        } onCancel: {
            cancellation.cancel()
        }
    }

    private func cancelTaskNavigation() {
        activeTaskNavigation?.cancel()
        activeTaskNavigation = nil
    }

    private func isCurrentTaskNavigation(_ cancellation: TaskNavigationCancellation) -> Bool {
        activeTaskNavigation === cancellation && !cancellation.isCancelled
            && !Task.isCancelled && !shutdownRequested && !isSystemSleeping
    }

    private func performTaskNavigation(
        _ task: AgentTask,
        cancellation: TaskNavigationCancellation
    ) async -> TaskNavigationResult {
        guard isCurrentTaskNavigation(cancellation) else { return .cancelled }
        if permitsSessionMonitoring,
           let link = OpenClawSessionURLPolicy.defaultProfileURL(for: task) {
            guard isCurrentTaskNavigation(cancellation) else { return .cancelled }
            if openDestination(link) { return .handoffRequested }
        }
        if permitsSessionMonitoring, task.source == "hermes", task.jumpContext == nil,
           task.parentIdentity == nil,
           let link = await HermesDesktopNavigationPolicy.deepLink(sessionID: task.id) {
            guard isCurrentTaskNavigation(cancellation) else { return .cancelled }
            if openDestination(link) { return .handoffRequested }
        }
        guard isCurrentTaskNavigation(cancellation) else { return .cancelled }
        let link = taskNavigation.sessionDeepLink(task)
        guard isCurrentTaskNavigation(cancellation) else { return .cancelled }
        if let link, openDestination(link) { return .handoffRequested }
        guard isCurrentTaskNavigation(cancellation) else { return .cancelled }
        let activated = await taskNavigation.activateHostAwaitingHandoff(task, cancellation)
        guard isCurrentTaskNavigation(cancellation) else { return .cancelled }
        if activated { return .handoffRequested }
        let fallback = TaskDestinationPolicy.destination(for: task)
        guard isCurrentTaskNavigation(cancellation) else { return .cancelled }
        guard let fallback else { return .unavailable }
        return openDestination(fallback) ? .fallbackOpened : .unavailable
    }

    public func jumpToTask(source: String, id: String) {
        guard let task = task(with: TaskIdentity(source: source, id: id)) else { return }
        jumpToTask(task)
    }

    /// The managed official Desktop route supplies an explicit local/default
    /// owner. A failed preflight retains the existing native-app recovery.
    @discardableResult
    public func openHermesApproval(sessionID: String) async -> Bool {
        guard permitsSessionMonitoring, LocalAgentEvent.validSessionId(sessionID) != nil else { return false }
        if let link = await HermesDesktopNavigationPolicy.deepLink(sessionID: sessionID) {
            guard !Task.isCancelled, !shutdownRequested, !isSystemSleeping else { return false }
            if openDestination(link) { return true }
        }
        guard !Task.isCancelled, !shutdownRequested, !isSystemSleeping else { return false }
        return await SourceAppResolver.openNativeApp(for: "hermes")
    }

    public func setHermesNativeApprovalsEnabled(_ enabled: Bool) {
        guard !shutdownRequested, enabled != hermesApprovals.isEnabled else { return }
        suspendHermesNativeApprovals()
        hermesApprovals.setEnabled(enabled)
        if permitsSessionMonitoring {
            UserDefaults.standard.set(enabled, forKey: Self.hermesApprovalsPreference)
        }
        if enabled { refreshHermesNativeApprovals() }
    }

    public func respondToHermesApproval(entryID: String, revision: String,
                                       choice: HermesNativeApprovalChoice) async {
        guard !shutdownRequested, !isSystemSleeping, hermesApprovals.isEnabled,
              hermesPluginStorageMutationID == nil,
              let before = hermesApprovals.entries.first(where: { $0.id == entryID }),
              before.revision == revision, before.state == .pending else { return }
        await hermesApprovals.respond(entryID: entryID, revision: revision, choice: choice)
        if choice == .once, let after = hermesApprovals.entries.first(where: { $0.id == entryID }),
           after.revision == revision, after.state == .confirmed(.once) {
            recordApprovalForToday()
        }
    }

    /// Triggered by native Hook activity, launch/wake, opening the island or
    /// an explicit check. No periodic scan, history read, or new session.
    public func refreshHermesNativeApprovals(waitingFor sessionID: String? = nil) {
        guard permitsSessionMonitoring, hermesApprovals.isEnabled,
              hermesPluginStorageMutationID == nil,
              !shutdownRequested, !isSystemSleeping else { return }
        let preceding = hermesApprovalRefreshTask
        let suspension = hermesApprovalSuspension
        let knownIDs = Set(hermesApprovals.entries.map(\.id))
        preceding?.cancel()
        hermesApprovalRefreshGeneration &+= 1
        let generation = hermesApprovalRefreshGeneration
        hermesApprovalRefreshTask = Task { @MainActor [weak self] in
            await preceding?.value
            await suspension?.value
            guard let self, !Task.isCancelled, !self.shutdownRequested,
                  self.hermesPluginStorageMutationID == nil,
                  !self.isSystemSleeping, self.hermesApprovals.isEnabled,
                  self.hermesApprovalRefreshGeneration == generation else { return }
            await HermesApprovalRefreshPolicy.run(afterWaitingHook: sessionID != nil,
                refresh: {
                    await self.hermesApprovals.refresh()
                    self.stopHermesReconciliationForApprovals()
                },
                canContinue: {
                    !self.shutdownRequested && !self.isSystemSleeping
                        && self.hermesPluginStorageMutationID == nil
                        && self.hermesApprovals.isEnabled
                        && self.hermesApprovalRefreshGeneration == generation
                }, needsFollowup: {
                    guard let sessionID, self.hermesApprovals.connectionState == .ready,
                          self.hermesHookSnapshot.contains(where: { $0.id == sessionID && $0.status == .waiting })
                    else { return false }
                    return !HermesApprovalRefreshPolicy.containsNewRequest(
                        for: sessionID, excluding: knownIDs, entries: self.hermesApprovals.entries)
                })
            if self.hermesApprovalRefreshGeneration == generation {
                self.hermesApprovalRefreshTask = nil
            }
        }
    }

    private func suspendHermesNativeApprovals() {
        let preceding = hermesApprovalSuspension
        let refresh = hermesApprovalRefreshTask
        let stop = hermesApprovals.beginStopAndWait()
        hermesApprovalRefreshGeneration &+= 1
        refresh?.cancel()
        hermesApprovalRefreshTask = nil
        hermesApprovalSuspension = Task {
            await preceding?.value
            await refresh?.value
            await stop.value
        }
    }

    public func setOpenClawNativeApprovalsEnabled(_ enabled: Bool) {
        guard !shutdownRequested, enabled != openClawApprovals.isEnabled else { return }
        suspendOpenClawNativeApprovals()
        openClawApprovals.setEnabled(enabled)
        if permitsSessionMonitoring {
            UserDefaults.standard.set(enabled, forKey: Self.openClawApprovalsPreference)
        }
        if enabled { refreshOpenClawNativeApprovals() }
    }

    public func refreshOpenClawNativeApprovals() {
        if permitsSessionMonitoring, openClawPluginStorageMutationID == nil,
           !shutdownRequested, !isSystemSleeping {
            openClawQuestionService.start()
        }
        guard permitsSessionMonitoring, openClawApprovals.isEnabled,
              openClawPluginStorageMutationID == nil,
              !shutdownRequested, !isSystemSleeping else { return }
        let previous = openClawApprovalRefreshTask, suspension = openClawApprovalSuspension
        previous?.cancel(); openClawApprovalGeneration &+= 1
        let generation = openClawApprovalGeneration
        openClawApprovalRefreshTask = Task { @MainActor [weak self] in
            await previous?.value
            await suspension?.value
            guard let self, !Task.isCancelled, !self.shutdownRequested, !self.isSystemSleeping,
                  self.openClawPluginStorageMutationID == nil,
                  self.openClawApprovals.isEnabled, self.openClawApprovalGeneration == generation else { return }
            await self.openClawApprovals.refresh()
            if self.openClawApprovalGeneration == generation { self.openClawApprovalRefreshTask = nil }
        }
    }

    private func suspendOpenClawNativeApprovals() {
        let previous = openClawApprovalSuspension, refresh = openClawApprovalRefreshTask
        let stop = openClawApprovals.beginStopAndWait()
        openClawApprovalGeneration &+= 1
        refresh?.cancel(); openClawApprovalRefreshTask = nil
        openClawApprovalSuspension = Task {
            await previous?.value
            await refresh?.value
            await stop.value
        }
    }

    public func respondToOpenClawApproval(entryID: String, revision: String,
                                         choice: OpenClawApprovalChoice) async {
        guard !shutdownRequested, !isSystemSleeping, openClawApprovals.isEnabled,
              openClawPluginStorageMutationID == nil,
              let before = openClawApprovals.entries.first(where: { $0.id == entryID }),
              before.revision == revision, before.state == .pending else { return }
        await openClawApprovals.respond(entryID: entryID, revision: revision, choice: choice)
        if choice == .once, let after = openClawApprovals.entries.first(where: { $0.id == entryID }),
           after.revision == revision, after.state == .confirmed(.once) { recordApprovalForToday() }
    }

    @discardableResult
    public func openOpenClawApproval(sessionKey: String?) async -> Bool {
        guard permitsSessionMonitoring else { return false }
        if let sessionKey, let url = OpenClawSessionURLPolicy.defaultProfileURL(sessionKey: sessionKey),
           openDestination(url) { return true }
        if let url = OpenClawSessionURLPolicy.defaultControlUIURL(), openDestination(url) { return true }
        return await SourceAppResolver.openNativeApp(for: "openclaw")
    }

    /// Native questions are local Desktop-only; never derive this URL from
    /// question text, a supplied URL, or a terminal fallback.
    @discardableResult
    public func openCodexQuestion(conversationID: String) -> Bool {
        guard UUID(uuidString: conversationID) != nil,
              let url = URL(string: "codex://threads/\(conversationID)") else { return false }
        return openDestination(url)
    }

    /// Compatibility entry point for the v1.4 contract. New UI code should
    /// pass the task (or source + id) so cross-agent collisions are impossible.
    public func jumpToTask(id: String) {
        guard let task = uniquelyMatchingTask(id: id) else { return }
        jumpToTask(task)
    }

    public func stopTask(id: String) async throws {
        // Only Manus tasks can be stopped remotely; local sessions
        // (Claude Code) are driven by their own CLI.
        guard tasks.contains(where: { $0.source == "manus" && $0.id == id }),
              let connector = connectors.first else { return }
        try await connector.stop(taskId: id)
        // Optimistically update status
        setTasks(tasks.map { t in
            guard t.source == "manus", t.id == id else { return t }
            var updated = t
            updated.status = .completed
            updated.updatedAt = Date.now
            return updated
        })
    }

    private func uniquelyMatchingTask(id: String) -> AgentTask? {
        let matches = tasks.filter { $0.id == id }
        guard matches.count == 1 else {
            if matches.count > 1 {
                IslandLogger.store.error("Ambiguous bare task id; caller must include source")
            }
            return nil
        }
        return matches[0]
    }

    // MARK: - Internal (called by TunnelManager / PollingFallback)

    internal func ingestWebhookEvent(_ event: WebhookPayload) async {
        setTasks(StateReconciler.apply(event: event, to: tasks))
        if let store = sqliteStore {
            do {
                try await store.insertOrReplace(tasks: tasks.filter { $0.source == "manus" })
            } catch {
                IslandLogger.storage.error("Couldn't persist Manus webhook update")
            }
        }
        IslandLogger.store.debug(
            "Ingested Manus event: \(event.event.rawValue, privacy: .public)"
        )
    }

    internal func applyPollingSnapshot(_ incoming: [AgentTask]) async {
        // Polling only covers Manus — scope the reconcile so local agent
        // sessions (claude-code) survive the snapshot merge.
        setTasks(StateReconciler.reconcile(local: tasks, incoming: incoming, source: "manus"))
        let snapshot = tasks.filter { $0.source == "manus" }
        guard let store = sqliteStore else { return }
        do {
            try await store.insertOrReplace(tasks: snapshot)
        } catch {
            IslandLogger.storage.error("Couldn't persist Manus snapshot")
        }
    }

    /// Replace all tasks of one local source with a fresh snapshot from its
    /// connector (event-sourced, so the connector state is authoritative).
    internal func applyLocalSnapshot(source: String, _ snapshot: [AgentTask]) async {
        guard source != "hermes" || hermesPluginStorageMutationID == nil else { return }
        guard source != "openclaw" || openClawPluginStorageMutationID == nil else { return }
        if source == "codex" {
            if codexSessionMonitorStatus == .notFound { codexSessionMonitorNudge?() }
            let previous = Dictionary(codexHookSnapshot.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            codexHookSnapshot = StateReconciler.normalizedSnapshot(snapshot, source: source).map { incoming in
                // Another session's Hook can carry the connector's old copy
                // of a row whose approval was already resolved in the UI.
                var selected = previous[incoming.id].map {
                    $0.updatedAt > incoming.updatedAt ? $0 : incoming
                } ?? incoming
                let known = tasks.first { $0.identity == incoming.identity }
                    ?? codexSessionObservations.first { $0.task.identity == incoming.identity }?.task
                selected.parentIdentity = codexSubagentParents.parent(for: incoming.identity)
                    ?? known.flatMap(CodexSessionReconciler.parentIdentity(of:))
                    ?? previous[incoming.id].flatMap(CodexSessionReconciler.parentIdentity(of:))
                    ?? CodexSessionReconciler.parentIdentity(of: incoming)
                return selected
            }
            for hook in codexHookSnapshot where hook.status == .completed || hook.status == .failed {
                Self.rememberCodexBoundary(hook.updatedAt, for: hook.identity, in: &codexRunningHookBoundaries)
            }
            await publishCodexSessions()
            codexSessionMonitorNudge?()
            return
        }
        var normalized = StateReconciler.normalizedSnapshot(snapshot, source: source)
        if LocalAgentRegistry.descriptor(for: source)?.decodeActionRequest != nil {
            // Another session's Hook can carry a row older than the island's
            // decision. Preserve that newer row in both the UI and history;
            // snapshot membership still removes sessions that have ended.
            normalized = StateReconciler.reconcileKeepingAnnotations(
                local: tasks.filter { $0.source == source }, incoming: normalized
            )
        }
        if source == "hermes" {
            let hidden = hermesHookReconciliation.overlaidIdentities
            hermesHookReconciliation.clearRows()
            hermesHookRevision &+= 1
            hermesHookSnapshot = normalized
            let received = Set(normalized.map(\.id))
            hermesRecoveredTasks.removeAll { received.contains($0.id) }
            hermesRecoveryRefresh.retire(received)
            if !hermesRecoveryRefresh.hasCandidates { hermesRecoveryNextDue = nil }
            publishHermesTasks(silentlyRestoring: hidden)
            wakeHermesSampler()
        } else {
            setTasks(tasks.filter { $0.source != source } + normalized)
        }
        guard let store = sqliteStore else { return }
        do {
            try await store.insertOrReplace(tasks: normalized)
        } catch {
            IslandLogger.storage.error("Couldn't persist local Agent snapshot")
        }
    }

    public func setCodexTaskChecklistsEnabled(_ enabled: Bool) {
        setCodexTaskChecklistsEnabled(enabled, now: .now)
    }

    /// Off drops every shown Codex step at once; the reader stops keeping
    /// them on its next pass, which this nudges.
    public func setCodexToolActivityEnabled(_ enabled: Bool) {
        guard !shutdownRequested, enabled != codexToolActivityEnabled else { return }
        codexToolActivityEnabled = enabled
        if permitsSessionMonitoring {
            UserDefaults.standard.set(enabled, forKey: Self.codexToolActivityPreference)
        }
        if !enabled { clearCodexToolActivity() }
        guard permitsSessionMonitoring, codexSessionMonitoringEnabled else { return }
        codexSessionMonitorNudge?()
    }

    internal func setCodexTaskChecklistsEnabled(_ enabled: Bool, now: Date) {
        guard !shutdownRequested, enabled != codexTaskChecklistsEnabled else { return }
        codexTaskChecklistsEnabled = enabled
        codexChecklistConfigurationRevision &+= 1
        if enabled { codexEarliestPlanCallAt = now }
        if permitsSessionMonitoring {
            UserDefaults.standard.set(enabled, forKey: Self.codexChecklistsPreference)
        }
        clearCodexTaskChecklists()
        guard permitsSessionMonitoring, codexSessionMonitoringEnabled else { return }
        // Keep the reader's explicit start, recap eligibility and once-only
        // transfer state. The next pass applies only the content preference.
        codexSessionMonitorNudge?()
    }

    /// A step an allowed decision carried onto a Hook-owned row is only a
    /// copy of the call the session log shows in flight. Once the log no
    /// longer shows that very call (it finished, another step replaced it,
    /// the observation was dropped, or the log is no longer read), the copy
    /// goes, so it can never outlive the reader it came from.
    private func dropUnbackedCodexSteps() {
        guard codexHookSnapshot.contains(where: { $0.currentActivity != nil }) else { return }
        let inFlight = Dictionary(codexSessionObservations.compactMap { observation in
            observation.task.currentActivity.map { (observation.task.identity, $0) }
        }, uniquingKeysWith: { _, last in last })
        codexHookSnapshot = codexHookSnapshot.map { row in
            guard let step = row.currentActivity, inFlight[row.identity] != step else { return row }
            var cleared = row
            cleared.currentActivity = nil
            return cleared
        }
    }

    /// Drops every shown Codex step now, without waiting for the reader:
    /// from the log's observations, from rows a decision restored, and from
    /// the published rows.
    private func clearCodexToolActivity() {
        guard codexSessionObservations.contains(where: { $0.task.currentActivity != nil })
                || codexHookSnapshot.contains(where: { $0.currentActivity != nil })
                || tasks.contains(where: { $0.source == "codex" && $0.currentActivity != nil })
        else { return }
        codexSessionObservations = codexSessionObservations.map { observation in
            var cleared = observation
            cleared.task.currentActivity = nil
            return cleared
        }
        codexHookSnapshot = codexHookSnapshot.map { task in
            var cleared = task
            cleared.currentActivity = nil
            return cleared
        }
        let stripped = tasks.map { task -> AgentTask in
            guard task.source == "codex", task.currentActivity != nil else { return task }
            var cleared = task
            cleared.currentActivity = nil
            return cleared
        }
        tasks = stripped
        setTasks(tasks.filter { $0.source != "codex" } + mergedCodexSessions(),
                 suppressingTransitionsFor: Set(tasks.filter { $0.source == "codex" }.map(\.identity)))
    }

    private func clearCodexTaskChecklists() {
        codexChecklistExpiryTask?.cancel()
        codexChecklistExpiryTask = nil
        codexTaskChecklists = [:]
    }

    internal func refreshCodexTaskChecklists(now: Date = .now) {
        guard codexTaskChecklistsEnabled, codexSessionMonitoringEnabled, !shutdownRequested else {
            clearCodexTaskChecklists()
            return
        }
        let currentTasks = Dictionary(tasks.map { ($0.identity, $0) }, uniquingKeysWith: { _, last in last })
        let turns = Dictionary(codexSessionObservations.map { ($0.task.identity, $0.turnID) },
                               uniquingKeysWith: { _, last in last })
        codexTaskChecklists = codexTaskChecklists.filter { identity, checklist in
            checklistFollowsLatestHook(checklist) && (currentTasks[identity].map {
                checklist.isCurrent(for: $0, turnID: turns[identity] ?? nil, now: now)
            } ?? false)
        }
        codexChecklistExpiryTask?.cancel()
        codexChecklistExpiryTask = nil
        let deadline = codexTaskChecklists.keys.compactMap { identity -> Date? in
            guard let task = currentTasks[identity] else { return nil }
            let retention = task.status == .completed ? CodexTaskChecklist.completionRetention : 30 * 60
            return task.updatedAt.addingTimeInterval(retention)
        }.min()
        guard let deadline else { return }
        codexChecklistExpiryTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSince(now)))) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.refreshCodexTaskChecklists()
        }
    }

    private func checklistFollowsLatestHook(_ checklist: CodexTaskChecklist) -> Bool {
        if let boundary = codexChecklistHookBoundaries[checklist.taskIdentity] {
            return checklist.updatedAt >= boundary
        }
        // At capacity, existing bound sessions continue; unseen identities
        // cannot bypass a start Hook which we no longer have room to retain.
        return codexChecklistHookBoundaries.count < Self.maximumChecklistHookBoundaries
    }

    /// Enables only future, root-turn final text. Never changes vendor access,
    /// Hook trust, monitoring preference, history or notification content.
    public func setCodexCompletionRecapsEnabled(_ enabled: Bool) {
        guard !shutdownRequested, enabled != codexCompletionRecapsEnabled else { return }
        codexCompletionRecapsEnabled = enabled
        if permitsSessionMonitoring {
            UserDefaults.standard.set(enabled, forKey: Self.codexRecapsPreference)
        }
        clearCodexCompletionRecaps()
        guard codexSessionMonitoringEnabled else { return }
        codexMonitorGeneration &+= 1
        let preceding = codexSessionMonitorTask
        preceding?.cancel()
        guard permitsSessionMonitoring else { return }
        // A fresh parser fences data and async delivery from the old choice.
        scheduleCodexSessionMonitor(after: preceding, generation: codexMonitorGeneration)
    }

    private func clearCodexCompletionRecaps() {
        codexRecapExpiryTask?.cancel()
        codexRecapExpiryTask = nil
        codexCompletionRecaps = [:]
    }

    internal func refreshCodexCompletionRecaps(now: Date = .now) {
        guard codexCompletionRecapsEnabled, codexSessionMonitoringEnabled, !shutdownRequested else {
            clearCodexCompletionRecaps()
            return
        }
        let currentTasks = Dictionary(tasks.map { ($0.identity, $0) }, uniquingKeysWith: { _, last in last })
        codexCompletionRecaps = codexCompletionRecaps.filter { identity, recap in
            currentTasks[identity].map { recap.isCurrent(for: $0, now: now) } ?? false
        }
        if codexCompletionRecaps.count > 64 {
            let keep = Set(codexCompletionRecaps.values.sorted { $0.completedAt > $1.completedAt }
                .prefix(64).map(\.taskIdentity))
            codexCompletionRecaps = codexCompletionRecaps.filter { keep.contains($0.key) }
        }
        codexRecapExpiryTask?.cancel()
        codexRecapExpiryTask = nil
        guard let deadline = codexCompletionRecaps.values.map(\.expiresAt).min() else { return }
        // One content-free deadline; expiry never triggers a file read/scan.
        codexRecapExpiryTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSince(now)))) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.refreshCodexCompletionRecaps()
        }
    }

    private func codexRunningTurn(_ observation: CodexSessionObservation) -> CodexDesktopRunningTurn? {
        guard observation.task.parentIdentity == nil, let turnID = observation.turnID else { return nil }
        let turn = CodexDesktopRunningTurn(taskIdentity: observation.task.identity, turnID: turnID)
        return turn.isValid ? turn : nil
    }

    private func isOverageCodexRunning(_ observation: CodexSessionObservation, now: Date) -> Bool {
        observation.task.status == .running
            && now.timeIntervalSince(observation.task.updatedAt) > CodexSessionMonitorSchedule.runningRetention
    }

    private func permitsCodexRunningContinuity(_ turn: CodexDesktopRunningTurn) -> Bool {
        codexSessionMonitoringEnabled && codexContinuityFileWatching && !isSystemSleeping && !shutdownRequested
            && codexQuestions.isDesktopRunningTurnCurrent(turn)
    }

    private static func rememberCodexBoundary(_ date: Date, for identity: TaskIdentity,
                                             in boundaries: inout [TaskIdentity: Date]) {
        boundaries[identity] = max(boundaries[identity] ?? .distantPast, date)
        if boundaries.count > 4_096, let oldest = boundaries.min(by: { $0.value < $1.value })?.key {
            boundaries.removeValue(forKey: oldest)
        }
    }

    private func followsCodexHookBoundary(_ candidate: CodexDesktopRunningCandidate) -> Bool {
        (codexRunningHookBoundaries[candidate.turn.taskIdentity].map { candidate.updatedAt > $0 } ?? true)
            && (codexEndedSessions[candidate.turn.taskIdentity.id].map { candidate.updatedAt > $0 } ?? true)
    }

    private func rememberCodexNeutralWithdrawal(_ observation: CodexSessionObservation) {
        let identity = observation.task.identity, date = observation.task.updatedAt
        guard codexNeutralWithdrawalBoundaries[identity].map({ date >= $0.updatedAt }) ?? true else { return }
        codexNeutralWithdrawalBoundaries[identity] = CodexNeutralWithdrawal(updatedAt: date, turnID: observation.turnID)
        if codexNeutralWithdrawalBoundaries.count > 4_096,
           let oldest = codexNeutralWithdrawalBoundaries.min(by: { $0.value.updatedAt < $1.value.updatedAt })?.key {
            codexNeutralWithdrawalBoundaries.removeValue(forKey: oldest)
        }
    }

    private func followsCodexNeutralWithdrawal(_ observation: CodexSessionObservation) -> Bool {
        guard let boundary = codexNeutralWithdrawalBoundaries[observation.task.identity] else { return true }
        return observation.task.updatedAt > boundary.updatedAt
            || (observation.task.updatedAt == boundary.updatedAt && observation.turnID == boundary.turnID)
    }

    private func updateCodexContinuityFileWatching(_ available: Bool) {
        guard available != codexContinuityFileWatching else { return }
        codexContinuityFileWatching = available
        if !available { codexContinuousRunningCandidates = [] }
        codexDesktopRunningProofChanged()
        codexDesktopQuestions?.updateTasks(tasks,
            continuityCandidates: codexContinuousRunningCandidates)
    }

    /// Losing native evidence is a neutral withdrawal, never a completed
    /// task. The same event signal handles both grants and withdrawals; no
    /// additional polling loop or synthetic activity timestamp is needed.
    private func codexDesktopRunningProofChanged() {
        codexSessionMonitorNudge?()
        guard !shutdownRequested else { return }
        if handlingCodexRunningProofChange {
            pendingCodexRunningProofChange = true
            return
        }
        handlingCodexRunningProofChange = true
        defer { handlingCodexRunningProofChange = false }
        repeat {
            pendingCodexRunningProofChange = false
            let now = max(Date.now, codexRunningReferenceDate)
            codexContinuousRunningTurns = codexContinuousRunningTurns.filter(permitsCodexRunningContinuity)
            let withdrawn = Set(codexSessionObservations.filter { observation in
                isOverageCodexRunning(observation, now: now)
                    && !(codexRunningTurn(observation).map(permitsCodexRunningContinuity) ?? false)
            }.map { $0.task.identity })
            if !withdrawn.isEmpty {
                for observation in codexSessionObservations where withdrawn.contains(observation.task.identity) {
                    rememberCodexNeutralWithdrawal(observation)
                }
                codexSessionObservations.removeAll { withdrawn.contains($0.task.identity) }
                codexSessionPublicationPending = true
                setTasks(tasks.filter { $0.source != "codex" } + mergedCodexSessions(),
                    suppressingTransitionsFor: withdrawn)
            }
        } while pendingCodexRunningProofChange
    }

    /// Changes only passive monitoring. Hooks and pending decisions have a
    /// separate lifecycle and remain available when monitoring is disabled.
    public func setCodexSessionMonitoringEnabled(_ enabled: Bool) {
        guard !shutdownRequested, enabled != codexSessionMonitoringEnabled else { return }
        codexSessionMonitoringEnabled = enabled
        if permitsSessionMonitoring {
            UserDefaults.standard.set(enabled, forKey: Self.codexMonitoringPreference)
        }
        codexMonitorGeneration &+= 1
        let generation = codexMonitorGeneration
        let preceding = codexSessionMonitorTask
        preceding?.cancel()
        codexSessionObservations = []
        // A step a decision carried onto a Hook row came from the log too.
        dropUnbackedCodexSteps()
        codexContinuousRunningTurns = []
        codexContinuousRunningCandidates = []
        codexQuestions.setDesktopRunningScope([])
        clearCodexCompletionRecaps()
        clearCodexTaskChecklists()
        codexSessionPublicationPending = false
        codexSessionMonitorStatus = .stopped
        // Remove passive cards synchronously so toggling off cannot leave a
        // card on screen until a later filesystem event or Hook arrives.
        setTasks(tasks.filter { $0.source != "codex" } + mergedCodexSessions())
        guard permitsSessionMonitoring else { return }
        guard enabled else {
            codexDesktopQuestions?.stop()
            codexDesktopQuestions = nil
            codexSessionMonitorTask = nil
            codexSessionMonitorNudge = nil
            return
        }
        scheduleCodexSessionMonitor(after: preceding, generation: generation)
        startCodexDesktopQuestions()
    }

    private func startCodexDesktopQuestions() {
        guard permitsSessionMonitoring, codexSessionMonitoringEnabled,
              !shutdownRequested, !isSystemSleeping else { return }
        if codexDesktopQuestions == nil {
            codexDesktopQuestions = CodexDesktopQuestionService(coordinator: codexQuestions)
        }
        codexDesktopQuestions?.updateTasks(tasks,
            continuityCandidates: codexContinuousRunningCandidates)
        codexDesktopQuestions?.start()
    }

    private func startCodexSessionMonitoring() {
        guard permitsSessionMonitoring, codexSessionMonitoringEnabled,
              !shutdownRequested, codexSessionMonitorTask == nil else { return }
        codexMonitorGeneration &+= 1
        scheduleCodexSessionMonitor(after: nil, generation: codexMonitorGeneration)
    }

    /// One owner joins the previous generation before reading. Cancellation
    /// and generation checks fence every publication across actor hops.
    ///
    /// The loop is event-driven: a filesystem change under the sessions root,
    /// a checklist preference change or row expiry wakes the next read. An
    /// idle Codex therefore costs no wakeups, and a machine without Codex
    /// sleeps until the sessions directory appears.
    private func scheduleCodexSessionMonitor(
        after preceding: Task<Void, Never>?,
        generation: UInt64
    ) {
        // Background I/O at utility QoS; publication still hops to the main actor.
        codexSessionMonitorTask = Task(priority: .utility) { @MainActor [weak self] in
            await preceding?.value
            guard !Task.isCancelled,
                  self?.codexMonitorGeneration == generation,
                  self?.codexSessionMonitoringEnabled == true,
                  self?.shutdownRequested == false else { return }
            let monitor = CodexSessionLogMonitor(taskChecklistsEnabled: self?.codexTaskChecklistsEnabled == true,
                completionRecapsEnabledSince:
                self?.codexCompletionRecapsEnabled == true ? .now : nil,
                toolActivityEnabled: self?.codexToolActivityEnabled != false)
            let signal = CodexSessionChangeSignal()
            let nudge: @Sendable () -> Void = { Task { await signal.signal() } }
            let watcher = CodexSessionLogWatcher(root: CodexSessionLogMonitor.defaultRoot, onChange: nudge)
            watcher.start()
            self?.codexSessionMonitorNudge = nudge
            defer {
                watcher.stop()
                if let owner = self, owner.codexMonitorGeneration == generation {
                    owner.codexSessionMonitorNudge = nil
                }
            }
            let monitoringStartedAt = Date.now
            self?.updateCodexContinuityFileWatching(false)
            var initial = true
            var forceDiscovery = false
            while !Task.isCancelled {
                guard let pass = await self?.readAndPublishCodexSessionMonitor(monitor,
                    generation: generation, now: .now, forceDiscovery: forceDiscovery,
                    isInitialSnapshot: initial, restoringBefore: monitoringStartedAt),
                      !Task.isCancelled, self?.codexMonitorGeneration == generation,
                      self?.shutdownRequested == false
                else { return }
                var status = pass.status
                // A root that appeared since the last pass moves the
                // subscription from the parent directory onto the root.
                let watching = watcher.refresh()
                let filesWatching = watcher.updateFiles(pass.fileWatchTargets)
                let continuityWatching = watching && filesWatching && status == .available
                self?.updateCodexContinuityFileWatching(continuityWatching)
                // Without change notifications the snapshot would silently
                // age; say so instead of pretending to monitor.
                if (!watching || !filesWatching), status == .available { status = .unavailable }
                if self?.codexSessionMonitorStatus != status { self?.codexSessionMonitorStatus = status }
                initial = false
                let nextDeadline: Date?
                if continuityWatching {
                    nextDeadline = pass.nextDeadline
                } else {
                    let activity = CodexSessionMonitorSchedule.nextDeadline(
                        for: self?.codexSessionObservations ?? [],
                        hasDeferredReads: pass.hasDeferredReads, now: .now)
                    nextDeadline = [activity, pass.checklistExpiry].compactMap { $0 }.min()
                }
                let wake = await signal.wait(until: nextDeadline)
                if wake == .cancelled { return }
                forceDiscovery = wake == .changed
            }
        }
    }

    private struct CodexSessionMonitorPass {
        let status: CodexSessionMonitorStatus
        let fileWatchTargets: [CodexSessionLogWatcher.FileTarget]
        let nextDeadline: Date?
        let hasDeferredReads: Bool
        let checklistExpiry: Date?
    }

    /// One production read/publication boundary, also driven by inert synthetic
    /// fixtures. Return only scheduling metadata so the sleeping loop cannot
    /// retain a second copy of checklist or once-only final response bodies.
    private func readAndPublishCodexSessionMonitor(
        _ monitor: CodexSessionLogMonitor,
        generation: UInt64,
        now: Date,
        forceDiscovery: Bool,
        isInitialSnapshot: Bool,
        restoringBefore: Date
    ) async -> CodexSessionMonitorPass? {
        guard !Task.isCancelled, generation == codexMonitorGeneration,
              codexSessionMonitoringEnabled, !shutdownRequested else { return nil }
        let configuration = codexTaskChecklistConfiguration
        codexRunningReferenceDate = now
        let runningProof = codexQuestions.desktopRunningProof
        let observations = await monitor.poll(now: now, forceDiscovery: forceDiscovery,
            taskChecklistConfiguration: configuration,
            toolActivityEnabled: codexToolActivityEnabled,
            desktopRunningTurns: isSystemSleeping ? [] : runningProof.turns)
        let continuousTurns = await monitor.continuousRunningTurns
        let continuityCandidates = await monitor.continuousRunningCandidates
        let status = await monitor.status
        let deferred = await monitor.hasDeferredReads
        let checklistExpiry = await monitor.nextTaskChecklistExpiry
        let fileTargets = await monitor.fileWatchTargets
        #if DEBUG
        await beforeCodexSessionPublicationForTesting?()
        #endif
        guard !Task.isCancelled, generation == codexMonitorGeneration,
              codexSessionMonitoringEnabled, !shutdownRequested else { return nil }
        // A poll can transfer final text only once. If native authority changed
        // across the actor hop, filter only extended running rows; do not drop
        // and reread the entire pass, which would lose that independent final.
        let previousLogRunning = codexSessionObservations.filter { $0.task.status == .running }
            .compactMap { observation in
                codexRunningTurn(observation).map {
                    CodexDesktopRunningCandidate(turn: $0, updatedAt: observation.task.updatedAt)
                }
            } + codexContinuousRunningCandidates
        codexContinuousRunningCandidates = continuityCandidates.filter(followsCodexHookBoundary)
        let sourceTurns = Set(codexContinuousRunningCandidates.map(\.turn))
        codexContinuousRunningTurns = continuousTurns.intersection(sourceTurns).filter(permitsCodexRunningContinuity)
        let publishable = observations.filter { observation in
            !isOverageCodexRunning(observation, now: now)
                || codexRunningTurn(observation).map(codexContinuousRunningTurns.contains) == true
        }
        for previous in codexSessionObservations where isOverageCodexRunning(previous, now: now)
            && !publishable.contains(where: {
                $0.task.identity == previous.task.identity
                    && ($0.task.updatedAt > previous.task.updatedAt
                        || ($0.task.updatedAt == previous.task.updatedAt && $0.turnID == previous.turnID))
            }) {
            rememberCodexNeutralWithdrawal(previous)
        }
        await applyCodexSessionObservations(publishable,
            isInitialSnapshot: isInitialSnapshot, restoringBefore: restoringBefore,
            taskChecklistRevision: configuration.revision, continuityNow: now)
        guard !Task.isCancelled, generation == codexMonitorGeneration,
              codexSessionMonitoringEnabled, !shutdownRequested else { return nil }
        for observation in observations {
            guard let current = codexRunningTurn(observation) else { continue }
            if observation.task.status == .completed || observation.task.status == .failed {
                codexQuestions.retireDesktopRunningTurn(current)
            }
            // Desktop can see the next turn before its rollout is written.
            // A different old log turn cannot retire that newer native proof.
            for previous in previousLogRunning where previous.turn.taskIdentity == current.taskIdentity
                && previous.turn != current && previous.updatedAt <= observation.task.updatedAt {
                codexQuestions.retireDesktopRunningTurn(previous.turn)
            }
        }
        // An unchanged task projection still needs to publish source loss or
        // a partial-tail candidate to the existing subscription boundary.
        codexDesktopQuestions?.updateTasks(tasks,
            continuityCandidates: codexContinuousRunningCandidates)
        if runningProof.revision != codexQuestions.desktopRunningProof.revision {
            codexSessionMonitorNudge?()
        }
        if forceDiscovery, !isInitialSnapshot, !isSystemSleeping, status == .available {
            onCodexUsageActivity?()
        }
        codexContinuousRunningTurns = codexContinuousRunningTurns.filter(permitsCodexRunningContinuity)
        let activityDeadline = CodexSessionMonitorSchedule.nextDeadline(
            for: codexSessionObservations, hasDeferredReads: deferred, now: now,
            continuousRunningTurns: codexContinuousRunningTurns)
        return CodexSessionMonitorPass(status: status, fileWatchTargets: fileTargets,
            nextDeadline: [activityDeadline, checklistExpiry].compactMap { $0 }.min(),
            hasDeferredReads: deferred, checklistExpiry: checklistExpiry)
    }

    internal func applyCodexSessionObservations(
        _ observations: [CodexSessionObservation],
        isInitialSnapshot: Bool = false,
        restoringBefore: Date? = nil,
        taskChecklistRevision: UInt64? = nil,
        continuityNow: Date? = nil
    ) async {
        guard !shutdownRequested, codexSessionMonitoringEnabled else { return }
        // A pass read before tool activity was switched off may still carry
        // steps; they never reach a row once it is off.
        let nonRevertingObservations = observations.filter(followsCodexNeutralWithdrawal).map { observation in
            guard !codexToolActivityEnabled, observation.task.currentActivity != nil else { return observation }
            var stripped = observation
            stripped.task.currentActivity = nil
            return stripped
        }
        let currentObservations = continuityNow.map { now in
            nonRevertingObservations.filter { observation in
                !isOverageCodexRunning(observation, now: now)
                    || codexRunningTurn(observation).map {
                        codexContinuousRunningTurns.contains($0) && permitsCodexRunningContinuity($0)
                    } == true
            }
        } ?? nonRevertingObservations
        // A final response transfers out of the parser only once. When the
        // display setting changed during the actor hop, discard only steps;
        // task evidence and the independently opted-in final remain valid.
        let observations = taskChecklistRevision.map({ $0 != codexChecklistConfigurationRevision }) == true
            ? currentObservations.map { observation in
                var filtered = observation
                filtered.taskChecklist = nil
                return filtered
            } : currentObservations
        let liveIdentities = Set(tasks.map(\.identity))
            .union(codexHookSnapshot.map(\.identity))
            .union(pendingActionRequests.map(\.taskIdentity))
        codexSubagentParents.record(observations.map(\.task), preserving: liveIdentities)
        cleanedCodexChildIdentities.formIntersection(codexSubagentParents.identities)
        let knownObservations = observations.map {
            // Everything the row needs is carried over (the model, the speed,
            // a question Codex asked); the texts that are not are named here.
            var known = $0
            known.task = codexSubagentParents.applying(to: $0.task)
            known.completionRecap = nil
            known.taskChecklist = nil
            return known
        }
        if !isInitialSnapshot {
            let previousTurns = Dictionary(codexSessionObservations.compactMap { observation in
                observation.turnID.map { (observation.task.identity, $0) }
            }, uniquingKeysWith: { _, last in last })
            for observation in knownObservations {
                guard observation.task.parentIdentity == nil, let turn = observation.turnID,
                      let previous = previousTurns[observation.task.identity], previous != turn,
                      restoringBefore.map({ observation.task.updatedAt >= $0 }) ?? true else { continue }
                codexQuestions.observeCompletionTurnBoundary(conversationID: observation.task.id, turnID: turn)
            }
        }
        // Rebuild from the complete bounded observation. A missing value may
        // mean an incomplete tail or a newer turn, so never retain old steps.
        if codexTaskChecklistsEnabled {
            codexTaskChecklists = Dictionary(observations.prefix(64).compactMap { observation in
                guard let checklist = observation.taskChecklist,
                      checklistFollowsLatestHook(checklist),
                      checklist.isCurrent(for: observation.task, turnID: observation.turnID, now: .now)
                else { return nil }
                return (observation.task.identity, checklist)
            }, uniquingKeysWith: { first, _ in first })
        } else {
            clearCodexTaskChecklists()
        }
        // Final text transfers into its separate short-lived container only.
        // Observation caches and every task/history publication stay body-free.
        let observedIdentities = Set(knownObservations.map { $0.task.identity })
        codexCompletionRecaps = codexCompletionRecaps.filter { observedIdentities.contains($0.key) }
        for observation in knownObservations {
            if let recap = codexCompletionRecaps[observation.task.identity],
               observation.turnID != recap.turnID || observation.task.status != .completed
                || observation.task.parentIdentity != nil {
                codexCompletionRecaps.removeValue(forKey: observation.task.identity)
            }
        }
        if codexCompletionRecapsEnabled, !isInitialSnapshot {
            for observation in observations {
                guard let recap = observation.completionRecap,
                      recap.taskIdentity == observation.task.identity,
                      recap.turnID == observation.turnID,
                      !codexSubagentParents.identities.contains(recap.taskIdentity),
                      restoringBefore.map({ recap.completedAt >= $0 }) ?? true,
                      recap.isCurrent(for: observation.task, now: .now) else { continue }
                codexCompletionRecaps[recap.taskIdentity] = recap
            }
        }
        let changed = knownObservations != codexSessionObservations
        codexSessionObservations = knownObservations
        dropUnbackedCodexSteps()
        // Keep a verified relationship on a live Hook row even after the log
        // monitor prunes its passive observation or is switched off.
        codexHookSnapshot = codexHookSnapshot.map(codexSubagentParents.applying(to:))
        // Ending a pending decision can publish a cached terminal projection
        // synchronously. Its history still needs this owner's serialized write,
        // even when the next read returns exactly the same log bytes.
        guard changed || codexSessionPublicationPending ||
              mergedCodexSessions() != tasks.filter({ $0.source == "codex" }) else {
            refreshCodexCompletionRecaps()
            refreshCodexTaskChecklists()
            return
        }
        // Bounded discovery can restore an old conversation on a later poll.
        // Silence by source time as well as first snapshot, so scan budgets
        // never turn historical responses into new completion notifications.
        let silent = Set(observations.filter { observation in
            isInitialSnapshot || restoringBefore.map { observation.task.updatedAt < $0 } == true
        }.map { $0.task.identity })
        await publishCodexSessions(suppressingTransitionsFor: silent)
    }

    private func mergedCodexSessions() -> [AgentTask] {
        let pending = Set(pendingActionRequests.map(\.taskIdentity))
        return CodexSessionReconciler.reconcile(
            hooks: codexHookSnapshot.filter { hook in
                codexNeutralWithdrawalBoundaries[hook.identity].map { hook.updatedAt >= $0.updatedAt } ?? true
            },
            observations: codexSessionObservations,
            pendingTasks: tasks.filter { pending.contains($0.identity) },
            endedSessions: codexEndedSessions
        )
    }

    /// What history needs from a Codex row. `updatedAt` alone moves with every
    /// streamed item, so it never triggers a rewrite on its own; the terminal
    /// transition always carries the final timestamp.
    private struct CodexPersistedRow: Equatable {
        let id: String
        let title: String
        let status: TaskStatus
        let phase: String?
        let waitingMessage: String?
        let createdAt: Date
        let url: String
    }

    /// Actor delivery order alone is not publication order. A newer snapshot
    /// can omit a root whose terminal update is still awaiting storage, so it
    /// must wait for that update rather than merely superseding its revision.
    /// Each completed task releases its captured predecessor; failures do not
    /// block subsequent writes, and only the latest caller clears the tail.
    private func enqueueCodexHistoryWrite(
        _ operation: @escaping @MainActor (UInt64) async -> Bool
    ) -> (revision: UInt64, task: Task<Bool, Never>) {
        codexPersistenceRevision &+= 1
        let revision = codexPersistenceRevision
        let previous = codexPersistenceTail
        #if DEBUG
        let beforeWrite = beforeCodexHistoryWriteForTesting
        #endif
        let task = Task {
            _ = await previous?.value
            #if DEBUG
            await beforeWrite?(revision)
            #endif
            return await operation(revision)
        }
        codexPersistenceTail = task
        return (revision, task)
    }

    private func publishCodexSessions(
        suppressingTransitionsFor identities: Set<TaskIdentity> = []
    ) async {
        guard !shutdownRequested else { return }
        let snapshot = mergedCodexSessions()
        codexSessionPublicationPending = false
        setTasks(
            tasks.filter { $0.source != "codex" } + snapshot,
            suppressingTransitionsFor: identities
        )
        guard let store = sqliteStore else { return }
        let children = codexSubagentParents.identities
            .union(snapshot.filter { $0.parentIdentity != nil }.map(\.identity))
            .subtracting(cleanedCodexChildIdentities)
        let historySnapshot = snapshot.filter { $0.parentIdentity == nil }
        let rows = historySnapshot.map {
            CodexPersistedRow(id: $0.id, title: $0.title, status: $0.status, phase: $0.currentPhase,
                              waitingMessage: $0.waitingMessage, createdAt: $0.createdAt, url: $0.taskURL)
        }
        // While a write is pending, an apparent match with the last committed
        // rows may still reverse an intervening publication and must be queued.
        guard codexPersistenceTail != nil || rows != lastPersistedCodexRows || !children.isEmpty else { return }
        let write = enqueueCodexHistoryWrite { revision in
            do {
                // A Hook may arrive before its metadata identifies it as a child.
                // Remove only that exact local cache identity in the same write.
                // Every newer source snapshot includes outstanding child cleanup.
                // Its actor revision also rejects an older snapshot queued later.
                try await store.insertOrReplace(tasks: historySnapshot, excluding: children,
                                                codexSnapshotRevision: revision)
                return true
            } catch {
                IslandLogger.storage.error("Couldn't persist Codex session snapshot")
                return false
            }
        }
        let succeeded = await write.task.value
        guard write.revision == codexPersistenceRevision else { return }
        codexPersistenceTail = nil
        guard succeeded else { return }
        lastPersistedCodexRows = rows
        cleanedCodexChildIdentities.formUnion(children.intersection(codexSubagentParents.identities))
        if !children.isEmpty {
            todayActivity = nil
            if storedTaskHistoryStatus == .available { _ = await refreshStoredTaskHistory() }
        }
    }

    // MARK: - Local action requests

    /// Suspend the synchronous vendor hook until the user decides or the
    /// request expires. Cancellation, timeout, duplicate IDs, and shutdown
    /// all resume exactly once with `nil`, which asks the vendor to fall back
    /// to its native approval UI.
    internal func awaitActionResponse(
        for request: AgentActionRequest
    ) async -> AgentActionResponse? {
        await awaitActionResponse(for: request, admissionTicket: nil)
    }

    /// Production listener calls the ticketed overload; legacy in-memory
    /// callers still use the same sleep/shutdown checks without wire metadata.
    internal func awaitActionResponse(
        for request: AgentActionRequest,
        admissionTicket: LocalHookActionAdmission.Ticket
    ) async -> AgentActionResponse? {
        await awaitActionResponse(for: request, admissionTicket: Optional(admissionTicket))
    }

    private func awaitActionResponse(
        for request: AgentActionRequest,
        admissionTicket: LocalHookActionAdmission.Ticket?
    ) async -> AgentActionResponse? {
        guard !shutdownRequested, isActionAdmissionCurrent(admissionTicket),
              request.expiresAt > .now else { return nil }

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                registerActionRequest(request, admissionTicket: admissionTicket, continuation: continuation)
            }
        } onCancel: { [weak self] in
            Task { @MainActor [weak self] in
                _ = self?.finishActionRequest(
                    request.id,
                    response: nil,
                    restoreSession: false
                )
            }
        }
    }

    private func registerActionRequest(
        _ request: AgentActionRequest,
        admissionTicket: LocalHookActionAdmission.Ticket?,
        continuation: CheckedContinuation<AgentActionResponse?, Never>
    ) {
        guard !shutdownRequested,
              isActionAdmissionCurrent(admissionTicket),
              !Task.isCancelled,
              request.expiresAt > .now else {
            continuation.resume(returning: nil)
            return
        }
        guard actionContinuations[request.id] == nil else {
            IslandLogger.store.warning("Ignored duplicate local action request id")
            continuation.resume(returning: nil)
            return
        }
        guard pendingActionRequests.count < Self.maximumPendingActionRequests else {
            IslandLogger.store.warning("Local action queue is full; using Agent-native fallback")
            continuation.resume(returning: nil)
            return
        }
        let requestsForSession = pendingActionRequests.lazy.filter {
            $0.taskIdentity == request.taskIdentity
        }.count
        guard requestsForSession < Self.maximumPendingActionRequestsPerSession else {
            IslandLogger.store.warning(
                "Local session action queue is full; using Agent-native fallback"
            )
            continuation.resume(returning: nil)
            return
        }

        actionContinuations[request.id] = continuation
        // A new request for the session supersedes what its last one left.
        dropLapsedActionRequests(for: request.taskIdentity)
        pendingActionRequests.append(request)
        markSessionWaiting(for: request)
        #if DEV_ISLAND_PERFORMANCE_QA
        PerformanceFixture.signalActionQueued(request)
        #endif

        let timeout = max(0, request.expiresAt.timeIntervalSinceNow)
        actionTimeoutTasks[request.id] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            _ = self?.finishActionRequest(
                request.id,
                response: nil,
                restoreSession: false,
                lapse: .timedOut
            )
        }
        IslandLogger.store.info("Queued local action request for \(request.source, privacy: .public)")
    }

    private func isActionAdmissionCurrent(_ ticket: LocalHookActionAdmission.Ticket?) -> Bool {
        guard !isSystemSleeping else { return false }
        return ticket.map { localActionAdmission.permits($0) } ?? localActionAdmission.isOpen
    }

    @discardableResult
    private func finishActionRequest(
        _ requestID: UUID,
        response: AgentActionResponse?,
        restoreSession: Bool,
        returnedByUser: Bool = false,
        lapse: AgentActionRequestLapse.Reason? = nil
    ) -> Bool {
        guard let continuation = actionContinuations.removeValue(forKey: requestID) else {
            return false
        }

        let request = pendingActionRequests.first(where: { $0.id == requestID })
        // The timeout task may still be waiting for MainActor when a click
        // arrives. Check the deadline at the same boundary that consumes the
        // continuation, before publishing any successful-decision effects.
        let responseIsCurrent = response == nil || request.map { $0.expiresAt > .now } == true
        let admittedResponse = responseIsCurrent ? response : nil
        if pendingActionRequests.first?.id == requestID, admittedResponse == nil, !returnedByUser {
            frontActionRequestLeftUnattendedAt = .now
        }
        pendingActionRequests.removeAll(where: { $0.id == requestID })
        actionTimeoutTasks.removeValue(forKey: requestID)?.cancel()
        #if DEV_ISLAND_PERFORMANCE_QA
        if let request {
            PerformanceFixture.signalActionFinished(request, response: admittedResponse)
        }
        #endif
        continuation.resume(returning: admittedResponse)
        // A click that came after the deadline found the request already
        // timed out, the same as if the timeout had run first.
        let lapse = lapse ?? (responseIsCurrent ? nil : .timedOut)
        if admittedResponse == nil, !returnedByUser, let lapse, let request, !shutdownRequested {
            recordLapsedActionRequest(request, reason: lapse)
        }

        switch admittedResponse {
        case .permission(.allow), .permissionAllowingRule, .planReview(.allow, _):
            recordApprovalForToday()
        default:
            break
        }

        if restoreSession, responseIsCurrent, let request {
            restoreSessionAfterDecision(request, turnedDown: Self.turnsDown(admittedResponse))
        } else if request?.source == "codex", codexSessionMonitoringEnabled, !shutdownRequested {
            // Cancellation/native fallback removes the pending-request shield.
            // Reconcile already-read terminal state now: event-driven monitoring
            // may receive no further filesystem change before the row expires.
            let snapshot = mergedCodexSessions()
            if snapshot != tasks.filter({ $0.source == "codex" }) {
                setTasks(tasks.filter { $0.source != "codex" } + snapshot)
                codexSessionPublicationPending = true
                codexSessionMonitorNudge?()
            }
        }
        // A rejected non-nil decision still cleans up with the native fallback.
        // Explicit nil cleanup retains its existing first-call success result.
        return responseIsCurrent
    }

    /// Compatibility helper for existing permission-only unit tests and
    /// internal callers. New transports should await the typed response.
    internal func awaitActionDecision(
        for request: AgentActionRequest
    ) async -> AgentActionDecision? {
        guard case .permission(let decision) = await awaitActionResponse(for: request) else {
            return nil
        }
        return decision
    }

    private func markSessionWaiting(for request: AgentActionRequest) {
        setTasks(tasks.map { task in
            guard task.identity == request.taskIdentity else { return task }
            var updated = task
            updated.status = .waiting
            switch request.kind {
            case .permission:
                updated.currentPhase = "Needs approval"
            case .question:
                updated.currentPhase = "Needs input"
            case .planReview:
                updated.currentPhase = "Review plan"
            }
            updated.waitingMessage = request.message
            updated.updatedAt = .now
            return updated
        })
        rememberCodexDecisionState(for: request)
    }

    private func validatedSubmission(
        for request: AgentActionRequest,
        answers: [AgentQuestionAnswer]
    ) -> AgentQuestionSubmission? {
        guard !request.questions.isEmpty,
              Set(request.questions.map(\.question)).count == request.questions.count,
              answers.count == request.questions.count else { return nil }
        let grouped = Dictionary(grouping: answers, by: \.question)
        guard grouped.count == request.questions.count else { return nil }

        var canonical: [AgentQuestionAnswer] = []
        for question in request.questions {
            guard let submitted = grouped[question.question], submitted.count == 1,
                  let answer = submitted[0].canonicalized(for: question) else {
                return nil
            }
            canonical.append(answer)
        }
        return AgentQuestionSubmission(questions: request.questions, answers: canonical)
    }

    /// A denial or a rejected plan: the call the request was about will not
    /// run, so it must not go on showing as the session's call in flight.
    static func turnsDown(_ response: AgentActionResponse?) -> Bool {
        switch response {
        case .permission(.deny), .permissionDeniedWithReason, .planReview(.deny, _), .planRejectedWithReason:
            return true
        default:
            return false
        }
    }

    private func restoreSessionAfterDecision(_ request: AgentActionRequest, turnedDown: Bool = false) {
        // A second queued request for the same session is still blocking it.
        guard !pendingActionRequests.contains(where: {
            $0.taskIdentity == request.taskIdentity
        }) else { return }

        setTasks(tasks.map { task in
            guard task.identity == request.taskIdentity, task.status == .waiting else {
                return task
            }
            var updated = task
            updated.status = .running
            updated.currentPhase = nil
            updated.waitingMessage = nil
            // The Agent sends no event for a call it was refused; the next
            // one, or the end of the turn, will say what it does instead.
            if turnedDown {
                updated.currentActivity = nil
            } else if updated.currentActivity == nil, request.source == "codex", codexToolActivityEnabled,
                      let observed = codexSessionObservations.first(where: {
                          $0.task.identity == request.taskIdentity })?.task,
                      observed.status == .running,
                      let step = observed.currentActivity, step.stage == .started {
                // Codex names its calls only in its session log. The call it
                // was waiting on is the one the log shows in flight, and an
                // allowed call runs next; without this the decision, newer
                // than the log, would show only "Working" while it runs.
                updated.currentActivity = step
            }
            updated.updatedAt = .now
            return updated
        })
        rememberCodexDecisionState(for: request)
    }

    /// Connector snapshots predate the UI decision. Keep that transition so a
    /// later log refresh cannot resurrect the already-resolved Waiting state.
    private func rememberCodexDecisionState(for request: AgentActionRequest) {
        guard request.source == "codex",
              let updated = tasks.first(where: { $0.identity == request.taskIdentity }) else { return }
        if let index = codexHookSnapshot.firstIndex(where: { $0.id == updated.id }) {
            codexHookSnapshot[index] = updated
        } else {
            codexHookSnapshot.append(updated)
        }
    }

    /// `lapse` names why the session cut its requests off, for their
    /// receipts; `nil` leaves none (the store itself withdrew them).
    internal func cancelActionRequests(for identity: TaskIdentity,
                                       lapse: AgentActionRequestLapse.Reason? = nil) {
        let ids = pendingActionRequests
            .filter { $0.taskIdentity == identity }
            .map(\.id)
        for id in ids {
            _ = finishActionRequest(id, response: nil, restoreSession: false, lapse: lapse)
        }
    }

    // MARK: - Requests that left without an answer

    /// The user closed the receipt.
    public func dismissLapsedActionRequest(_ id: UUID) {
        guard lapsedActionRequests.contains(where: { $0.id == id }) else { return }
        lapsedActionRequests.removeAll { $0.id == id }
        scheduleLapseExpiry()
    }

    private func recordLapsedActionRequest(_ request: AgentActionRequest,
                                           reason: AgentActionRequestLapse.Reason) {
        lapsedActionRequests.removeAll { $0.id == request.id }
        lapsedActionRequests.append(AgentActionRequestLapse(request: request, reason: reason, endedAt: .now))
        if lapsedActionRequests.count > Self.maximumPendingActionRequests {
            lapsedActionRequests.removeFirst(lapsedActionRequests.count - Self.maximumPendingActionRequests)
        }
        scheduleLapseExpiry()
    }

    /// The session moved on (a new turn, a new request, its next event):
    /// what its earlier requests left no longer applies.
    private func dropLapsedActionRequests(for identity: TaskIdentity) {
        guard lapsedActionRequests.contains(where: { $0.taskIdentity == identity }) else { return }
        lapsedActionRequests.removeAll { $0.taskIdentity == identity }
        scheduleLapseExpiry()
    }

    /// A timed-out request is still asked in its session, so its receipt
    /// goes with the session; the others outlive it on purpose.
    private func dropLapsesOfVanishedSessions() {
        guard lapsedActionRequests.contains(where: { $0.reason == .timedOut }) else { return }
        let live = Set(tasks.map(\.identity))
        let kept = lapsedActionRequests.filter { $0.reason != .timedOut || live.contains($0.taskIdentity) }
        guard kept.count != lapsedActionRequests.count else { return }
        lapsedActionRequests = kept
        scheduleLapseExpiry()
    }

    private func scheduleLapseExpiry() {
        lapseExpiryTask?.cancel()
        lapseExpiryTask = nil
        guard let next = lapsedActionRequests.map(\.expiresAt).min() else { return }
        lapseExpiryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self else { return }
            let now = Date.now
            self.lapsedActionRequests.removeAll { $0.expiresAt <= now }
            self.scheduleLapseExpiry()
        }
    }

    internal func cancelAllActionRequests() {
        let ids = pendingActionRequests.map(\.id)
        for id in ids {
            _ = finishActionRequest(id, response: nil, restoreSession: false)
        }
    }

    // MARK: - Bootstrap

    private func bootstrap() async {
        await manusDependencies.awaitBootstrapPermission()
        guard !shutdownRequested else { return }

        // Open SQLite
        let store = SQLiteStore()
        do {
            try await store.open()
            guard !shutdownRequested else { return }
            sqliteStore = store
            _ = await refreshStoredTaskHistory()
            guard !shutdownRequested else { return }
            _ = await refreshTodayActivity()
            guard !shutdownRequested else { return }
        } catch {
            guard !shutdownRequested else { return }
            sqliteStore = nil
            storedTaskHistoryStatus = .unavailable
            IslandLogger.storage.error("Couldn't open local history storage")
        }

        // Local agent pipeline runs regardless of Manus configuration.
        guard !shutdownRequested else { return }
        startLocalHookPipeline()
        startCodexSessionMonitoring()
        startCodexDesktopQuestions()
        refreshHermesNativeApprovals()
        refreshOpenClawNativeApprovals()

        // Sleep/wake observers guard the local pipeline too, so they must
        // register even when no Manus key is configured (previously they
        // were only registered at the end of the happy path).
        guard !shutdownRequested else { return }
        registerSleepWakeObservers()

        // Load API key from Keychain
        guard !shutdownRequested else { return }
        guard let apiKey = try? manusDependencies.loadAPIKey() else {
            guard !shutdownRequested else { return }
            apiKeyStatus = .notConfigured
            IslandLogger.store.info("No API key found in Keychain")
            return
        }

        // Validate key
        guard !shutdownRequested else { return }
        let client = manusDependencies.makeClient(apiKey)
        do {
            let initialTasks = try await client.listTasks()
            guard !shutdownRequested else { return }
            apiKeyStatus = .valid
            await applyPollingSnapshot(initialTasks)
            guard !shutdownRequested else { return }
        } catch ManusError.unauthorized {
            guard !shutdownRequested else { return }
            apiKeyStatus = .invalid
            IslandLogger.store.warning("Stored API key is invalid")
            return
        } catch ManusError.invalidURL {
            guard !shutdownRequested else { return }
            apiKeyStatus = .invalid
            IslandLogger.store.warning("Stored API key is not header-safe")
            return
        } catch {
            guard !shutdownRequested else { return }
            IslandLogger.store.error("Manus bootstrap validation failed")
            // Still try to start services — might be transient network error
        }

        guard !shutdownRequested else { return }
        do {
            try await startServices(client: client)
        } catch {
            guard !shutdownRequested else { return }
            IslandLogger.store.error("Manus services failed to start")
            connectionStatus = .degraded(reason: "Manus services unavailable; reconnect to retry")
        }
    }

    // MARK: - Local agent pipeline (registry-driven)

    /// Hermes emits turn starts, not streaming heartbeats. Recover a missing
    /// running row from its live Desktop runtime after island restart; never
    /// infer liveness or pending approvals from persisted history.
    internal func recoverHermesDesktopSessions(
        using probe: @Sendable () async -> [HermesDesktopRuntimeSession]?
    ) async {
        _ = await sampleHermesDesktopRecovery(using: probe, isFollowUp: false)
    }

    internal enum HermesRecoverySampleOutcome: Equatable {
        case applied, unavailable, superseded, stopped
    }

    /// A follow-up never expands the original recovery scope. Kept separate
    /// from initial discovery so an unrelated runtime cannot prolong polling.
    @discardableResult
    internal func refreshRecoveredHermesDesktopSessions(
        using probe: @Sendable () async -> [HermesDesktopRuntimeSession]?
    ) async -> HermesRecoverySampleOutcome {
        await sampleHermesDesktopRecovery(using: probe, isFollowUp: true)
    }

    private func sampleHermesDesktopRecovery(
        using probe: @Sendable () async -> [HermesDesktopRuntimeSession]?,
        isFollowUp: Bool
    ) async -> HermesRecoverySampleOutcome {
        guard !shutdownRequested, !Task.isCancelled, !isSystemSleeping,
              hermesPluginStorageMutationID == nil,
              !isFollowUp || hermesRecoveryRefresh.hasCandidates else { return .stopped }
        let revision = hermesHookRevision
        let generation = hermesRecoveryGeneration
        let observations = await probe()
        guard !shutdownRequested, !Task.isCancelled, !isSystemSleeping,
              hermesPluginStorageMutationID == nil,
              generation == hermesRecoveryGeneration else { return .stopped }
        // A Hook superseding a sample is not an unavailable read and cannot
        // spend its retry budget. Repeated conflicts have a separate finite
        // budget, after which only unconfirmed recovered activity withdraws.
        guard revision == hermesHookRevision else {
            if isFollowUp {
                hermesRecoveryRefresh.superseded()
                hermesRecoveredTasks = hermesRecoveryRefresh.visibleTasks
                publishHermesTasks()
            }
            return .superseded
        }

        applyHermesRecoveryObservation(observations, isFollowUp: isFollowUp)
        publishHermesTasks()
        return observations == nil ? .unavailable : .applied
    }

    private func applyHermesRecoveryObservation(_ observations: [HermesDesktopRuntimeSession]?, isFollowUp: Bool) {
        let known = Set(hermesHookSnapshot.map(\.id))
        let now = hermesRecoveryDependencies.now()
        if isFollowUp {
            hermesRecoveryRefresh.retire(known)
            hermesRecoveryRefresh.apply(observations, now: now)
            hermesRecoveredTasks = hermesRecoveryRefresh.visibleTasks
        } else {
            let previous = Dictionary(hermesRecoveredTasks.map { ($0.id, $0) },
                                      uniquingKeysWith: { first, _ in first })
            var seen: Set<String> = []
            let limit = max(0, LocalAgentConnector.maximumSessions - hermesHookSnapshot.count)
            hermesRecoveredTasks = Array((observations ?? []).prefix(LocalAgentConnector.maximumSessions)
                .compactMap { observation -> AgentTask? in
                    guard observation.status == .working || observation.status == .starting,
                          let id = LocalAgentEvent.validSessionId(observation.sessionId),
                          !known.contains(id), seen.insert(id).inserted else { return nil }
                    return AgentTask(
                        id: id, source: "hermes", title: LocalAgentDescriptor.hermes.displayName,
                        status: .running, createdAt: previous[id]?.createdAt ?? now, updatedAt: now, taskURL: ""
                    )
                }.prefix(limit))
            hermesRecoveryRefresh.seed(hermesRecoveredTasks)
        }
    }

    private func publishHermesTasks(silentlyRestoring identities: Set<TaskIdentity> = [],
                                    transitionBaselines: [AgentTask] = []) {
        let known = Set(hermesHookSnapshot.map(\.id))
        let recovered = Array(hermesRecoveredTasks.filter { !known.contains($0.id) }
            .prefix(max(0, LocalAgentConnector.maximumSessions - hermesHookSnapshot.count)))
        let visibleHook = hermesHookSnapshot.filter {
            !hermesHookReconciliation.isWithdrawn($0, epoch: hermesRecoveryGeneration)
        }
        setTasks(
            tasks.filter { $0.source != "hermes" } + visibleHook + recovered,
            suppressingTransitionsFor: Set(recovered.map(\.identity)).union(identities),
            transitionBaselines: transitionBaselines
        )
    }

    private var canReconcileHermesHook: Bool {
        permitsHermesRecovery && !shutdownRequested && !isSystemSleeping
            && hermesPluginStorageMutationID == nil
            && localHookServiceStatus == .listening
    }

    private var hermesBlockedIdentities: Set<TaskIdentity> {
        let native = hermesApprovals.entries.filter {
            switch $0.state {
            case .pending, .sending, .unconfirmed, .unavailable: return true
            case .confirmed, .handledElsewhere: return false
            }
        }.map(\.taskIdentity)
        return Set(native).union(pendingActionRequests.filter { $0.source == "hermes" }.map(\.taskIdentity))
    }

    private func stopHermesReconciliationForApprovals() {
        let blocked = hermesBlockedIdentities
        guard !blocked.isEmpty else { return }
        let hidden = hermesHookReconciliation.overlaidIdentities.intersection(blocked)
        hermesHookReconciliation.block(blocked)
        if !hidden.isEmpty { publishHermesTasks(silentlyRestoring: hidden) }
        wakeHermesSampler()
    }

    /// The public legacy snapshot bridge deliberately has no provenance. Only
    /// this full actor receipt may enroll Hook-owned rows or preserve overlays.
    private func applyHermesReceipt(_ receipt: LocalAgentConnectorReceipt) async {
        guard hermesPluginStorageMutationID == nil,
              receipt.publicationRevision > hermesConnectorPublication else { return }
        hermesConnectorPublication = receipt.publicationRevision
        let hidden = hermesHookReconciliation.overlaidIdentities
        let previous = hermesHookSnapshot.filter { hidden.contains($0.identity) }
        let normalized = StateReconciler.normalizedSnapshot(receipt.tasks, source: "hermes")
        hermesHookRevision &+= 1
        hermesHookSnapshot = normalized
        hermesHookReconciliation.accept(receipt.rows, rawSequences: hermesRawReceipts,
            epoch: hermesRecoveryGeneration, canEnroll: canReconcileHermesHook,
            now: hermesRecoveryDependencies.continuousNow(),
            eligibleIdentities: Set(receipt.rows.filter { $0.acceptedContext == hermesHookPipelineGeneration }.map { $0.task.identity }))
        let received = Set(normalized.map(\.id))
        hermesRecoveredTasks.removeAll { received.contains($0.id) }
        hermesRecoveryRefresh.retire(received)
        if !hermesRecoveryRefresh.hasCandidates { hermesRecoveryNextDue = nil }
        let terminal = Set(normalized.filter { $0.status == .completed || $0.status == .failed }.map(\.identity))
        publishHermesTasks(silentlyRestoring: hidden.subtracting(terminal),
            transitionBaselines: previous.filter { terminal.contains($0.identity) })
        pruneHermesReceiptFences()
        wakeHermesSampler()
        guard let store = sqliteStore else { return }
        do { try await store.insertOrReplace(tasks: normalized) }
        catch { IslandLogger.storage.error("Couldn't persist local Agent snapshot") }
    }

    private func pruneHermesReceiptFences() {
        let live = Set(hermesHookSnapshot.map(\.identity)).union(hermesPendingReceipts.keys)
        hermesRawReceipts = hermesRawReceipts.filter { live.contains($0.key) }
    }

    /// Launch/wake/explicit recovery is one discovery. Hook candidates and
    /// recovered identities then contribute independent absolute due times.
    private func scheduleHermesDesktopRecovery() {
        guard permitsHermesRecovery, !shutdownRequested, !isSystemSleeping,
              hermesPluginStorageMutationID == nil else { return }
        hermesDiscoveryRevision &+= 1
        hermesDiscoveryPending = true
        hermesRecoveryRefresh.reset()
        hermesRecoveryNextDue = nil
        wakeHermesSampler()
    }

    private func nextHermesSampleDue() -> ContinuousClock.Instant? {
        let now = hermesRecoveryDependencies.continuousNow()
        let hook = hermesHookReconciliation.nextDue(now: now, excluding: Set(hermesPendingReceipts.keys))
        let due = [hermesDiscoveryPending ? now : nil, hermesRecoveryNextDue, hook].compactMap { $0 }.min()
        guard let due else { return nil }
        return max(due, hermesLastReadStart?.advanced(by: .seconds(15)) ?? due)
    }

    /// A wake cancels only the scheduler's wait, never an unrelated in-flight
    /// read. Absolute due times and the global 15-second limiter survive it.
    private func wakeHermesSampler() {
        guard permitsHermesRecovery, !shutdownRequested, !isSystemSleeping,
              hermesPluginStorageMutationID == nil else { return }
        if hermesRecoveryTask != nil {
            hermesSamplerWaitTask?.cancel()
            return
        }
        guard nextHermesSampleDue() != nil else { return }
        let id = UUID()
        let epoch = hermesRecoveryGeneration
        hermesSamplerRunID = id
        hermesRecoveryTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runHermesSampler(id: id, epoch: epoch)
            if self.hermesSamplerRunID == id {
                self.hermesSamplerWaitTask = nil
                self.hermesRecoveryTask = nil
                self.hermesSamplerRunID = nil
                if !self.shutdownRequested, !self.isSystemSleeping,
                   self.nextHermesSampleDue() != nil { self.wakeHermesSampler() }
            }
        }
    }

    private func runHermesSampler(id: UUID, epoch: UInt64) async {
        let dependencies = hermesRecoveryDependencies
        while !Task.isCancelled, !shutdownRequested, !isSystemSleeping,
              hermesPluginStorageMutationID == nil,
              epoch == hermesRecoveryGeneration, hermesSamplerRunID == id,
              let due = nextHermesSampleDue() {
            let now = dependencies.continuousNow()
            if due > now {
                let duration = now.duration(to: due).components
                let delay = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
                let wait = Task { try await dependencies.sleep(delay) }
                hermesSamplerWaitTask = wait
                do { try await wait.value }
                catch {
                    if hermesSamplerRunID == id { hermesSamplerWaitTask = nil }
                    continue
                }
                if hermesSamplerRunID == id { hermesSamplerWaitTask = nil }
                // Recalculate because an accepted receipt may have retired the
                // last scope or changed only one candidate while we waited.
                continue
            }
            let start = dependencies.continuousNow()
            let initial = hermesDiscoveryPending
            let recoveryDue = initial || (hermesRecoveryNextDue.map { $0 <= start } ?? false)
            let revision = hermesHookRevision
            let discoveryRevision = hermesDiscoveryRevision
            let tickets = hermesHookReconciliation.beginRead(operationID: UUID(), now: start,
                pending: Set(hermesPendingReceipts.keys), blocked: hermesBlockedIdentities)
            guard recoveryDue || !tickets.isEmpty else { continue }
            if initial { hermesDiscoveryPending = false }
            hermesLastReadStart = start
            let result = await dependencies.read()
            guard !Task.isCancelled, !shutdownRequested, !isSystemSleeping,
                  epoch == hermesRecoveryGeneration, hermesSamplerRunID == id else { break }
            let completed = dependencies.continuousNow()
            if recoveryDue, discoveryRevision == hermesDiscoveryRevision {
                if revision == hermesHookRevision {
                    applyHermesRecoveryObservation(result.recovery, isFollowUp: !initial)
                } else if initial {
                    hermesRecoveredTasks = []
                    hermesRecoveryRefresh.reset()
                } else {
                    hermesRecoveryRefresh.superseded()
                    hermesRecoveredTasks = hermesRecoveryRefresh.visibleTasks
                }
                hermesRecoveryNextDue = hermesRecoveryRefresh.nextDelay.map { completed.advanced(by: .seconds($0)) }
            }
            let prior = hermesHookReconciliation.overlaidIdentities
            hermesHookReconciliation.apply(result.hook, tickets: tickets, rawSequences: hermesRawReceipts,
                pending: Set(hermesPendingReceipts.keys), blocked: hermesBlockedIdentities,
                epoch: epoch, now: completed)
            publishHermesTasks(silentlyRestoring: prior.union(hermesHookReconciliation.overlaidIdentities))
        }
    }

    private func invalidateHermesSampler(forSleep: Bool = false) {
        let hidden = hermesHookReconciliation.overlaidIdentities
        hermesRecoveryGeneration &+= 1
        if !forSleep { hermesHookPipelineGeneration &+= 1 }
        hermesRecoveryTask?.cancel()
        hermesSamplerWaitTask?.cancel()
        hermesRecoveryNextDue = nil
        hermesDiscoveryPending = false
        hermesRecoveredTasks = []
        hermesRecoveryRefresh.reset()
        if forSleep { hermesHookReconciliation.sleep() }
        else { hermesHookReconciliation.invalidate() }
        publishHermesTasks(silentlyRestoring: hidden)
    }

    private func startLocalHookPipeline() {
        guard !shutdownRequested else { return }
        invalidateCurrentOpenClawPluginActivity()
        lastLocalHookEventAt.removeAll()
        invalidateLocalHookReportingHealth()
        // One generic connector per registered agent — the registry is the
        // single source of truth for which agents exist.
        let connectors = Dictionary(uniqueKeysWithValues: LocalAgentRegistry.all.map {
            ($0.source, LocalAgentConnector(descriptor: $0))
        })
        localConnectors = connectors
        hermesConnectorPublication = 0
        let server = LocalHookServer(port: LocalHooksInstaller.defaultPort,
                                     buildReceiptAuthority: localHookBuildReceiptAuthority)
        localHookServer = server

        let precedingLifecycle = localHookStartTask
        localHookStartTask = Task { @MainActor [weak self] in
            await precedingLifecycle?.value
            guard let self,
                  !self.shutdownRequested,
                  self.localHookServer === server else { return }
            await server.start(
                agents: LocalAgentRegistry.all,
                actionAdmission: self.localActionAdmission,
                onActionRequest: { [weak self] request, ticket in
                    guard let self else { return nil }
                    return await self.awaitActionResponse(for: request, admissionTicket: ticket)
                },
                onStatusChange: { [weak self] status in
                    let boundary = Date.now
                    Task { @MainActor [weak self] in
                        guard let self, !self.shutdownRequested else { return }
                        self.applyLocalHookServiceStatus(status, receiptBoundary: boundary)
                    }
                }
            ) { [weak self] source, event in
                await self?.ingestLocalAgentEvent(source: source, event: event)
            }
            self.scheduleHermesDesktopRecovery()
        }
        startTerminalLivenessSweep()
        let sources = LocalAgentRegistry.all.map(\.source).joined(separator: ", ")
        IslandLogger.store.info("Local hook pipeline started (\(sources))")
    }

    /// Clear the old listener cycle's evidence without dropping a new receipt
    /// that arrived while this status callback waited for the main actor.
    internal func applyLocalHookServiceStatus(
        _ status: LocalHookServiceStatus,
        receiptBoundary: Date
    ) {
        guard !shutdownRequested else { return }
        localHookServiceStatus = status
        // Status callbacks may be delayed or reordered. Only a revoked
        // receipt is cleared; an older callback cannot erase its successor.
        if currentOpenClawPluginReceipt?.isCurrent == false {
            currentOpenClawPluginReceipt = nil
        }
        guard status != .listening else { return }
        invalidateHermesSampler()
        lastLocalHookEventAt = lastLocalHookEventAt.filter { $0.value > receiptBoundary }
        invalidateLocalHookReportingHealth()
    }

    private func invalidateLocalHookReportingHealth() {
        localHookEvidenceGeneration &+= 1
        reportingHealth = nil
    }

    /// Keep the lifecycle half of a synchronous action Hook ordered before
    /// its decision queue. `LocalHookServer` awaits this method before it
    /// calls `onActionRequest`, preventing a late Waiting snapshot from
    /// overwriting the Running state restored after Allow/Deny.
    internal func ingestLocalAgentEvent(
        source: String,
        event: LocalAgentEvent
    ) async {
        guard !shutdownRequested else { return }
        guard source != "hermes" || hermesPluginStorageMutationID == nil else { return }
        guard source != "openclaw" || openClawPluginStorageMutationID == nil else { return }
        var openClawPipeline = openClawHookPipelineGeneration
        var admittedStorage: OpenClawStorageAdmission.Snapshot?
        if source == "openclaw" {
            guard !isSystemSleeping, !Task.isCancelled else { return }
            let configURL = openClawStorageConfigURL, inspector = openClawStorageVolumeInspector
            let candidate = await Task.detached(priority: .utility) {
                try? OpenClawStorageAdmission.captureActivity(event, configURL: configURL, volumeInspector: inspector)
            }.value
            guard !Task.isCancelled, !shutdownRequested, !isSystemSleeping,
                  openClawPluginStorageMutationID == nil,
                  openClawHookPipelineGeneration == openClawPipeline else { candidate?.revoke(); return }
            guard let candidate else {
                // An old loaded generation must not revoke a newer valid
                // receipt merely by delivering a delayed event.
                await revalidateOpenClawPluginActivity()
                return
            }
            if let existing = openClawActivityStorage, existing.isCurrent,
               existing.fingerprint == candidate.fingerprint, existing.loaded == candidate.loaded,
               existing.permitsLoadedReceipt || !candidate.permitsLoadedReceipt {
                admittedStorage = existing
            } else {
                if let existing = openClawActivityStorage,
                   existing.fingerprint != candidate.fingerprint || existing.loaded != candidate.loaded {
                    withdrawOpenClawStorageAuthority()
                    openClawPipeline = openClawHookPipelineGeneration
                }
                openClawActivityStorage?.revoke()
                openClawActivityStorage = candidate
                admittedStorage = candidate
                monitorOpenClawStorage(candidate)
            }
        }
        // After read-only preparation, admission and receipt commit contain
        // no await. The permit also observes synchronous snapshot revocation.
        if let permit = LocalHookBuildReceiptContext.current?.admit(source: source, event: event,
            authority: localHookBuildReceiptAuthority, storage: admittedStorage), currentOpenClawPluginReceipt != permit {
            currentOpenClawPluginReceipt = permit
        }
        let hermesPipeline = hermesHookPipelineGeneration
        let hermesIdentity = source == "hermes" ? LocalAgentEvent.validSessionId(event.sessionId).map {
            TaskIdentity(source: source, id: $0)
        } : nil
        let rawTicket = UUID()
        if let identity = hermesIdentity {
            hermesRawReceiptCounter &+= 1
            hermesRawReceipts[identity] = hermesRawReceiptCounter
            hermesPendingReceipts[identity, default: []].insert(rawTicket)
            hermesHookReconciliation.receiveRaw(for: identity, sequence: hermesRawReceiptCounter)
        }
        defer {
            if let identity = hermesIdentity {
                hermesPendingReceipts[identity]?.remove(rawTicket)
                if hermesPendingReceipts[identity]?.isEmpty == true { hermesPendingReceipts.removeValue(forKey: identity) }
                pruneHermesReceiptFences()
                wakeHermesSampler()
            }
        }
        lastLocalHookEventAt[source] = .now
        invalidateLocalHookReportingHealth()
        if source == "hermes", case .ignored = event.action { return }
        if source == "codex", case .running = event.action,
           LocalAgentEvent.validSessionId(event.sessionId) != nil {
            codexQuestions.observeCompletionTurnBoundary(conversationID: event.sessionId, turnID: nil)
            let identity = TaskIdentity(source: source, id: event.sessionId)
            if codexChecklistHookBoundaries[identity] != nil
                || codexChecklistHookBoundaries.count < Self.maximumChecklistHookBoundaries {
                codexChecklistHookBoundaries[identity] = .now
            }
            codexTaskChecklists.removeValue(forKey: identity)
            refreshCodexTaskChecklists()
        }
        if source == "hermes" {
            hermesHookRevision &+= 1
            // Other actionable events replace recovery when their connector
            // row arrives. Ignored smart approvals must not erase recovery.
            if case .sessionEnd = event.action {
                hermesRecoveredTasks.removeAll { $0.id == event.sessionId }
                hermesRecoveryRefresh.retire([event.sessionId])
                if !hermesRecoveryRefresh.hasCandidates { hermesRecoveryNextDue = nil }
                publishHermesTasks()
            }
        }
        if source == "codex", case .sessionEnd = event.action {
            codexQuestions.observeCompletionTurnBoundary(conversationID: event.sessionId, turnID: nil)
            let now = Date.now
            codexEndedSessions = codexEndedSessions.filter { now.timeIntervalSince($0.value) < 7_200 }
            codexEndedSessions[event.sessionId] = now
            if codexEndedSessions.count > 256,
               let oldest = codexEndedSessions.min(by: { $0.value < $1.value })?.key {
                codexEndedSessions.removeValue(forKey: oldest)
            }
            Self.rememberCodexBoundary(now, for: TaskIdentity(source: source, id: event.sessionId),
                in: &codexRunningHookBoundaries)
        }
        // Look up through the stored map (not a closure capture) so the
        // store's property is the single owner and a future pipeline restart
        // can swap connectors safely.
        guard let connector = localConnectors[source] else { return }

        // A session that moves on leaves its earlier receipts behind; one
        // that ends or stops while a request waits leaves a new one.
        let eventIdentity = TaskIdentity(source: source, id: event.sessionId)
        switch event.action {
        case .completed, .failed, .sessionEnd:
            dropLapsedActionRequests(for: eventIdentity)
            if source != "hermes" {
                cancelActionRequests(for: eventIdentity,
                                     lapse: AgentActionRequestLapse.Reason(ending: event.action))
            }
        case .running:
            dropLapsedActionRequests(for: eventIdentity)
        case .waiting, .ignored:
            break
        }

        if source == "hermes" {
            #if DEBUG
            await beforeHermesConnectorApplyForTesting?(event)
            #endif
            guard hermesPipeline == hermesHookPipelineGeneration, !shutdownRequested else { return }
            let receipt = await connector.applyWithReceipt(event, context: hermesPipeline)
            #if DEBUG
            await afterHermesConnectorApplyForTesting?(event)
            #endif
            guard !shutdownRequested, hermesPipeline == hermesHookPipelineGeneration,
                  localConnectors[source] === connector else { return }
            if let identity = hermesIdentity {
                hermesPendingReceipts[identity]?.remove(rawTicket)
                if hermesPendingReceipts[identity]?.isEmpty == true { hermesPendingReceipts.removeValue(forKey: identity) }
                if receipt.acceptedMutation {
                    switch event.action {
                    case .completed, .failed, .sessionEnd:
                        cancelActionRequests(for: identity, lapse: AgentActionRequestLapse.Reason(ending: event.action))
                    case .running, .waiting, .ignored: break
                    }
                }
            }
            await applyHermesReceipt(receipt)
        } else if source == "openclaw", let storage = admittedStorage {
            let receipt = await connector.applyWithReceipt(event, context: openClawPipeline)
            #if DEBUG
            await afterOpenClawConnectorApplyForTesting?()
            #endif
            guard !shutdownRequested, !isSystemSleeping, openClawPluginStorageMutationID == nil,
                  openClawHookPipelineGeneration == openClawPipeline,
                  openClawActivityStorage === storage, localConnectors[source] === connector else { return }
            let valid = await Task.detached(priority: .utility) {
                do { try storage.validate(); return true } catch { return false }
            }.value
            guard !shutdownRequested, !isSystemSleeping, openClawPluginStorageMutationID == nil,
                  openClawHookPipelineGeneration == openClawPipeline,
                  openClawActivityStorage === storage, localConnectors[source] === connector else { return }
            guard valid else { withdrawOpenClawStorageAuthority(); return }
            guard receipt.publicationRevision > openClawConnectorPublication else { return }
            openClawConnectorPublication = receipt.publicationRevision
            await applyLocalSnapshot(source: source, receipt.tasks)
        } else {
            let receipt = await connector.applyWithReceipt(event)
            guard !shutdownRequested, localConnectors[source] === connector else { return }
            let now = Date.now
            if receipt.isActivityRefresh {
                // Tool-call bursts only swap the display activity. Pace them so
                // the island repaints (and history is rewritten) at most a few
                // times per second while still ending on the latest tool.
                switch localActivityThrottle.activityRefresh(source: source, now: now) {
                case .pending:
                    return
                case .schedule(let flushAt):
                    scheduleLocalActivityFlush(source: source, connector: connector, at: flushAt)
                    return
                case .publishNow:
                    break
                }
            } else {
                cancelLocalActivityFlush(source: source)
                localActivityThrottle.didPublish(source: source, now: now)
            }
            await applyLocalSnapshot(source: source, receipt.tasks)
        }
        if source == "hermes" {
            if case .waiting = event.action { refreshHermesNativeApprovals(waitingFor: event.sessionId) }
            else { refreshHermesNativeApprovals() }
        }
        if source == "openclaw" { refreshOpenClawNativeApprovals() }
    }

    /// Trailing edge of `LocalActivityPublishThrottle`: republish the
    /// connector's current snapshot once the window closes, unless a status
    /// change already published it.
    private func scheduleLocalActivityFlush(
        source: String, connector: LocalAgentConnector, at flushAt: Date
    ) {
        cancelLocalActivityFlush(source: source)
        localActivityFlushTasks[source] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(0, flushAt.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self, !self.shutdownRequested,
                  self.localConnectors[source] === connector else { return }
            self.localActivityFlushTasks[source] = nil
            self.localActivityThrottle.didPublish(source: source, now: .now)
            guard let snapshot = try? await connector.fetchTasks(),
                  !Task.isCancelled, !self.shutdownRequested,
                  self.localConnectors[source] === connector else { return }
            await self.applyLocalSnapshot(source: source, snapshot)
        }
    }

    private func cancelLocalActivityFlush(source: String) {
        localActivityFlushTasks[source]?.cancel()
        localActivityFlushTasks[source] = nil
    }

    private func cancelAllLocalActivityFlushes() {
        for task in localActivityFlushTasks.values { task.cancel() }
        localActivityFlushTasks = [:]
        localActivityThrottle = LocalActivityPublishThrottle()
    }

    // MARK: - Terminal liveness

    /// Hook-only terminal Agents whose missing session end has no other
    /// witness. Codex reconciles against its own session log; Hermes and
    /// OpenClaw report through native observers rather than a terminal.
    static let terminalLivenessSources: Set<String> = Set(
        LocalAgentRegistry.all.filter(\.usesTerminalFallback).map(\.source)
    ).subtracting(["codex", "hermes", "openclaw"])
    /// How often live terminal sessions are checked.
    static let terminalLivenessInterval: TimeInterval = 30
    /// A session must have been silent this long before its terminal is
    /// consulted; one that is still sending events is alive by definition.
    static let terminalLivenessQuietPeriod: TimeInterval = 45
    /// Consecutive vacant verdicts required, one interval apart, so a
    /// terminal caught between two commands is never mistaken for an exit.
    static let terminalLivenessRequiredStrikes = 2

    private func startTerminalLivenessSweep() {
        terminalLivenessTask?.cancel()
        vacantTerminalStrikes = [:]
        terminalLivenessTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(Self.terminalLivenessInterval), tolerance: .seconds(10))
                } catch { return }
                guard let self, !self.shutdownRequested else { return }
                await self.sweepVacantTerminals()
            }
        }
    }

    private func stopTerminalLivenessSweep() {
        terminalLivenessTask?.cancel()
        terminalLivenessTask = nil
        vacantTerminalStrikes = [:]
    }

    /// End live sessions whose Agent is gone: it was killed, crashed, or
    /// its tab was closed, and the session-end event that should have
    /// removed the card never came. The session ends the way that event
    /// would have ended it, including withdrawing any request still waiting
    /// on it.
    ///
    /// Two things count as the Agent being gone. A terminal with nothing
    /// left but a shell, unless the Agent's process is still alive. And,
    /// whatever the terminal shows, the exit of the Agent's own process
    /// when that process is an established witness: a terminal that still
    /// runs a prompt helper, or something the user started afterwards,
    /// says nothing about an Agent that was killed in it. Anything short of
    /// two consecutive such findings on an untouched session leaves it
    /// alone, and a question the kernel did not answer is never a finding.
    internal func sweepVacantTerminals(
        now: Date = .now,
        verdict: @escaping @Sendable (String) -> TerminalSessionLiveness.Verdict = TerminalSessionLiveness.verdict(forTTY:),
        agentState: @escaping @Sendable (AgentProcessIdentity) -> AgentProcessWitness.State = AgentProcessWitness.state(of:)
    ) async {
        guard !shutdownRequested, !isSystemSleeping else { return }
        guard tasks.contains(where: { task in
            Self.terminalLivenessSources.contains(task.source)
                && (task.status == .running || task.status == .waiting)
                && task.jumpContext?.tty != nil
        }) else {
            vacantTerminalStrikes = [:]
            return
        }
        var stillVacant: Set<TaskIdentity> = []
        for source in Self.terminalLivenessSources.sorted() {
            guard let connector = localConnectors[source] else { continue }
            let candidates = await connector.terminalLivenessCandidates(
                now: now, quietFor: Self.terminalLivenessQuietPeriod
            )
            guard !candidates.isEmpty else { continue }
            let readings = await Task.detached(priority: .utility) {
                candidates.map { candidate -> LivenessReading in
                    let agent = candidate.agentProcess.map(agentState)
                    // Many Agents send no hook while a turn runs, so their
                    // last hook finds the process still young. Seen alive
                    // here at an age no helper reaches, it is established
                    // all the same.
                    let lasted = agent == .alive && !candidate.agentProcessIsEstablished
                        && candidate.agentProcess.map { AgentProcessWitness.isEstablished($0, reportedAt: now) } == true
                    return LivenessReading(
                        agentIsGone: TaskStore.agentIsGone(
                            terminal: verdict(candidate.tty),
                            agent: agent,
                            agentIsEstablished: candidate.agentProcessIsEstablished
                        ),
                        established: lasted ? candidate.agentProcess : nil
                    )
                }
            }.value
            guard !shutdownRequested, !isSystemSleeping, localConnectors[source] === connector else { return }
            for (candidate, reading) in zip(candidates, readings) {
                if let process = reading.established {
                    await connector.establishAgentProcess(id: candidate.id, process)
                }
            }
            guard !shutdownRequested, !isSystemSleeping, localConnectors[source] === connector else { return }
            for (candidate, reading) in zip(candidates, readings) where reading.agentIsGone {
                let identity = TaskIdentity(source: source, id: candidate.id)
                // Only findings about the same untouched session add up.
                let earlier = vacantTerminalStrikes[identity]
                let strikes = (earlier?.observedUpdatedAt == candidate.updatedAt ? earlier?.count ?? 0 : 0) + 1
                guard strikes >= Self.terminalLivenessRequiredStrikes else {
                    vacantTerminalStrikes[identity] = LivenessStrikes(count: strikes,
                                                                      observedUpdatedAt: candidate.updatedAt)
                    stillVacant.insert(identity)
                    continue
                }
                guard let receipt = await connector.endSessionWithVacantTerminal(
                    id: candidate.id, observedUpdatedAt: candidate.updatedAt, now: now
                ) else { continue }
                guard !shutdownRequested, localConnectors[source] === connector else { return }
                cancelActionRequests(for: identity, lapse: .sessionEnded)
                cancelLocalActivityFlush(source: source)
                localActivityThrottle.didPublish(source: source, now: .now)
                IslandLogger.store.info("Ended a session whose Agent is gone")
                await applyLocalSnapshot(source: source, receipt.tasks)
            }
        }
        // A session that was alive, unknown, touched or removed this round
        // starts its count again.
        vacantTerminalStrikes = vacantTerminalStrikes.filter { stillVacant.contains($0.key) }
    }

    /// One reading of one quiet session. `agent` is `nil` when the session
    /// reported no process.
    nonisolated static func agentIsGone(
        terminal: TerminalSessionLiveness.Verdict,
        agent: AgentProcessWitness.State?,
        agentIsEstablished: Bool
    ) -> Bool {
        if terminal == .vacant {
            // An Agent that outlived its terminal (disowned, or ignoring
            // the hangup) is still a live session, and one the kernel
            // would not answer about may be.
            return agent == nil || agent == .gone
        }
        // The terminal is in use or cannot be read. Only the Agent's own
        // process having exited says the session is over, and only a
        // process known to be the Agent's.
        return agentIsEstablished && agent == .gone
    }

    // MARK: - Service lifecycle

    private func startServices(
        client: any ManusServiceClientProtocol
    ) async throws {
        let previousServices = detachManusServices()
        let serviceGeneration = manusServiceGeneration
        await stopDetachedManusServices(previousServices)
        guard serviceGeneration == manusServiceGeneration else { return }

        let connector = ManusConnector(serviceClient: client)
        connectors = [connector]
        let webhookPreferences = manusDependencies.webhookPreferencesSuiteName
            .flatMap { UserDefaults(suiteName: $0) }
        // Even polling-only mode must retain a credential-backed cleanup owner.
        // A prior crash or failed delete can leave persisted webhook IDs that
        // must be removed before Disconnect is allowed to release the key.
        tunnelManager = TunnelManager(
            client: client,
            server: CleanupOnlyWebhookServer(),
            preferences: TunnelPreferencesHandle(webhookPreferences)
        )

        // The official v2 protocol is implemented, but public exposure stays
        // code-gated until a real account has passed registration, signed test
        // delivery, event delivery, and deletion. When enabled, trust material
        // comes only from Manus' authenticated hard-coded v2 endpoint.
        let trustAnchor: String?
        if ManusRealtimeTrust.liveV2AcceptanceComplete {
            do {
                trustAnchor = try await client.webhookPublicKey()
            } catch {
                trustAnchor = nil
                IslandLogger.store.warning("Manus webhook trust fetch failed")
            }
        } else {
            trustAnchor = nil
        }
        guard serviceGeneration == manusServiceGeneration else { return }

        if let trustAnchor,
           let server = WebhookServer(signaturePublicKeyPEM: trustAnchor) {
            let tunnel = TunnelManager(
                client: client,
                server: server,
                preferences: TunnelPreferencesHandle(webhookPreferences)
            )
            tunnelManager = tunnel

            do {
                try await tunnel.start(
                    onEvent: { [weak self] event in
                        Task { @MainActor [weak self] in
                            await self?.ingestManusWebhookEvent(
                                event,
                                serviceGeneration: serviceGeneration
                            )
                        }
                    },
                    onRealtimeUnavailable: { [weak self] in
                        await self?.handleManusRealtimeUnavailable(
                            serviceGeneration: serviceGeneration
                        )
                    }
                )
                guard serviceGeneration == manusServiceGeneration else {
                    try? await tunnel.stop()
                    return
                }
                pollingOnlyReason = nil
                connectionStatus = .connected
                IslandLogger.store.info("Services started (verified realtime + polling fallback)")
            } catch TunnelError.tooManyRestarts {
                try? await tunnel.stop()
                guard serviceGeneration == manusServiceGeneration else { return }
                IslandLogger.store.warning("Realtime unavailable — falling back to secure polling")
                enterPollingOnly(reason: ManusRealtimeTrust.pollingOnlyReason)
            } catch {
                try? await tunnel.stop()
                guard serviceGeneration == manusServiceGeneration else { return }
                IslandLogger.store.warning("Realtime start failed — secure polling only")
                enterPollingOnly(reason: ManusRealtimeTrust.pollingOnlyReason)
            }
        } else {
            enterPollingOnly(reason: ManusRealtimeTrust.pollingOnlyReason)
            IslandLogger.store.notice("Manus realtime disabled: live v2 acceptance incomplete")
        }

        // Always start polling (as primary in degraded mode, as fallback otherwise)
        guard serviceGeneration == manusServiceGeneration else { return }
        let poller = PollingFallback(connector: connector)
        pollingFallback = poller
        await poller.start(
            onSnapshot: { [weak self] snapshot in
                await self?.applyManusPollingSnapshot(
                    snapshot,
                    serviceGeneration: serviceGeneration
                )
            },
            onNetworkError: { [weak self] in
                await self?.handleManusPollingNetworkError(
                    serviceGeneration: serviceGeneration
                )
            },
            onNetworkRestored: { [weak self] in
                await self?.handleManusPollingNetworkRestored(
                    serviceGeneration: serviceGeneration
                )
            },
            onUnauthorized: { [weak self] in
                await self?.handleManusPollingUnauthorized(
                    serviceGeneration: serviceGeneration
                )
            }
        )
    }

    private func ingestManusWebhookEvent(
        _ event: WebhookPayload,
        serviceGeneration: UInt64
    ) async {
        guard serviceGeneration == manusServiceGeneration else { return }
        await ingestWebhookEvent(event)
    }

    private func applyManusPollingSnapshot(
        _ snapshot: [AgentTask],
        serviceGeneration: UInt64
    ) async {
        guard serviceGeneration == manusServiceGeneration else { return }
        await applyPollingSnapshot(snapshot)
    }

    private func handleManusPollingNetworkError(serviceGeneration: UInt64) {
        guard serviceGeneration == manusServiceGeneration else { return }
        switch connectionStatus {
        case .connected, .degraded:
            connectionStatus = .reconnecting
            IslandLogger.store.warning("Network lost — status: reconnecting")
        case .disconnected, .reconnecting:
            break
        }
    }

    private func handleManusPollingNetworkRestored(serviceGeneration: UInt64) {
        guard serviceGeneration == manusServiceGeneration else { return }
        connectionStatus = restoredManusConnectionStatus
        IslandLogger.store.info("Manus network connection restored")
    }

    private func handleManusPollingUnauthorized(serviceGeneration: UInt64) async {
        guard serviceGeneration == manusServiceGeneration else { return }
        manusServiceGeneration &+= 1
        apiKeyStatus = .invalid
        connectionStatus = .disconnected
        pollingOnlyReason = nil
        pollingFallback = nil
        connectors = []
        let tunnel = tunnelManager
        tunnelManager = nil
        IslandLogger.store.warning("Manus authorization expired — reconnect required")
        try? await tunnel?.stop()
    }

    private func enterPollingOnly(reason: String) {
        pollingOnlyReason = reason
        connectionStatus = .degraded(reason: reason)
    }

    /// A live cloudflared child is not a realtime connection unless its
    /// webhook registration is also live. Heartbeat failures arrive here and
    /// permanently downgrade this service generation until the user performs
    /// an explicit reconnect.
    private func handleManusRealtimeUnavailable(serviceGeneration: UInt64) async {
        guard serviceGeneration == manusServiceGeneration,
              let tunnel = tunnelManager else { return }
        enterPollingOnly(reason: ManusRealtimeTrust.pollingOnlyReason)
        IslandLogger.store.warning("Manus realtime unavailable — secure polling only")
        try? await tunnel.stop()
    }

    private var restoredManusConnectionStatus: ConnectionStatus {
        ManusConnectionStatusPolicy.restoredStatus(
            pollingOnlyReason: pollingOnlyReason
        )
    }

    private struct DetachedManusServices: Sendable {
        let poller: PollingFallback?
        let tunnel: (any ManusTunnelLifecycleProtocol)?
    }

    /// Invalidate callbacks and detach owned resources synchronously before
    /// any cleanup await. A newer configure operation can therefore never
    /// inherit or overwrite an older manager/poller reference.
    private func detachManusServices() -> DetachedManusServices {
        manusServiceGeneration &+= 1
        let services = DetachedManusServices(
            poller: pollingFallback,
            tunnel: tunnelManager
        )
        pollingFallback = nil
        tunnelManager = nil
        connectors = []
        pollingOnlyReason = nil
        return services
    }

    private func stopDetachedManusServices(
        _ services: DetachedManusServices
    ) async {
        await services.poller?.stop()
        try? await services.tunnel?.stop()
    }

    // MARK: - Sleep / wake

    /// Begin the system-sleep half of the lifecycle without blocking AppKit's
    /// notification callback. The retained task is the ordering barrier for
    /// the next wake; it is intentionally not detached or fire-and-forget.
    internal func handleSystemWillSleep() {
        guard !shutdownRequested else { return }
        isSystemSleeping = true
        localActionAdmission.withdraw()
        cancelTaskNavigation()
        suspendHermesNativeApprovals()
        withdrawOpenClawStorageAuthority()
        codexDesktopQuestions?.stop()
        codexQuestions.setDesktopRunningScope([])
        codexDesktopRunningProofChanged()
        systemPowerGeneration &+= 1
        invalidateHermesSampler(forSleep: true)
        cancelAllActionRequests()
        connectionStatus = .disconnected

        if manusSleepSuspension == nil {
            let tunnel = tunnelManager
            manusSleepSuspension = ManusSleepSuspension(
                id: UUID(),
                task: Task {
                    await tunnel?.suspend()
                }
            )
        }
        IslandLogger.store.info("System going to sleep")
    }

    /// Recover local and Manus services only after the matching suspend has
    /// completed. A newer sleep/shutdown invalidates every result across each
    /// await, and a duplicate wake without a pending sleep is a no-op for the
    /// public tunnel so it cannot consume the restart budget.
    internal func handleSystemDidWake() async {
        guard !shutdownRequested else { return }
        isSystemSleeping = false
        localActionAdmission.resume()
        refreshHermesNativeApprovals()
        refreshOpenClawNativeApprovals()
        startCodexDesktopQuestions()
        let localRecoveryPowerGeneration = systemPowerGeneration
        IslandLogger.store.info("System woke — health-checking services")

        // Local pipeline recovery is independently idempotent and remains
        // useful for a stray wake notification even without Manus configured.
        await localHookServer?.ensureRunning()
        guard !shutdownRequested, !isSystemSleeping,
              localRecoveryPowerGeneration == systemPowerGeneration else { return }
        hermesHookReconciliation.wake(epoch: hermesRecoveryGeneration, rawSequences: hermesRawReceipts,
            canEnroll: canReconcileHermesHook, now: hermesRecoveryDependencies.continuousNow())
        scheduleHermesDesktopRecovery()

        guard let pendingSuspension = manusSleepSuspension else { return }
        systemPowerGeneration &+= 1
        let wakeGeneration = systemPowerGeneration
        await pendingSuspension.task.value
        guard wakeGeneration == systemPowerGeneration,
              manusSleepSuspension?.id == pendingSuspension.id else { return }
        manusSleepSuspension = nil

        // Manus side only applies when services are configured.
        guard tunnelManager != nil || !connectors.isEmpty else { return }
        let serviceGeneration = manusServiceGeneration
        connectionStatus = .reconnecting

        // Polling-only mode must not create or restart a public tunnel.
        if pollingOnlyReason == nil,
           let tunnel = tunnelManager {
            do {
                try await tunnel.handleSleepWake()
            } catch {
                guard wakeGeneration == systemPowerGeneration else { return }
                IslandLogger.store.warning(
                    "Manus realtime wake recovery failed — secure polling only"
                )
                await handleManusRealtimeUnavailable(
                    serviceGeneration: serviceGeneration
                )
            }
        }

        guard wakeGeneration == systemPowerGeneration,
              serviceGeneration == manusServiceGeneration else { return }

        // Immediate poll to sync state.
        if let connector = connectors.first {
            do {
                let snapshot = try await connector.fetchTasks()
                guard wakeGeneration == systemPowerGeneration,
                      serviceGeneration == manusServiceGeneration else { return }
                await applyManusPollingSnapshot(
                    snapshot,
                    serviceGeneration: serviceGeneration
                )
                guard wakeGeneration == systemPowerGeneration,
                      serviceGeneration == manusServiceGeneration else { return }
                connectionStatus = restoredManusConnectionStatus
            } catch ManusError.unauthorized {
                guard wakeGeneration == systemPowerGeneration else { return }
                await handleManusPollingUnauthorized(
                    serviceGeneration: serviceGeneration
                )
            } catch {
                if wakeGeneration == systemPowerGeneration,
                   serviceGeneration == manusServiceGeneration {
                    IslandLogger.store.error("Post-wake Manus poll failed")
                }
            }
        }
    }

    private func registerSleepWakeObservers() {
        guard !shutdownRequested else { return }
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemWillSleep()
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.handleSystemDidWake()
            }
        }

        // Only the bundle identifier of the app that quit or launched is
        // read, to end the sessions that lived in it (`HostAppExitPolicy`).
        appTerminateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let bundle = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                .bundleIdentifier
            Task { @MainActor [weak self] in
                if let bundle { self?.hostApplicationDidTerminate(bundleIdentifier: bundle) }
            }
        }
        appLaunchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let bundle = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                .bundleIdentifier
            Task { @MainActor [weak self] in
                if let bundle { self?.hostApplicationDidLaunch(bundleIdentifier: bundle) }
            }
        }
    }

    // MARK: - Host app exit

    nonisolated static func isApplicationRunning(_ bundleIdentifier: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
    }

    /// An app quit. If it is still gone after the grace period, the sessions
    /// that lived in it end. Only apps that host a session are waited on.
    internal func hostApplicationDidTerminate(
        bundleIdentifier: String,
        gracePeriod: TimeInterval = HostAppExitPolicy.gracePeriod,
        isRunning: @escaping @Sendable (String) -> Bool = TaskStore.isApplicationRunning
    ) {
        guard !shutdownRequested, hostsSessions(bundleIdentifier) else { return }
        hostExitTasks[bundleIdentifier]?.cancel()
        hostExitTasks[bundleIdentifier] = Task { @MainActor [weak self] in
            if gracePeriod > 0 {
                do { try await Task.sleep(for: .seconds(gracePeriod)) } catch { return }
            }
            guard let self, !Task.isCancelled, !self.shutdownRequested else { return }
            self.hostExitTasks[bundleIdentifier] = nil
            guard !isRunning(bundleIdentifier) else { return }
            await self.endSessions(hostedBy: bundleIdentifier)
        }
    }

    /// The check a quit left pending, so a caller can wait for it.
    internal func pendingHostExitCheck(for bundleIdentifier: String) -> Task<Void, Never>? {
        hostExitTasks[bundleIdentifier]
    }

    /// The app is back (a restart, an update): its sessions stay.
    internal func hostApplicationDidLaunch(bundleIdentifier: String) {
        hostExitTasks[bundleIdentifier]?.cancel()
        hostExitTasks[bundleIdentifier] = nil
    }

    private var pendingRequestIdentities: Set<TaskIdentity> {
        Set(pendingActionRequests.map(\.taskIdentity))
            .union(codexQuestions.nativeApprovals.map(\.taskIdentity))
    }

    private var codexDesktopSessionIDs: Set<String> {
        Set(codexSessionObservations.filter(\.isDesktopApp).map(\.task.id))
    }

    private func hostsSessions(_ bundleIdentifier: String) -> Bool {
        !HostAppExitPolicy.hookSessions(endedByExitOf: bundleIdentifier, tasks: tasks, pending: []).isEmpty
            || !HostAppExitPolicy.codexDesktopSessions(endedByExitOf: bundleIdentifier,
                desktopSessionIDs: codexDesktopSessionIDs, pending: []).isEmpty
    }

    /// End the sessions that lived in an app that quit, as their missing
    /// session-end events would have. A session with a request still
    /// waiting, and one an event touched in the meantime, are left alone.
    internal func endSessions(hostedBy bundleIdentifier: String, now: Date = .now) async {
        guard !shutdownRequested else { return }
        let pending = pendingRequestIdentities
        let hooked = HostAppExitPolicy.hookSessions(endedByExitOf: bundleIdentifier, tasks: tasks, pending: pending)
        for task in hooked where task.source != "codex" {
            guard let connector = localConnectors[task.source],
                  let receipt = await connector.endSessionWhoseHostQuit(
                      id: task.id, observedUpdatedAt: task.updatedAt, now: now)
            else { continue }
            guard !shutdownRequested, localConnectors[task.source] === connector else { return }
            cancelLocalActivityFlush(source: task.source)
            localActivityThrottle.didPublish(source: task.source, now: .now)
            IslandLogger.store.info("Ended a session whose host app quit")
            await applyLocalSnapshot(source: task.source, receipt.tasks)
        }

        let desktop = HostAppExitPolicy.codexDesktopSessions(endedByExitOf: bundleIdentifier,
            desktopSessionIDs: codexDesktopSessionIDs, pending: pending)
        guard !desktop.isEmpty, !shutdownRequested else { return }
        // As a Codex session-end Hook does: nothing the log recorded up to
        // now shows again; a record written later (the app is back and the
        // session goes on) does.
        codexEndedSessions = codexEndedSessions.filter { now.timeIntervalSince($0.value) < 7_200 }
        for id in desktop {
            codexEndedSessions[id] = now
            codexQuestions.observeCompletionTurnBoundary(conversationID: id, turnID: nil)
            Self.rememberCodexBoundary(now, for: TaskIdentity(source: "codex", id: id),
                in: &codexRunningHookBoundaries)
            if let connector = localConnectors["codex"],
               let row = codexHookSnapshot.first(where: { $0.id == id }),
               let receipt = await connector.endSessionWhoseHostQuit(
                   id: id, observedUpdatedAt: row.updatedAt, now: now) {
                guard !shutdownRequested else { return }
                await applyLocalSnapshot(source: "codex", receipt.tasks)
            }
        }
        while codexEndedSessions.count > 256,
              let oldest = codexEndedSessions.min(by: { $0.value < $1.value })?.key {
            codexEndedSessions.removeValue(forKey: oldest)
        }
        IslandLogger.store.info("Ended Codex desktop sessions whose app quit")
        await publishCodexSessions()
    }
}

#if DEBUG
extension TaskStore {
    /// Build an in-memory store with mock data for SwiftUI Previews and the
    /// Debug Sandbox. C-side only — S, please preserve this `#if DEBUG` block
    /// when replacing the stubs above.
    public static func mock(
        tasks: [AgentTask] = TaskStore.previewTasks,
        connection: ConnectionStatus = .connected,
        apiKey: APIKeyStatus = .valid
    ) -> TaskStore {
        // bootstrap: false — previews and unit tests must never bind the
        // hook server port or touch SQLite/Keychain.
        let store = TaskStore(bootstrap: false)
        store.tasks = tasks
        store.connectionStatus = connection
        store.apiKeyStatus = apiKey
        return store
    }

    /// In-memory hook ingestion for the named Agents: no listener, timer,
    /// installer or vendor process.
    internal static func localHookFixture(sources: [String]) -> TaskStore {
        let store = TaskStore(bootstrap: false)
        for source in sources {
            guard let descriptor = LocalAgentRegistry.descriptor(for: source) else { continue }
            store.localConnectors[source] = LocalAgentConnector(descriptor: descriptor)
        }
        return store
    }

    /// Manually driven synthetic reader fixture. It shares the production
    /// poll/publication path but never boots services, preferences or watches.
    internal static func codexSessionMonitorFixture(
        completionRecapsEnabled: Bool = true,
        taskChecklistsEnabled: Bool = true,
        localHooksEnabled: Bool = false
    ) -> TaskStore {
        let store = TaskStore(bootstrap: false)
        store.codexCompletionRecapsEnabled = completionRecapsEnabled
        store.codexTaskChecklistsEnabled = taskChecklistsEnabled
        if localHooksEnabled {
            // In-memory ingestion only; no listener, installer or vendor process.
            store.localConnectors["codex"] = LocalAgentConnector(descriptor: .codex)
        }
        return store
    }

    /// An injected socket fixture can exercise the real subscription/publication
    /// loop without booting preferences, filesystem watchers or vendor services.
    internal func attachCodexDesktopServiceForTesting(_ service: CodexDesktopQuestionService) {
        precondition(!permitsSessionMonitoring && codexDesktopQuestions == nil)
        codexDesktopQuestions = service
        service.updateTasks(tasks, continuityCandidates: codexContinuousRunningCandidates)
    }

    internal func setCodexContinuityFileWatchingForTesting(_ available: Bool) {
        precondition(!permitsSessionMonitoring)
        updateCodexContinuityFileWatching(available)
    }

    internal func pollCodexSessionMonitorForTesting(
        _ monitor: CodexSessionLogMonitor,
        now: Date,
        isInitialSnapshot: Bool = false,
        restoringBefore: Date,
        forceDiscovery: Bool = true,
        beforePublication: (@MainActor () async -> Void)? = nil
    ) async -> Bool {
        let precedingHook = beforeCodexSessionPublicationForTesting
        beforeCodexSessionPublicationForTesting = beforePublication
        defer { beforeCodexSessionPublicationForTesting = precedingHook }
        return await readAndPublishCodexSessionMonitor(monitor,
            generation: codexMonitorGeneration, now: now, forceDiscovery: forceDiscovery,
            isInitialSnapshot: isInitialSnapshot, restoringBefore: restoringBefore) != nil
    }

    /// Exact storage-maintenance harness: proves privacy deletion does not
    /// erase active in-memory sessions. Internal and DEBUG-only so production
    /// callers cannot swap the persistence actor.
    internal static func maintenanceTestStore(
        sqliteStore: SQLiteStore,
        tasks: [AgentTask],
        beforeCodexHistoryWrite: (@MainActor (UInt64) async -> Void)? = nil
    ) -> TaskStore {
        let store = TaskStore(bootstrap: false)
        store.sqliteStore = sqliteStore
        store.tasks = tasks
        store.beforeCodexHistoryWriteForTesting = beforeCodexHistoryWrite
        return store
    }

    /// Inert Launch Services boundary for destination-policy attack tests.
    /// Production construction cannot replace the opener.
    internal static func destinationTestStore(
        tasks: [AgentTask],
        taskNavigation: TaskNavigationDependencies? = nil,
        openDestination: @escaping (URL) -> Bool
    ) -> TaskStore {
        let store = TaskStore(
            bootstrap: false,
            openDestination: openDestination,
            taskNavigation: taskNavigation ?? .inert
        )
        store.tasks = tasks
        return store
    }

    // MARK: - Debug Sandbox mutators (CLAUDE_CLIENT.md §6 task 10)
    //
    // The Debug Sandbox window drives `TaskStore.shared` directly so we can
    // exercise every UI path without Manus. These live in this file because
    // `tasks` / `connectionStatus` are `private(set)` — only same-file
    // extensions can mutate them, which is also exactly what we want: the
    // production setter contract stays untouched, the debug write surface
    // is physically scoped to one #if DEBUG block in one file.
    //
    // Naming: prefixed `debug…` so call sites read like sandbox plumbing,
    // not real domain logic. Production code MUST NOT call these.

    /// Visual and assistive-technology QA often pauses between a screenshot,
    /// an AX-tree read, and the next action. Use the model's validated
    /// two-minute ceiling in DEBUG without changing the 90-second production
    /// fallback contract or bypassing the bounded request invariant.
    private static let debugActionTimeout: TimeInterval = AgentActionRequest.maximumTimeout

    /// Replace the entire task list. Triggers an Observation update so
    /// every view bound to `tasks` re-renders (bar count, panel list).
    /// Routed through the transition funnel so `onTaskTransition` fires —
    /// the Debug Sandbox is how B tests notifications (contract v1.4.0).
    public func debugSetTasks(_ tasks: [AgentTask]) {
        setTasks(tasks)
    }

    /// Append a single task. Used by the "+ Running / + Waiting / …" row.
    public func debugAppend(_ task: AgentTask) {
        setTasks(tasks + [task])
    }

    /// Drop every task — also exercises the empty-state rendering path.
    public func debugClearTasks() {
        cancelAllActionRequests()
        setTasks([])
    }

    /// Exercise the real synchronous approval queue from the Debug Sandbox.
    /// The request is resolved by the same Allow/Deny buttons production
    /// Codex traffic uses; no preview-only UI path is involved.
    public func debugSpawnApprovalRequest() {
        let sessionID = "dbg-approval-\(UUID().uuidString.prefix(6))"
        let now = Date.now
        let task = AgentTask(
            id: sessionID,
            source: "codex",
            title: "DevLand release check",
            status: .waiting,
            currentPhase: "Needs approval",
            createdAt: now,
            updatedAt: now,
            taskURL: "file:///Users/dev/DevLand",
            waitingMessage: "Approval needed: Bash"
        )
        debugAppend(task)

        let request = AgentActionRequest(
            source: "codex",
            sessionId: sessionID,
            kind: .permission,
            title: "Approve Bash",
            message: "Codex wants to inspect the release working tree.",
            detail: "git status --short && swift test",
            timeout: Self.debugActionTimeout
        )
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.awaitActionDecision(for: request)
        }
    }

    /// Exercise the production AskUserQuestion queue and progressive answer
    /// UI without spending Claude tokens or depending on a live CLI session.
    public func debugSpawnQuestionRequest() {
        let sessionID = "dbg-question-\(UUID().uuidString.prefix(6))"
        let now = Date.now
        debugAppend(AgentTask(
            id: sessionID,
            source: "claude-code",
            title: "Dev Island interaction review",
            status: .running,
            currentPhase: "Thinking",
            createdAt: now,
            updatedAt: now,
            taskURL: "file:///Users/dev/DevLand"
        ))

        let request = AgentActionRequest(
            source: "claude-code",
            sessionId: sessionID,
            kind: .question,
            title: "Claude Code needs input",
            message: "Answer two questions to continue.",
            questions: [
                AgentQuestion(
                    question: "Which surface should own approvals?",
                    header: "Surface",
                    options: [
                        AgentQuestionOption(
                            label: "Dev Island",
                            description: "Stay in the compact island workflow"
                        ),
                        AgentQuestionOption(
                            label: "Terminal",
                            description: "Return to Claude Code for every prompt"
                        ),
                    ]
                ),
                AgentQuestion(
                    question: "Which verification should run?",
                    header: "Checks",
                    options: [
                        AgentQuestionOption(label: "Unit tests"),
                        AgentQuestionOption(label: "Launch smoke"),
                        AgentQuestionOption(label: "Visual review"),
                    ],
                    allowsMultipleSelection: true
                ),
            ],
            timeout: Self.debugActionTimeout
        )
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.awaitActionResponse(for: request)
        }
    }

    /// Exercise the production ExitPlanMode queue and Markdown surface
    /// without changing the user's Claude Code hooks or starting a session.
    public func debugSpawnPlanReview() {
        let sessionID = "dbg-plan-\(UUID().uuidString.prefix(6))"
        let now = Date.now
        debugAppend(AgentTask(
            id: sessionID,
            source: "claude-code",
            title: "Dev Island plan review",
            status: .running,
            currentPhase: "Planning",
            createdAt: now,
            updatedAt: now,
            taskURL: "file:///Users/dev/DevLand"
        ))

        let markdown = """
        ## Refine the attention flow

        1. Keep **approval requests** ahead of completed and running sessions.
        2. Preserve stable ordering inside the same priority tier.
        3. Verify keyboard focus, VoiceOver order, and Reduce Motion.

        ```swift
        priority = attention > completed > running > idle
        ```
        """
        let input: [String: Any] = [
            "plan": markdown,
            "planFilePath": "/Users/dev/.claude/plans/dev-island-attention.md",
        ]
        guard let inputJSON = try? JSONSerialization.data(
            withJSONObject: input,
            options: [.sortedKeys, .withoutEscapingSlashes]
        ),
              let review = AgentPlanReview(
                markdown: markdown,
                originalInputJSON: inputJSON
              ) else { return }

        let request = AgentActionRequest(
            source: "claude-code",
            sessionId: sessionID,
            kind: .planReview,
            title: "Review Claude Code plan",
            message: "Claude Code is ready to begin implementation.",
            planReview: review,
            timeout: Self.debugActionTimeout
        )
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.awaitActionResponse(for: request)
        }
    }

    /// Override the connection-status indicator (header dot + any future
    /// degraded-bar visuals).
    public func debugSetConnectionStatus(_ status: ConnectionStatus) {
        self.connectionStatus = status
    }

    /// Spawn a synthetic task in the given status with sensible defaults
    /// for the fields the sandbox doesn't care about. Returns the task so
    /// callers can mutate it further if they ever want to.
    @discardableResult
    public func debugSpawn(status: TaskStatus, title: String? = nil) -> AgentTask {
        let now = Date()
        let task = AgentTask(
            id: "dbg-\(UUID().uuidString.prefix(6))",
            source: "debug",
            title: title ?? Self.debugDefaultTitle(for: status),
            status: status,
            currentPhase: Self.debugDefaultPhase(for: status),
            createdAt: now,
            updatedAt: now,
            taskURL: "https://example.invalid/debug",
            waitingMessage: status == .waiting
                ? "Sandbox-injected waiting prompt"
                : nil
        )
        debugAppend(task)
        return task
    }

    private static func debugDefaultTitle(for status: TaskStatus) -> String {
        switch status {
        case .running:   return "Sandbox running task"
        case .waiting:   return "Sandbox waiting task"
        case .completed: return "Sandbox completed task"
        case .failed:    return "Sandbox failed task"
        }
    }

    private static func debugDefaultPhase(for status: TaskStatus) -> String? {
        switch status {
        case .running:   return "Doing fake work"
        case .waiting:   return "Awaiting fake input"
        case .completed: return nil
        case .failed:    return nil
        }
    }

    public static let previewTasks: [AgentTask] = [
        AgentTask(
            id: "t1",
            source: "manus",
            title: "Research competitive landscape for notch apps",
            status: .running,
            currentPhase: "Browsing GitHub trending",
            createdAt: Date(timeIntervalSinceNow: -180),
            updatedAt: Date(),
            taskURL: "https://manus.im/app/t1"
        ),
        AgentTask(
            id: "t2",
            source: "manus",
            title: "Draft launch tweet thread",
            status: .waiting,
            currentPhase: "Awaiting tone preference",
            createdAt: Date(timeIntervalSinceNow: -420),
            updatedAt: Date(timeIntervalSinceNow: -30),
            taskURL: "https://manus.im/app/t2",
            waitingMessage: "Should the thread be technical or playful?"
        ),
        AgentTask(
            id: "t3",
            source: "manus",
            title: "Summarize last week's PRs",
            status: .completed,
            currentPhase: nil,
            createdAt: Date(timeIntervalSinceNow: -3600),
            updatedAt: Date(timeIntervalSinceNow: -600),
            taskURL: "https://manus.im/app/t3"
        ),
    ]
}
#endif
