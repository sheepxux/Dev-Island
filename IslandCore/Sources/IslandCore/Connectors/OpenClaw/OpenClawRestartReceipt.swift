import CryptoKit
import Darwin
import Foundation

/// A local request receipt, never evidence that a Gateway restarted or loaded
/// its observer. Only hashes and request metadata enter preferences.
public struct OpenClawRestartReceipt: Codable, Equatable, Sendable {
    public enum Outcome: String, Codable, Sendable { case accepted, unknown }
    public let requestID: UUID
    public let requestedAt: Date
    public let outcome: Outcome
    let schema: Int
    let installation: OpenClawRestartInstallationIdentity

    init(requestID: UUID, requestedAt: Date, outcome: Outcome,
         installation: OpenClawRestartInstallationIdentity) {
        self.requestID = requestID; self.requestedAt = requestedAt
        self.outcome = outcome; self.installation = installation; schema = 2
    }
}

public enum OpenClawRestartReceipts {
    /// Blocking, read-only installation validation; call away from MainActor.
    /// A stale or damaged receipt is removed, never treated as activation.
    public static func restoreDefaultProfile() -> OpenClawRestartReceipt? {
        OpenClawRestartReceiptStorage.shared.restore(home: FileManager.default.homeDirectoryForCurrentUser)
    }

    /// Invalidates only the small preference record, without reading files.
    public static func invalidate() { OpenClawRestartReceiptStorage.shared.invalidate() }
}

struct OpenClawRestartInstallationIdentity: Codable, Equatable, Sendable {
    let profileHash: String
    let configurationHash: String
    let packHash: String

    /// Two identical descriptor-backed reads around the existing exact managed
    /// installation check prevent mixing a new config with an older file pack.
    static func capture(home: URL, expectedConfiguration: Data? = nil,
                        betweenReads: () -> Void = {},
                        volumeInspector: @escaping ManagedPluginVolumeInspector = ManagedPluginStorageVolume.live) -> Self? {
        let config = home.appendingPathComponent(".openclaw/openclaw.json")
        let profile = config.deletingLastPathComponent().resolvingSymlinksInPath()
        let profileFD = Darwin.open(profile.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard profileFD >= 0 else { return nil }
        defer { Darwin.close(profileFD) }
        var before = stat(), after = stat(), pathAfter = stat()
        guard fstat(profileFD, &before) == 0, before.st_uid == geteuid(),
              before.st_mode & 0o022 == 0 else { return nil }
        guard let storage = try? OpenClawStorageAdmission.capture(configURL: config, volumeInspector: volumeInspector),
              let location = try? OpenClawPluginStorageLocation.resolve(configURL: config, volumeInspector: volumeInspector),
              location.fingerprint == storage.fingerprint,
              let configuration = location.configuration,
              expectedConfiguration == nil || configuration.data == expectedConfiguration,
              (location.isExternal
                ? HookPackConfigEditor.isInstalled(at: config, hookName: OpenClawHookPack.hookName,
                    nativePluginPath: location.binding?.paths.nativePlugin)
                : LocalHooksInstaller(.openClaw).isInstalled(configURL: config)) else { return nil }
        betweenReads()
        guard (try? storage.validate()) != nil,
              config.deletingLastPathComponent().resolvingSymlinksInPath() == profile,
              fstat(profileFD, &after) == 0, lstat(profile.path, &pathAfter) == 0,
              before.st_dev == after.st_dev, before.st_ino == after.st_ino,
              before.st_mode == after.st_mode, before.st_uid == after.st_uid,
              before.st_dev == pathAfter.st_dev, before.st_ino == pathAfter.st_ino else { return nil }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        guard let fingerprint = try? encoder.encode(storage.fingerprint) else { return nil }
        return .init(
            profileHash: hash(Data("\(profile.path)\n\(before.st_dev):\(before.st_ino):\(before.st_uid)".utf8)),
            configurationHash: hash(configuration.data),
            packHash: hash(fingerprint)
        )
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    var isValid: Bool {
        [profileHash, configurationHash, packHash].allSatisfy {
            $0.utf8.count == 64 && $0.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
    }
}

/// Lock protects only small preference operations. Filesystem validation runs
/// outside it; compare-and-swap prevents old scans from erasing newer receipts.
final class OpenClawRestartReceiptStorage: @unchecked Sendable {
    static let shared = OpenClawRestartReceiptStorage(defaults: .standard)
    static let key = "openClawSafeRestartReceipt.v1"
    private let defaults: UserDefaults
    private let lock = NSLock()

    init(defaults: UserDefaults) { self.defaults = defaults }

    func begin(installation: OpenClawRestartInstallationIdentity, now: Date = .now) -> OpenClawRestartReceipt? {
        let receipt = OpenClawRestartReceipt(requestID: UUID(), requestedAt: now,
                                            outcome: .unknown, installation: installation)
        guard let data = try? JSONEncoder().encode(receipt) else { return nil }
        lock.lock(); defer { lock.unlock() }
        defaults.set(data, forKey: Self.key)
        // This runs immediately before the child command on its worker queue.
        // Do not dispatch a restart if its crash-recovery record cannot flush.
        guard defaults.synchronize(), defaults.data(forKey: Self.key) == data else {
            defaults.removeObject(forKey: Self.key)
            return nil
        }
        return receipt
    }

    func finish(_ receipt: OpenClawRestartReceipt, outcome: OpenClawRestartReceipt.Outcome, home: URL) {
        let identity = OpenClawRestartInstallationIdentity.capture(home: home)
        lock.lock(); defer { lock.unlock() }
        guard let current = decode(defaults.data(forKey: Self.key)), current.requestID == receipt.requestID else { return }
        guard identity == receipt.installation else {
            defaults.removeObject(forKey: Self.key)
            _ = defaults.synchronize()
            return
        }
        let completed = OpenClawRestartReceipt(requestID: receipt.requestID, requestedAt: receipt.requestedAt,
                                               outcome: outcome, installation: receipt.installation)
        if let data = try? JSONEncoder().encode(completed) {
            defaults.set(data, forKey: Self.key)
            _ = defaults.synchronize()
        }
    }

    func restore(home: URL, now: Date = .now, afterCapture: () -> Void = {}) -> OpenClawRestartReceipt? {
        lock.lock()
        let stored = defaults.data(forKey: Self.key)
        lock.unlock()
        guard let stored else { return nil }
        let receipt = decode(stored)
        let identity = receipt == nil ? nil : OpenClawRestartInstallationIdentity.capture(home: home)
        afterCapture()
        lock.lock(); defer { lock.unlock() }
        guard defaults.data(forKey: Self.key) == stored else { return nil }
        guard let receipt, receipt.installation == identity,
              receipt.requestedAt.timeIntervalSince1970 > 0,
              receipt.requestedAt <= now.addingTimeInterval(300) else {
            defaults.removeObject(forKey: Self.key)
            return nil
        }
        return receipt
    }

    func invalidate() {
        lock.lock(); defer { lock.unlock() }
        defaults.removeObject(forKey: Self.key)
    }

    private func decode(_ data: Data?) -> OpenClawRestartReceipt? {
        guard let data, data.count <= 2_048,
              let receipt = try? JSONDecoder().decode(OpenClawRestartReceipt.self, from: data),
              receipt.schema == 2, receipt.installation.isValid else { return nil }
        return receipt
    }
}
