import Foundation

/// Content-free module-evaluation identity. A matching claim is accepted only
/// alongside the App's independent live installation/volume checks.
public struct OpenClawLoadedStorageIdentity: Codable, Equatable, Hashable, Sendable {
    public let protocolVersion: Int
    public let buildIdentifier: String
    public let profileKey: String
    public let generation: UUID?

    public init(protocolVersion: Int = 2, buildIdentifier: String, profileKey: String, generation: UUID?) {
        self.protocolVersion = protocolVersion; self.buildIdentifier = buildIdentifier
        self.profileKey = profileKey; self.generation = generation
    }

    var isValid: Bool {
        func hexadecimal(_ value: String, count: Int) -> Bool {
            value.utf8.count == count && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        return protocolVersion == 2 && hexadecimal(buildIdentifier, count: 64) && hexadecimal(profileKey, count: 24)
    }

    init(location: OpenClawPluginStorageLocation) {
        self.init(buildIdentifier: OpenClawHookPack.currentBuildIdentifier,
                  profileKey: location.profileKey, generation: location.generation)
    }
}

/// Blocking read-only work belongs on the caller's configuration executor.
/// The caller must also fence its receipt/projection epoch after every await.
enum OpenClawStorageAdmission {
    final class Snapshot: @unchecked Sendable {
        let configURL: URL
        let loaded: OpenClawLoadedStorageIdentity
        let fingerprint: OpenClawPluginStorageLocation.Fingerprint
        let permitsLoadedReceipt: Bool
        private let inspector: ManagedPluginVolumeInspector
        private let lock = NSLock()
        private var current = true

        init(configURL: URL, loaded: OpenClawLoadedStorageIdentity,
             fingerprint: OpenClawPluginStorageLocation.Fingerprint, permitsLoadedReceipt: Bool,
             inspector: @escaping ManagedPluginVolumeInspector) {
            self.configURL = configURL; self.loaded = loaded; self.fingerprint = fingerprint
            self.permitsLoadedReceipt = permitsLoadedReceipt; self.inspector = inspector
        }
        var isCurrent: Bool { lock.lock(); defer { lock.unlock() }; return current }
        func revoke() { lock.lock(); current = false; lock.unlock() }

        func validate() throws {
            guard isCurrent else { throw OpenClawApprovalFailure.unavailable }
            do {
                let location = try OpenClawPluginStorageLocation.resolve(configURL: configURL, volumeInspector: inspector)
                try location.validateReady()
                guard location.fingerprint == fingerprint, OpenClawLoadedStorageIdentity(location: location) == loaded else {
                    throw OpenClawApprovalFailure.unavailable
                }
                if permitsLoadedReceipt { try OpenClawStorageAdmission.requireCurrentPack(location) }
                guard isCurrent else { throw OpenClawApprovalFailure.unavailable }
            } catch { revoke(); throw error }
        }
    }

    private static func requireCurrentPack(_ location: OpenClawPluginStorageLocation) throws {
        for file in OpenClawHookPack.render(port: LocalHooksInstaller.defaultPort).files {
            guard try location.payload.snapshot(file.name, maximum: 524_288)?.data == file.data else {
                throw OpenClawApprovalFailure.unsupported
            }
        }
        try location.validateReady()
    }

    static func capture(configURL: URL,
                        volumeInspector: @escaping ManagedPluginVolumeInspector = ManagedPluginStorageVolume.live) throws -> Snapshot {
        let location = try OpenClawPluginStorageLocation.resolve(configURL: configURL, volumeInspector: volumeInspector)
        try location.validateReady(); try requireCurrentPack(location)
        return Snapshot(configURL: configURL, loaded: .init(location: location), fingerprint: location.fingerprint,
                        permitsLoadedReceipt: true, inspector: volumeInspector)
    }

    static func captureActivity(_ event: LocalAgentEvent, configURL: URL,
                                volumeInspector: @escaping ManagedPluginVolumeInspector = ManagedPluginStorageVolume.live) throws -> Snapshot {
        let location = try OpenClawPluginStorageLocation.resolve(configURL: configURL, volumeInspector: volumeInspector)
        try location.validateReady()
        let expected = OpenClawLoadedStorageIdentity(location: location)
        let currentReceipt: Bool
        if let loaded = event.openClawLoadedStorage {
            guard loaded.isValid, loaded == expected else { throw OpenClawApprovalFailure.unavailable }
            try requireCurrentPack(location); currentReceipt = true
        } else {
            // The resolver must first establish a valid local installation.
            // Missing identity never authorizes an external fallback or receipt.
            guard !location.isExternal else { throw OpenClawApprovalFailure.unavailable }
            currentReceipt = false
        }
        return Snapshot(configURL: configURL, loaded: expected, fingerprint: location.fingerprint,
                        permitsLoadedReceipt: currentReceipt, inspector: volumeInspector)
    }
}
