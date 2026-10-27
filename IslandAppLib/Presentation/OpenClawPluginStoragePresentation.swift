import Foundation
import IslandCore

/// Storage remains visible while a pending restart or current scoped plugin
/// activity suppresses repeat restart guidance. Ordinary Hook activity is not enough.
enum OpenClawPluginStoragePresentation {
    static func messageKey(_ status: OpenClawPluginStorageMigration.Status,
                           restartPending: Bool = false,
                           hasCurrentScopedActivity: Bool = false) -> String {
        switch status {
        case .local:
            return "Move the connection plugin to a private folder on an external disk. The move installs the current plugin files and keeps your enabled state and permissions."
        case .profileOnExternalDisk:
            return "Plugin files are stored with your OpenClaw profile on an external disk. Keep it connected. No separate move is needed."
        case .external:
            if restartPending || hasCurrentScopedActivity {
                return "Plugin files are on your chosen external disk. Keep it connected."
            }
            return "Plugin files are on your chosen external disk. Keep it connected. After moving or updating files, finish your work, then restart the OpenClaw Gateway."
        case .unavailable:
            return "The plugin location could not be verified. Connect the original disk and check folder access, then check the connection again."
        case .recoveryRequired:
            return "A plugin file operation was interrupted. Choose its original destination to finish a move or removal already started."
        }
    }

    static func errorKey(_ error: OpenClawPluginStorageError) -> String {
        switch error {
        case .volumeUnavailable:
            return "The selected disk is unavailable or changed. Reconnect it and select the folder again."
        case .ownershipNotEnforced:
            return "This disk ignores file ownership. In Finder, open Get Info for the disk and turn off “Ignore ownership on this volume”, then try again."
        case .unsafeLocation:
            return "Choose a private folder on an external disk that only your account can change."
        case .unsupportedInstallation:
            return "These plugin files cannot be moved safely. Keep them in place and check the OpenClaw connection."
        case .destinationInUse:
            return "This folder already contains a plugin storage location. Choose another folder, or recover the unfinished file operation."
        case .configurationChanged:
            return "The OpenClaw configuration or plugin files changed. Check the connection and try again."
        case .recoveryRequired:
            return "The file operation needs recovery. Keep the original disk connected and choose Recover file operation."
        case .operationFailed:
            return "The plugin file operation did not finish. Check its storage status before trying again."
        }
    }
}

/// The row passes explicit destinations only. Preparation has no writes;
/// commit is separate so the TaskStore can retire runtime authority first.
enum OpenClawPluginStorageWorker {
    static func prepare(destination: URL, recovering: Bool)
        -> Swift.Result<OpenClawPluginStorageMigration.Plan, OpenClawPluginStorageError> {
        do {
            if recovering { return .success(try OpenClawPluginStorageMigration.prepareRecovery(destination: destination)) }
            return .success(try OpenClawPluginStorageMigration.prepare(destination: destination))
        } catch let error as OpenClawPluginStorageError { return .failure(error) }
        catch { return .failure(.operationFailed) }
    }

    static func commit(_ plan: OpenClawPluginStorageMigration.Plan)
        -> Swift.Result<OpenClawPluginStorageMigration.Result, OpenClawPluginStorageError> {
        do { return .success(try OpenClawPluginStorageMigration.commit(plan)) }
        catch let error as OpenClawPluginStorageError { return .failure(error) }
        catch { return .failure(.operationFailed) }
    }
}

/// The preparation may outlive the visible row, but a file commit begins only
/// while that row still owns its operation. Once begun, it always releases
/// runtime isolation, including on failure or cancellation.
enum OpenClawPluginStorageTransaction {
    enum Outcome: Equatable, Sendable {
        case cancelled
        case failed(OpenClawPluginStorageError)
        case succeeded(OpenClawPluginStorageMigration.Result)
    }

    @MainActor
    static func run<Plan: Sendable>(
        prepare: @escaping @Sendable () -> Swift.Result<Plan, OpenClawPluginStorageError>,
        isCurrent: () -> Bool,
        begin: () async -> UUID?,
        finish: (UUID) -> Void,
        commit: @escaping @Sendable (Plan) -> Swift.Result<OpenClawPluginStorageMigration.Result, OpenClawPluginStorageError>
    ) async -> Outcome {
        let prepared = await LocalAgentConfigurationExecutor.run(priority: .userInitiated, operation: prepare)
        guard isCurrent(), !Task.isCancelled else { return .cancelled }
        let plan: Plan
        switch prepared {
        case let .success(value): plan = value
        case let .failure(error): return .failed(error)
        }
        guard let lease = await begin() else { return .cancelled }
        defer { finish(lease) }
        guard isCurrent(), !Task.isCancelled else { return .cancelled }
        let result = await LocalAgentConfigurationExecutor.run(priority: .userInitiated) { commit(plan) }
        switch result {
        case let .success(value): return .succeeded(value)
        case let .failure(error): return .failed(error)
        }
    }
}
