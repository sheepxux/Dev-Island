import Foundation

/// One memory-only IPC generation. The Gateway plugin owns SDK authentication;
/// the App can only refresh and submit a displayed, explicitly selected choice.
actor OpenClawApprovalConnection: OpenClawNativeApprovalClient {
    private let openEndpoint: @Sendable () throws -> OpenClawApprovalSocket
    private let clock: @Sendable () -> UInt64
    private let watchdogInterval: UInt64
    private var epoch: UUID?
    private var lifetime: OpenClawApprovalSocketLifetime?
    private var socket: OpenClawApprovalSocket?
    private var instance: String?
    private var sequence: UInt64?
    private var nativeReady = false
    private var businessSnapshot = false
    private var checkingSince: UInt64?
    private var latest: [String: OpenClawApprovalWireRequest] = [:]
    private var openingTime: UInt64 = 0
    private var lastPingTime: UInt64 = 0
    private var ping: (id: String, sent: UInt64)?
    private var monitor: Task<Void, Never>?
    private var refreshing = false
    private var joins: [CheckedContinuation<Void, Never>] = []

    private struct Pending {
        let decisionKey: String
        let fence: OpenClawApprovalWriteFence
        let continuation: CheckedContinuation<OpenClawApprovalSendResult, Never>
        let deadline: Task<Void, Never>
    }
    private var pending: [String: Pending] = [:]
    private var attempted = Set<String>()

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        openEndpoint = { try OpenClawApprovalEndpoint.open(home: home) }
        clock = { DispatchTime.now().uptimeNanoseconds }; watchdogInterval = 1_000_000_000
    }
    /// Tests provide an already connected synthetic peer; production always
    /// traverses and validates the fixed managed plugin endpoint above.
    init(openEndpoint: @escaping @Sendable () throws -> OpenClawApprovalSocket,
         clock: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds },
         watchdogInterval: UInt64 = 1_000_000_000) {
        self.openEndpoint = openEndpoint
        self.clock = clock; self.watchdogInterval = watchdogInterval
    }

    func run(permit: OpenClawApprovalPermit,
             receive: @escaping @Sendable (OpenClawApprovalEvent) async -> Void) async throws {
        guard epoch == nil else { throw OpenClawApprovalFailure.unavailable }
        try permit.check()
        let current = UUID(), lifetime = OpenClawApprovalSocketLifetime(), openEndpoint = openEndpoint
        epoch = current; self.lifetime = lifetime
        instance = nil; sequence = nil; nativeReady = false; businessSnapshot = false; latest = [:]
        openingTime = clock(); checkingSince = openingTime; lastPingTime = openingTime; ping = nil
        let outcome: Result<Void, Error>
        do {
            try await withTaskCancellationHandler {
                let opened = try await Task.detached(priority: .utility) {
                    try permit.check()
                    let socket = try openEndpoint()
                    do { try lifetime.install(socket); try permit.check(); return socket }
                    catch { await socket.close(); throw error }
                }.value
                guard epoch == current else { await opened.close(); throw CancellationError() }
                socket = opened
                try await opened.write(try json(["type": "hello", "protocol": 2,
                                                 "appInstance": UUID().uuidString]), permit: permit)
                let watchdogInterval = watchdogInterval
                monitor = Task { [weak self] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(nanoseconds: watchdogInterval) } catch { return }
                        await self?.watchdog(epoch: current, permit: permit)
                    }
                }
                for try await frame in opened.frames {
                    try await opened.validate(permit: permit)
                    guard epoch == current else { throw CancellationError() }
                    try permit.check()
                    try await handle(frame, peerPID: opened.peerPID, expectedStorage: opened.expectedLoadedStorage, receive: receive)
                }
                throw OpenClawApprovalFailure.unavailable
            } onCancel: { lifetime.cancel() }
            outcome = .success(())
        } catch { outcome = .failure(error) }
        lifetime.cancel()
        if let socket { await socket.close() }
        if epoch == current {
            monitor?.cancel(); monitor = nil
            for id in Array(pending.keys) { settle(id, explicit: nil) }
            socket = nil; self.lifetime = nil; epoch = nil
            instance = nil; sequence = nil; nativeReady = false; businessSnapshot = false
            checkingSince = nil; latest = [:]; refreshing = false
            let stopped = joins; joins = []; stopped.forEach { $0.resume() }
        }
        return try outcome.get()
    }

    func refresh(permit: OpenClawApprovalPermit) async throws {
        try permit.check()
        guard let socket, let current = epoch, instance != nil, !refreshing else { throw OpenClawApprovalFailure.unavailable }
        refreshing = true
        defer { if epoch == current { refreshing = false } }
        try await socket.write(try json(["type": "refresh", "id": UUID().uuidString]), permit: permit)
    }

    func respond(_ request: OpenClawApprovalWireRequest, submissionID: String,
                 choice: OpenClawApprovalChoice,
                 permit: OpenClawApprovalPermit) async -> OpenClawApprovalSendResult {
        do { try permit.check(); try request.validate() } catch { return .unavailable }
        guard let socket, let current = epoch, nativeReady, businessSnapshot, sequence != nil,
              request.bridgeInstance == instance,
              UUID(uuidString: submissionID) != nil, pending[submissionID] == nil,
              pending.count < 16, attempted.count < 1_024 else { return .unavailable }
        do { try await socket.validate(permit: permit) } catch { return .unavailable }
        guard epoch == current, self.socket === socket, nativeReady, businessSnapshot,
              request.bridgeInstance == instance, pending[submissionID] == nil,
              pending.count < 16, attempted.count < 1_024 else { return .unavailable }
        guard !attempted.contains(request.decisionKey) else { return .unconfirmed }
        guard let displayed = latest[request.decisionKey] else { return .handledElsewhere }
        guard displayed == request, request.choices.contains(choice), request.expiresAt > .now else { return .changed }
        let body: Data
        do {
            body = try json(["type": "decision", "id": submissionID, "kind": request.kind.rawValue,
                             "requestID": request.id, "revision": request.revision, "choice": choice.rawValue])
        } catch { return .unavailable }
        let fence = OpenClawApprovalWriteFence()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let deadline = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                    await self?.timeout(submissionID, epoch: current)
                }
                attempted.insert(request.decisionKey)
                pending[submissionID] = Pending(decisionKey: request.decisionKey, fence: fence,
                                                continuation: continuation, deadline: deadline)
                Task { [weak self] in
                    do { try await socket.write(body, permit: permit, fence: fence) }
                    catch { await self?.timeout(submissionID, epoch: current) }
                }
            }
        } onCancel: {
            fence.cancel()
            Task { await self.timeout(submissionID, epoch: current) }
        }
    }

    func stopAndWait() async {
        guard epoch != nil else { return }
        lifetime?.cancel()
        if let socket { await socket.close() }
        guard epoch != nil else { return }
        await withCheckedContinuation { joins.append($0) }
    }

    private func json(_ value: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    }

    private func timeout(_ id: String, epoch expected: UUID) {
        guard epoch == expected else { return }
        settle(id, explicit: nil)
    }

    private func settle(_ id: String, explicit: OpenClawApprovalSendResult?) {
        guard let value = pending.removeValue(forKey: id) else { return }
        value.fence.cancel(); value.deadline.cancel()
        if !value.fence.didWrite { attempted.remove(value.decisionKey) }
        switch explicit {
        case .changed, .unavailable: attempted.remove(value.decisionKey)
        default: break
        }
        value.continuation.resume(returning: explicit ?? (value.fence.didWrite ? .unconfirmed : .unavailable))
    }

    private func watchdog(epoch expected: UUID, permit: OpenClawApprovalPermit) async {
        guard epoch == expected, let socket else { return }
        do {
            try await socket.validate(permit: permit)
            guard epoch == expected, self.socket === socket else { return }
            try permit.check()
            let now = clock()
            guard instance != nil || now - openingTime < 3_000_000_000,
                  (nativeReady && businessSnapshot) || now - (checkingSince ?? openingTime) < 10_000_000_000,
                  ping.map({ now - $0.sent < 10_000_000_000 }) ?? true else {
                throw OpenClawApprovalFailure.unavailable
            }
            if ping == nil, now - lastPingTime >= 5_000_000_000 {
                let id = UUID().uuidString
                ping = (id, now); lastPingTime = now
                try await socket.write(try json(["type": "ping", "id": id]), permit: permit)
            }
        } catch { if epoch == expected { lifetime?.cancel() } }
    }

    private func handle(_ bytes: Data, peerPID: Int32, expectedStorage: OpenClawLoadedStorageIdentity?,
                        receive: @escaping @Sendable (OpenClawApprovalEvent) async -> Void) async throws {
        struct TypeOnly: Decodable { let type: String }
        let decoder = JSONDecoder()
        let type = try decoder.decode(TypeOnly.self, from: bytes).type
        if type == "ready" {
            struct Ready: Decodable {
                let `protocol`: Int; let instance: String; let pid: Int32; let version: String; let commit: String
                let loadedStorage: OpenClawLoadedStorageIdentity?
            }
            let value = try decoder.decode(Ready.self, from: bytes)
            guard instance == nil, value.protocol == 2, let loaded = value.loadedStorage, loaded.isValid,
                  expectedStorage.map({ loaded == $0 }) ?? true,
                  UUID(uuidString: value.instance) != nil,
                  value.pid == peerPID, value.version == OpenClawHookPack.pinnedVersion,
                  value.commit == OpenClawHookPack.pinnedCommit else { throw OpenClawApprovalFailure.unsupported }
            instance = value.instance
            await receive(.ready(instance: value.instance)); return
        }
        guard let instance else { throw OpenClawApprovalFailure.invalidResponse }
        switch type {
        case "snapshot":
            struct Snapshot: Decodable { let instance: String; let sequence: UInt64; let entries: [OpenClawApprovalWireRequest] }
            let value = try decoder.decode(Snapshot.self, from: bytes)
            guard value.instance == instance, value.sequence > 0, value.sequence <= 9_007_199_254_740_991,
                  sequence.map({ value.sequence > $0 }) ?? true, value.entries.count <= 64 else {
                throw OpenClawApprovalFailure.invalidResponse
            }
            let entries = value.entries.map { $0.binding(to: instance) }
            for entry in entries { try entry.validate() }
            guard Set(entries.map(\.decisionKey)).count == entries.count else { throw OpenClawApprovalFailure.invalidResponse }
            sequence = value.sequence; businessSnapshot = true
            latest = Dictionary(uniqueKeysWithValues: entries.map { ($0.decisionKey, $0) })
            await receive(.snapshot(instance: instance, sequence: value.sequence, requests: entries))
        case "status":
            struct Status: Decodable { let state: String }
            switch try decoder.decode(Status.self, from: bytes).state {
            case "checking":
                nativeReady = false; businessSnapshot = false; checkingSince = clock()
                await receive(.state(.connecting))
            case "ready":
                nativeReady = true
                if businessSnapshot { checkingSince = nil }
                await receive(.state(.ready))
            case "unsupported": throw OpenClawApprovalFailure.unsupported
            case "unavailable": throw OpenClawApprovalFailure.unavailable
            default: throw OpenClawApprovalFailure.invalidResponse
            }
        case "receipt":
            struct Receipt: Decodable { let id: String; let instance: String; let status: String }
            let value = try decoder.decode(Receipt.self, from: bytes)
            guard value.instance == instance, UUID(uuidString: value.id) != nil else { throw OpenClawApprovalFailure.invalidResponse }
            let result: OpenClawApprovalSendResult
            switch value.status {
            case "confirmed": result = .confirmed
            case "handledElsewhere": result = .handledElsewhere
            case "changed": result = .changed
            case "unconfirmed": result = .unconfirmed
            case "unavailable": result = .unavailable
            default: throw OpenClawApprovalFailure.invalidResponse
            }
            // A receipt cannot create success for an operation never enqueued.
            if pending[value.id]?.fence.didWrite == true { settle(value.id, explicit: result) }
        case "pong":
            struct Pong: Decodable { let id: String }
            let value = try decoder.decode(Pong.self, from: bytes)
            guard value.id == ping?.id else { throw OpenClawApprovalFailure.invalidResponse }
            ping = nil
        default: throw OpenClawApprovalFailure.invalidResponse
        }
    }
}

private final class OpenClawApprovalSocketLifetime: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var socket: OpenClawApprovalSocket?
    func install(_ value: OpenClawApprovalSocket) throws {
        lock.lock(); defer { lock.unlock() }
        guard !cancelled else { value.closeSoon(); throw CancellationError() }
        socket = value
    }
    func cancel() {
        lock.lock(); cancelled = true; let value = socket; lock.unlock()
        value?.closeSoon()
    }
}
