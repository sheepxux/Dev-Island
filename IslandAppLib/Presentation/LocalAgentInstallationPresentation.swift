import Foundation
import IslandCore

/// UI-facing configuration state for one local Agent. The initial checking
/// state prevents Settings from briefly presenting an unsafe Enable action
/// before the existing configuration has been inspected off the main actor.
enum LocalAgentInstallationState: Equatable, Sendable {
    case checking
    case absent
    case current
    case awaitingActivation
    case updateRequired
}

/// The only user-initiated mutations exposed by a local-Agent row. Keeping the
/// expected terminal state explicit lets a successful filesystem call that is
/// immediately superseded by an external edit surface as a failure instead of
/// showing a false Connected state.
enum LocalAgentConfigurationOperation: Equatable, Sendable {
    case enable
    case update
    case disable
    case activateHermes
    case restartOpenClaw
    case moveHermesPlugin
    case recoverHermesPlugin
    case moveOpenClawPlugin
    case recoverOpenClawPlugin

    var expectedState: LocalAgentInstallationState? {
        switch self {
        case .enable, .update, .activateHermes, .restartOpenClaw: return .current
        case .disable: return .absent
        case .moveHermesPlugin, .recoverHermesPlugin, .moveOpenClawPlugin, .recoverOpenClawPlugin: return nil
        }
    }

    var progressLocalizationKey: String {
        switch self {
        case .enable: return "Enabling…"
        case .update: return "Updating…"
        case .disable: return "Disabling…"
        case .activateHermes: return "Activating plugin…"
        case .restartOpenClaw: return "Requesting safe restart…"
        case .moveHermesPlugin, .moveOpenClawPlugin: return "Moving plugin files…"
        case .recoverHermesPlugin, .recoverOpenClawPlugin: return "Recovering plugin files…"
        }
    }
}

/// Latest-operation-wins coordinator for Settings configuration I/O. Refreshes
/// may supersede older refreshes, while a mutation is exclusive and cannot be
/// overwritten by a late scan. The filesystem work itself is intentionally
/// outside this value and always runs in a detached task.
struct LocalAgentInstallationOperationState: Equatable {
    private(set) var installationState: LocalAgentInstallationState
    private(set) var activeOperationID: UUID?
    private(set) var activeMutation: LocalAgentConfigurationOperation?
    private(set) var awaitsConversationAccessApproval = false

    init(installationState: LocalAgentInstallationState = .checking) {
        self.installationState = installationState
    }

    var isBusy: Bool { activeOperationID != nil }
    var isApplyingChange: Bool { activeMutation != nil }

    @discardableResult
    mutating func beginRefresh(id: UUID = UUID()) -> UUID? {
        guard activeMutation == nil else { return nil }
        activeOperationID = id
        return id
    }

    @discardableResult
    mutating func beginMutation(
        _ operation: LocalAgentConfigurationOperation,
        id: UUID = UUID()
    ) -> UUID? {
        guard activeOperationID == nil else { return nil }
        activeOperationID = id
        activeMutation = operation
        return id
    }

    @discardableResult
    mutating func accept(
        _ state: LocalAgentInstallationState,
        for id: UUID
    ) -> Bool {
        guard activeOperationID == id else { return false }
        installationState = state
        activeOperationID = nil
        activeMutation = nil
        awaitsConversationAccessApproval = false
        return true
    }

    /// An access review keeps the original mutation exclusive. A refresh or
    /// another connector cannot write while the user reviews the host grant.
    @discardableResult
    mutating func requestConversationAccessApproval(for id: UUID) -> Bool {
        guard activeOperationID == id,
              activeMutation == .enable || activeMutation == .update,
              !awaitsConversationAccessApproval else { return false }
        awaitsConversationAccessApproval = true
        return true
    }

    @discardableResult
    mutating func approveConversationAccess(for id: UUID) -> Bool {
        guard activeOperationID == id, awaitsConversationAccessApproval else { return false }
        awaitsConversationAccessApproval = false
        return true
    }

    mutating func invalidate() {
        activeOperationID = nil
        activeMutation = nil
        awaitsConversationAccessApproval = false
    }
}

struct LocalAgentConfigurationMutationOutcome: Equatable, Sendable {
    let installationState: LocalAgentInstallationState
    let succeeded: Bool
    var needsAccessApproval = false
    var nativePluginPolicyBlocked = false
    var openClawRuntimeUpdateRequired = false
    var hermesActivationFailed = false
    var attemptedHermesActivation = false
    /// A failed file transaction can revoke the previous observer even when
    /// rollback restores the same bytes. Discard receipts from that attempt.
    var configurationWriteFailed = false
    /// The official enable command does not reload an already enabled plugin.
    /// A new receipt, not this command's exit status, proves the live observer.
    var hermesMayNeedRestart = false
    var needsCodexAuthorization = false
    var openClawRestartResult: OpenClawGatewayRestartResult?
}

/// One testable hop from the main actor to blocking configuration work.
/// Settings and Welcome use this boundary for scans, installs and removals
/// instead of calling filesystem parsers or `fsync` paths directly.
enum LocalAgentConfigurationExecutor {
    static func run<Value: Sendable>(
        priority: TaskPriority? = nil,
        operation: @escaping @Sendable () -> Value
    ) async -> Value {
        await Task.detached(priority: priority, operation: operation).value
    }
}

/// Synchronous worker functions called only through
/// `LocalAgentConfigurationExecutor`. They own no UI state and return only
/// low-cardinality results, so configuration bytes, paths and parser errors
/// never cross back to the main actor.
enum LocalAgentConfigurationWorker {
    static func inspect(
        installer: LocalHooksInstaller
    ) -> LocalAgentInstallationState {
        if installer.isInstalled() {
            if installer.descriptor.source == "hermes", !HermesPluginInstaller.isEnabled() {
                return .awaitingActivation
            }
            return .current
        }
        return installer.hasManagedEntries() ? .updateRequired : .absent
    }

    static func perform(
        _ operation: LocalAgentConfigurationOperation,
        installer: LocalHooksInstaller,
        allowOpenClawConversationAccess: Bool = false
    ) -> LocalAgentConfigurationMutationOutcome {
        perform(
            operation,
            source: installer.descriptor.source,
            allowOpenClawConversationAccess: allowOpenClawConversationAccess,
            inspect: { inspect(installer: installer) },
            install: { try installer.install(allowOpenClawConversationAccess: $0).runtimeFilesChanged },
            uninstall: { try installer.uninstall() },
            activateHermes: { HermesPluginActivation.enableDefaultProfile() },
            codexHooksAreAuthorized: { (try? CodexHookAuthorization().review().isAlreadyAuthorized) == true },
            restartOpenClaw: { OpenClawGatewayRestart.requestDefaultProfile() }
        )
    }

    /// Fully injected worker boundary: tests never fall back to the user's
    /// configuration or vendor executable. Only explicit UI mutations call it.
    static func perform(
        _ operation: LocalAgentConfigurationOperation,
        source: String,
        allowOpenClawConversationAccess: Bool = false,
        inspect: () -> LocalAgentInstallationState,
        install: (Bool) throws -> Bool,
        uninstall: () throws -> Void,
        activateHermes: () -> HermesPluginActivationResult,
        codexHooksAreAuthorized: () -> Bool = { false },
        restartOpenClaw: () -> OpenClawGatewayRestartResult = { .installationUnavailable }
    ) -> LocalAgentConfigurationMutationOutcome {
        if operation == .restartOpenClaw {
            guard source == "openclaw", inspect() == .current else {
                return .init(installationState: inspect(), succeeded: false,
                             openClawRestartResult: .installationUnavailable)
            }
            let result = restartOpenClaw()
            let state = inspect()
            return .init(installationState: state,
                         succeeded: OpenClawRestartPresentation.requestWasAccepted(result) && state == .current,
                         openClawRestartResult: result)
        }
        let writeCompleted: Bool
        var needsAccessApproval = false
        var nativePluginPolicyBlocked = false
        var openClawRuntimeUpdateRequired = false
        var configurationWriteFailed = false
        var runtimeFilesChanged = false
        do {
            switch operation {
            case .enable, .update:
                runtimeFilesChanged = try install(allowOpenClawConversationAccess)
            case .disable:
                try uninstall()
            case .moveHermesPlugin, .recoverHermesPlugin, .moveOpenClawPlugin, .recoverOpenClawPlugin:
                // Storage transactions require a prepared plan and a runtime
                // lease. They can never fall through to native activation.
                return .init(installationState: inspect(), succeeded: false)
            case .restartOpenClaw:
                return .init(installationState: inspect(), succeeded: false,
                             openClawRestartResult: .installationUnavailable)
            case .activateHermes:
                guard source == "hermes" else {
                    return .init(installationState: inspect(), succeeded: false,
                                 hermesActivationFailed: true)
                }
            }
            writeCompleted = true
        } catch LocalHooksInstaller.OpenClawAccessError.conversationAccessApprovalRequired {
            writeCompleted = false
            needsAccessApproval = true
        } catch LocalHooksInstaller.OpenClawAccessError.nativePluginPolicyBlocked {
            writeCompleted = false
            nativePluginPolicyBlocked = true
        } catch LocalHooksInstaller.OpenClawAccessError.runtimeUpdateRequired {
            writeCompleted = false
            openClawRuntimeUpdateRequired = true
        } catch {
            writeCompleted = false
            configurationWriteFailed = true
        }

        var attemptedHermesActivation = false
        var hermesMayNeedRestart = false
        var activationResult: HermesPluginActivationResult?
        let shouldActivateHermes = source == "hermes" && operation != .disable
        if writeCompleted && shouldActivateHermes {
            let preparedState = inspect()
            // install() owns file preparation; the official CLI owns enable
            // and any native consent. Recheck ownership before crossing over.
            if preparedState == .current || preparedState == .awaitingActivation {
                hermesMayNeedRestart = runtimeFilesChanged && preparedState == .current
                attemptedHermesActivation = true
                activationResult = activateHermes()
            }
        }

        let state = inspect()
        let hermesActivationFailed = writeCompleted && shouldActivateHermes
            && (activationResult != .commandSucceeded || state != .current)
        let succeeded = writeCompleted && state == operation.expectedState && !hermesActivationFailed
        return LocalAgentConfigurationMutationOutcome(
            installationState: state,
            succeeded: succeeded,
            needsAccessApproval: needsAccessApproval,
            nativePluginPolicyBlocked: nativePluginPolicyBlocked,
            openClawRuntimeUpdateRequired: openClawRuntimeUpdateRequired,
            hermesActivationFailed: hermesActivationFailed,
            attemptedHermesActivation: attemptedHermesActivation,
            configurationWriteFailed: configurationWriteFailed,
            hermesMayNeedRestart: hermesMayNeedRestart,
            needsCodexAuthorization: succeeded && source == "codex"
                && (operation == .enable || operation == .update) && !codexHooksAreAuthorized()
        )
    }
}

/// A submitted safe restart is not proof that the plugin has loaded or that
/// the Gateway has finished draining work. A scoped current-plugin activity
/// receipt establishes only the implementation path observed at that moment.
enum OpenClawRestartPresentation {
    static func requestWasAccepted(_ result: OpenClawGatewayRestartResult) -> Bool {
        switch result {
        case .requestAccepted, .deferredUntilIdle, .alreadyPending: return true
        default: return false
        }
    }

    static func waitsForActivity(_ result: OpenClawGatewayRestartResult) -> Bool {
        requestWasAccepted(result) || result == .timedOut || result == .outputLimitExceeded || result == .commandFailed
    }

    static func messageKey(_ result: OpenClawGatewayRestartResult) -> String {
        switch result {
        case .requestAccepted:
            return "Safe restart requested. Waiting for activity from the updated plugin."
        case .deferredUntilIdle:
            return "Gateway will restart after current work finishes. Waiting for activity from the updated plugin."
        case .alreadyPending:
            return "A safe restart is already pending. Waiting for activity from the updated plugin."
        case .installationUnavailable:
            return "Repair the OpenClaw connection before requesting a safe restart."
        case .executableUnavailable:
            return "OpenClaw could not be found. Check its installation or use the manual command."
        case .unsupportedVersion:
            return "This OpenClaw version needs a manual restart. Use the command in connection help."
        case .authenticationUnavailable:
            return "Check Gateway authentication in OpenClaw before requesting a safe restart."
        case .timedOut, .outputLimitExceeded:
            return "The restart result could not be confirmed. It may already be pending; check OpenClaw before trying again."
        case .commandFailed:
            return "The restart result could not be confirmed. Check Gateway status before trying again."
        }
    }
}
