import Darwin
import Foundation
import Security

public enum CodexDesktopConnectionError: Error, Sendable, Equatable {
    case endpointUnavailable
    case unsafeEndpoint
    case untrustedPeer
    case unsupportedDesktopVersion
    case connectionClosed
    case deadlineExceeded
    case invalidFrame
    case invalidMessage
    case bufferLimit
    case requestLimit
    case unsupportedMethod
    case initializationFailed
}

/// One verified Desktop IPC connection. It never creates a router or retries a request.
public actor CodexDesktopConnection {
    public nonisolated let epoch = UUID()
    public nonisolated let desktopVersion: String
    public nonisolated let messages: AsyncStream<CodexIPCValue>
    private nonisolated let desktopBuild: String
    /// The `thread-stream-state-changed` version this peer sends: the one its
    /// reviewed build was checked against. A snapshot or patch at any other
    /// version is not read.
    public nonisolated let stateStreamVersion: Int?

    nonisolated var supportsAsynchronousQuestions: Bool {
        CodexDesktopCompatibility.isReviewed(version: desktopVersion, build: desktopBuild)
    }

    nonisolated var supportsExactRequestActions: Bool {
        CodexDesktopCompatibility.isExactRequestActionReviewed(version: desktopVersion, build: desktopBuild)
    }

    private let messageBuffer: CodexDesktopMailbox<CodexIPCValue>
    private let wire: CodexDesktopWire
    private let timeoutNanoseconds: UInt64
    private var reader: Task<Void, Never>?
    private var clientID = "initializing-client"
    private var closed = false
    private struct Pending {
        let method: String
        let target: String?
        let continuation: CheckedContinuation<CodexIPCValue, Error>
        let timeout: Task<Void, Never>
        let permit: CodexDesktopWritePermit
    }
    private var pending: [String: Pending] = [:]
    private static let allowedMethods: Set<String> = [
        "thread-owner-discovery", "thread-follower-submit-user-input", "thread-follower-steer-turn",
        "thread-follower-command-approval-decision", "thread-follower-file-approval-decision",
    ]

    private init(wire: CodexDesktopWire, version: String, build: String, stateStreamVersion: Int?,
                 timeoutNanoseconds: UInt64 = 5_000_000_000) {
        self.wire = wire
        self.desktopVersion = version
        self.desktopBuild = build
        self.stateStreamVersion = stateStreamVersion
        self.timeoutNanoseconds = timeoutNanoseconds
        let buffer = CodexDesktopMailbox<CodexIPCValue>(budget: wire.budget)
        self.messageBuffer = buffer
        self.messages = AsyncStream(unfolding: { try? await buffer.next() })
    }

    deinit {
        reader?.cancel()
        messageBuffer.finish()
        wire.closeSoon()
    }

    public static func connect() async throws -> CodexDesktopConnection {
        let opened = try await Task.detached(priority: .utility) {
            try CodexDesktopPeer.openVerifiedEndpoint()
        }.value
        let connection = CodexDesktopConnection(wire: opened.wire, version: opened.version, build: opened.build,
            stateStreamVersion: CodexDesktopCompatibility.stateStreamVersion(version: opened.version, build: opened.build))
        do {
            try Task.checkCancellation()
            try await connection.initialize()
            return connection
        } catch {
            await connection.close()
            throw error
        }
    }

    /// Test-only injection of an already connected socket; production always verifies its peer.
    static func fixtureConnection(descriptor: Int32, timeoutNanoseconds: UInt64 = 5_000_000_000,
                                  maximumQueuedBytes: Int = 64 * 1024 * 1024,
                                  stateStreamVersion: Int? = 11) async throws -> CodexDesktopConnection {
        let wire: CodexDesktopWire
        do { wire = try CodexDesktopWire(descriptor: descriptor, budget: CodexDesktopMailboxBudget(maximumBytes: maximumQueuedBytes)) }
        catch { Darwin.close(descriptor); throw error }
        let connection = CodexDesktopConnection(wire: wire, version: "fixture", build: "fixture",
                                               stateStreamVersion: stateStreamVersion,
                                               timeoutNanoseconds: timeoutNanoseconds)
        do { try await connection.initialize(); return connection }
        catch { await connection.close(); throw error }
    }

    private func initialize() async throws {
        reader = Task { [weak self, wire] in
            do {
                for try await frame in wire.frames {
                    guard let self else { break }
                    await self.receive(frame)
                }
            } catch { /* The connection is invalidated without logging payloads. */ }
            await self?.close()
        }
        let response = try await performRequest(method: "initialize", version: 0,
            params: .object(["clientType": .string("dev-island")]), targetClientID: nil)
        guard response["resultType"]?.stringValue == "success",
              let assigned = response["result"]?["clientId"]?.stringValue,
              !assigned.isEmpty, assigned.utf8.count <= 256,
              response["handledByClientId"]?.stringValue == assigned else {
            throw CodexDesktopConnectionError.initializationFailed
        }
        clientID = assigned
    }

    public func request(method: String, version: Int, params: CodexIPCValue,
                        targetClientID: String? = nil) async throws -> CodexIPCValue {
        guard Self.allowedMethods.contains(method), version == 1,
              params.objectValue != nil, clientID != "initializing-client" else {
            throw CodexDesktopConnectionError.unsupportedMethod
        }
        return try await performRequest(method: method, version: version, params: params, targetClientID: targetClientID)
    }

    private func performRequest(method: String, version: Int, params: CodexIPCValue,
                                targetClientID: String?) async throws -> CodexIPCValue {
        try Task.checkCancellation()
        guard !closed else { throw CodexDesktopConnectionError.connectionClosed }
        guard pending.count < 16 else { throw CodexDesktopConnectionError.requestLimit }
        let id = UUID().uuidString
        var object: [String: CodexIPCValue] = [
            "type": .string("request"), "requestId": .string(id), "sourceClientId": .string(clientID),
            "method": .string(method), "version": .integer(Int64(version)), "params": params,
            "timeoutMs": .integer(Int64(timeoutNanoseconds / 1_000_000)),
        ]
        if let targetClientID { object["targetClientId"] = .string(targetClientID) }
        let frame = try CodexDesktopFrameCodec.encode(.object(object))
        let permit = CodexDesktopWritePermit(timeoutNanoseconds: timeoutNanoseconds)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let timeout = Task { [weak self, timeoutNanoseconds] in
                    do { try await Task.sleep(nanoseconds: timeoutNanoseconds) }
                    catch { return }
                    await self?.failRequest(id, error: CodexDesktopConnectionError.deadlineExceeded)
                }
                pending[id] = Pending(method: method, target: targetClientID, continuation: continuation, timeout: timeout, permit: permit)
                Task { [weak self, wire] in
                    do { try await wire.write(frame, permit: permit) }
                    catch { await self?.failRequest(id, error: error) }
                }
            }
        } onCancel: {
            permit.cancel(CancellationError())
            Task { await self.failRequest(id, error: CancellationError()) }
        }
    }

    public func follow(conversationID: String, ownerClientID: String, following: Bool) async throws {
        guard !closed, clientID != "initializing-client" else { throw CodexDesktopConnectionError.connectionClosed }
        let message: CodexIPCValue = .object([
            "type": .string("broadcast"), "method": .string("thread-stream-following-changed"),
            "sourceClientId": .string(clientID), "targetClientIds": .array([.string(ownerClientID)]),
            "version": .integer(1), "params": .object([
                "hostId": .string("local"), "conversationId": .string(conversationID), "following": .bool(following),
            ]),
        ])
        try await wire.write(CodexDesktopFrameCodec.encode(message))
    }

    private func receive(_ frame: Data) async {
        guard !closed else { return }
        guard let value = try? JSONDecoder().decode(CodexIPCValue.self, from: frame),
              let type = value["type"]?.stringValue else { await close(); return }
        switch type {
        case "response":
            guard let id = value["requestId"]?.stringValue, let item = pending[id] else { return }
            let result = value["resultType"]?.stringValue
            guard result == "error" || (result == "success" && value["method"]?.stringValue == item.method
                && (item.target == nil || item.target == value["handledByClientId"]?.stringValue)) else {
                await close(); return
            }
            pending.removeValue(forKey: id)
            item.timeout.cancel()
            item.continuation.resume(returning: value)
        case "broadcast":
            if let targets = value["targetClientIds"]?.arrayValue,
               !targets.contains(.string(clientID)) { return }
            if !messageBuffer.offer(value, bytes: frame.count) { await close() }
        case "client-discovery-request":
            guard let id = value["requestId"]?.stringValue, id.utf8.count <= 256 else { await close(); return }
            // Dev Island is only a follower; it never claims ownership or handles another client's requests.
            let reply: CodexIPCValue = .object([
                "type": .string("client-discovery-response"), "requestId": .string(id),
                "response": .object(["canHandle": .bool(false)]),
            ])
            do { try await wire.write(CodexDesktopFrameCodec.encode(reply)) }
            catch { await close() }
        default: break
        }
    }

    private func failRequest(_ id: String, error: Error) {
        guard let item = pending.removeValue(forKey: id) else { return }
        item.timeout.cancel()
        item.permit.cancel(error)
        item.continuation.resume(throwing: error)
    }

    public func close() async {
        if !closed {
            closed = true
            reader?.cancel()
            reader = nil
            let waiting = pending
            pending.removeAll()
            for item in waiting.values {
                item.timeout.cancel()
                item.permit.cancel(CodexDesktopConnectionError.connectionClosed)
                item.continuation.resume(throwing: CodexDesktopConnectionError.connectionClosed)
            }
            messageBuffer.finish()
        }
        await wire.close()
    }
}

struct CodexDesktopFrameCodec {
    static let maximumBytes = 32 * 1024 * 1024
    private var buffer = Data()
    private var offset = 0

    static func encode(_ value: CodexIPCValue) throws -> Data {
        let body = try JSONEncoder().encode(value)
        guard !body.isEmpty, body.count <= maximumBytes else { throw CodexDesktopConnectionError.invalidFrame }
        let size = UInt32(body.count)
        var frame = Data((0..<4).map { UInt8(truncatingIfNeeded: size >> ($0 * 8)) })
        frame.append(body)
        return frame
    }

    mutating func append(_ bytes: Data) throws -> [Data] {
        guard bytes.count <= Self.maximumBytes + 4,
              buffer.count - offset + bytes.count <= Self.maximumBytes + 65_540 else {
            throw CodexDesktopConnectionError.bufferLimit
        }
        if offset > 0 { buffer.removeFirst(offset); offset = 0 }
        buffer.append(bytes)
        var frames: [Data] = []
        while buffer.count - offset >= 4 {
            let start = buffer.startIndex + offset
            let size = (0..<4).reduce(UInt32(0)) { $0 | UInt32(buffer[start + $1]) << ($1 * 8) }
            guard size > 0, size <= Self.maximumBytes else { throw CodexDesktopConnectionError.invalidFrame }
            let end = offset + 4 + Int(size)
            guard buffer.count >= end else { break }
            frames.append(Data(buffer[(start + 4)..<(buffer.startIndex + end)]))
            offset = end
        }
        if offset == buffer.count { buffer.removeAll(keepingCapacity: false); offset = 0 }
        return frames
    }
}

/// The raw and decoded queues share one budget. A dequeued element releases its
/// lease; consumers must finish handling that element before requesting another.
private final class CodexDesktopMailboxBudget: @unchecked Sendable {
    private let lock = NSLock()
    private let maximumBytes: Int
    private var bytes = 0
    private var count = 0
    private var closed = false

    init(maximumBytes: Int = 64 * 1024 * 1024) { self.maximumBytes = maximumBytes }

    var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    func markClosed() {
        lock.lock()
        closed = true
        lock.unlock()
    }

    func reserve(_ size: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !closed, count < 64, size <= maximumBytes - bytes else { return false }
        count += 1
        bytes += size
        return true
    }

    func release(_ size: Int, count releasedCount: Int = 1) {
        lock.lock()
        defer { lock.unlock() }
        bytes -= size
        count -= releasedCount
    }
}

/// Single-consumer channel. AsyncStream(unfolding:) asks for one element at a
/// time, so its own storage cannot bypass the shared byte and message limits.
private final class CodexDesktopMailbox<Element: Sendable>: @unchecked Sendable {
    private struct Entry { let value: Element; let bytes: Int }
    private let lock = NSLock()
    private let budget: CodexDesktopMailboxBudget
    private var entries: [Entry] = []
    private var queuedBytes = 0
    private var waiter: CheckedContinuation<Element?, Error>?
    private var finished = false
    private var failure: Error?

    init(budget: CodexDesktopMailboxBudget) { self.budget = budget }

    func offer(_ value: Element, bytes: Int) -> Bool {
        lock.lock()
        guard !finished, !budget.isClosed else { lock.unlock(); return false }
        if let waiting = waiter {
            waiter = nil
            lock.unlock()
            waiting.resume(returning: value)
            return true
        }
        guard budget.reserve(bytes) else { lock.unlock(); return false }
        entries.append(Entry(value: value, bytes: bytes))
        queuedBytes += bytes
        lock.unlock()
        return true
    }

    func next() async throws -> Element? {
        // Wire invalidation is synchronous with socket shutdown. The actor may
        // still be handling its last frame, but none of its queued state remains valid.
        if budget.isClosed { finish() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if !entries.isEmpty {
                    let first = entries.removeFirst()
                    queuedBytes -= first.bytes
                    budget.release(first.bytes)
                    lock.unlock()
                    continuation.resume(returning: first.value)
                } else if finished {
                    let error = failure
                    lock.unlock()
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume(returning: nil) }
                } else if waiter != nil {
                    lock.unlock()
                    continuation.resume(throwing: CodexDesktopConnectionError.invalidMessage)
                } else {
                    waiter = continuation
                    lock.unlock()
                }
            }
        } onCancel: {
            self.finish(CancellationError())
        }
    }

    func finish(_ error: Error? = nil) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        failure = error
        budget.release(queuedBytes, count: entries.count)
        queuedBytes = 0
        entries.removeAll()
        let waiting = waiter
        waiter = nil
        lock.unlock()
        if let error { waiting?.resume(throwing: error) }
        else { waiting?.resume(returning: nil) }
    }
}

/// Cancellation/deadline is checked on the socket queue, including before the first byte.
/// Once a partial frame has been sent, cancellation closes the connection instead of
/// leaving a truncated frame for a later request to complete accidentally.
private final class CodexDesktopWritePermit: @unchecked Sendable {
    private let lock = NSLock()
    private let deadline: UInt64
    private var error: Error?

    init(timeoutNanoseconds: UInt64) {
        deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds
    }

    func cancel(_ reason: Error) {
        lock.lock()
        defer { lock.unlock() }
        if error == nil { error = reason }
    }

    func send(_ operation: () -> Int) throws -> Int {
        lock.lock()
        defer { lock.unlock() }
        if let error { throw error }
        guard DispatchTime.now().uptimeNanoseconds < deadline else {
            throw CodexDesktopConnectionError.deadlineExceeded
        }
        return operation()
    }
}

/// All descriptor operations are serialized. The cancel handler owns the final close.
private final class CodexDesktopWire: @unchecked Sendable {
    let frames: AsyncThrowingStream<Data, Error>
    let budget: CodexDesktopMailboxBudget
    private let frameBuffer: CodexDesktopMailbox<Data>
    private let queue = DispatchQueue(label: "dev.island.codex-desktop-ipc")
    private let descriptor: Int32
    private var source: DispatchSourceRead?
    private var codec = CodexDesktopFrameCodec()
    private var finished = false
    private let closedGroup = DispatchGroup()

    init(descriptor: Int32, budget: CodexDesktopMailboxBudget = CodexDesktopMailboxBudget()) throws {
        self.descriptor = descriptor
        self.budget = budget
        var enabled: Int32 = 1
        guard fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0,
              fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0,
              setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout.size(ofValue: enabled))) == 0 else {
            throw CodexDesktopConnectionError.connectionClosed
        }
        let buffer = CodexDesktopMailbox<Data>(budget: budget)
        frameBuffer = buffer
        frames = AsyncThrowingStream(unfolding: { try await buffer.next() })
        closedGroup.enter()
        let read = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source = read
        let group = closedGroup
        read.setCancelHandler { Darwin.close(descriptor); group.leave() }
        read.setEventHandler { [weak self] in self?.readAvailable() }
        read.resume()
    }

    deinit {
        source?.cancel()
        frameBuffer.finish()
    }

    func write(_ frame: Data, permit suppliedPermit: CodexDesktopWritePermit? = nil) async throws {
        let permit = suppliedPermit ?? CodexDesktopWritePermit(timeoutNanoseconds: 3_000_000_000)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (completion: CheckedContinuation<Void, Error>) in
                queue.async { [self] in
                    guard !finished else { completion.resume(throwing: CodexDesktopConnectionError.connectionClosed); return }
                    var sent = 0
                    do {
                        let deadline = DispatchTime.now().uptimeNanoseconds + 3_000_000_000
                        try frame.withUnsafeBytes { bytes in
                            guard let base = bytes.baseAddress else { throw CodexDesktopConnectionError.invalidFrame }
                            while sent < bytes.count {
                                guard DispatchTime.now().uptimeNanoseconds < deadline else { throw CodexDesktopConnectionError.deadlineExceeded }
                                let count = try permit.send {
                                    Darwin.send(descriptor, base.advanced(by: sent), bytes.count - sent, 0)
                                }
                                if count > 0 { sent += count; continue }
                                if count < 0 && errno == EINTR { continue }
                                if count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                                    var pollFD = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                                    let ready = poll(&pollFD, 1, 50)
                                    if ready >= 0 || errno == EINTR { continue }
                                }
                                throw CodexDesktopConnectionError.connectionClosed
                            }
                        }
                        completion.resume()
                    } catch {
                        if sent > 0 || (error as? CodexDesktopConnectionError) == .connectionClosed { finish(error) }
                        completion.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            permit.cancel(CancellationError())
        }
    }

    func close() async {
        await withCheckedContinuation { completion in
            queue.async { [self] in
                finish(nil)
                closedGroup.notify(queue: queue) { completion.resume() }
            }
        }
    }

    func closeSoon() {
        queue.async { [self] in finish(nil) }
    }

    private func readAvailable() {
        guard !finished else { return }
        var bytes = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = Darwin.recv(descriptor, &bytes, bytes.count, 0)
            if count < 0 && errno == EINTR { continue }
            if count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) { return }
            guard count > 0 else { finish(CodexDesktopConnectionError.connectionClosed); return }
            do {
                for frame in try codec.append(Data(bytes.prefix(count))) {
                    if !frameBuffer.offer(frame, bytes: frame.count) { finish(CodexDesktopConnectionError.bufferLimit); return }
                }
            } catch { finish(CodexDesktopConnectionError.invalidFrame); return }
        }
    }

    private func finish(_ error: Error?) {
        guard !finished else { return }
        finished = true
        budget.markClosed()
        shutdown(descriptor, SHUT_RDWR)
        frameBuffer.finish(error)
        source?.cancel()
    }
}

/// Internal IPC contracts are reviewed per exact signed Desktop version/build pair.
/// Admission and async reply capability share this gate; newer builds do not inherit it.
enum CodexDesktopCompatibility {
    static func isExactRequestActionReviewed(version: String, build: String) -> Bool {
        (version == "26.930.61225" && build == "13232") ||
        (version == "26.1002.52244" && build == "13536") ||
        (version == "26.1021.31345" && build == "21828") ||
        (version == "26.1111.71704" && build == "29030")
    }
    private static let reviewedBuilds = [
        "26.924.20706": "11431",
        "26.924.22138": "11645",
        "26.928.21956": "12404",
        "26.930.21537": "12776",
        "26.930.51102": "13100",
        "26.930.61225": "13232",
        "26.1002.52244": "13536",
        "26.1021.31345": "21828",
        "26.1111.71704": "29030",
    ]

    static func isReviewed(version: String, build: String) -> Bool {
        reviewedBuilds[version] == build
    }

    /// The `thread-stream-state-changed` version a reviewed build sends.
    /// 26.1111.71704 moved from 11 to 13; the conversation-state fields
    /// Dev Island reads were reviewed again for it.
    static func stateStreamVersion(version: String, build: String) -> Int? {
        guard isReviewed(version: version, build: build) else { return nil }
        return stateStreamVersions[version] ?? 11
    }
    private static let stateStreamVersions = ["26.1111.71704": 13]
}

/// A cheap answer that can only refuse. The installed app's own Info.plist
/// names its version; one this build has not reviewed is refused before the
/// socket is opened, the peer is asked anything, or the 2 GB bundle is
/// hashed. Without it every retry, once a minute, re-validated every file of
/// an app that could never be admitted. Nothing is ever accepted on this
/// file: admission still needs the connected peer's signature, the bundle's
/// full static validation and the version read after it.
enum CodexDesktopVersionPrecheck {
    static func refuses(infoPlist: URL) -> Bool {
        guard let dictionary = NSDictionary(contentsOf: infoPlist),
              let version = dictionary["CFBundleShortVersionString"] as? String,
              let build = dictionary["CFBundleVersion"] as? String else {
            // Unreadable: the full check decides, and fails closed.
            return false
        }
        return !CodexDesktopCompatibility.isReviewed(version: version, build: build)
    }
}

/// Owns each candidate descriptor until completion transfers it to the wire.
/// Only connection-stage availability failures permit a fallback: path trust,
/// peer identity, version admission and wire setup always fail closed.
enum CodexDesktopEndpointSelection {
    static func open<Result>(
        candidates: [String],
        exists: (String) -> Bool,
        validatePath: (String) throws -> Void,
        makeDescriptor: () throws -> Int32,
        connect: (Int32, String) throws -> Void,
        complete: (Int32) throws -> Result,
        close: (Int32) -> Void
    ) throws -> Result {
        var lastAvailabilityError: Error?
        for path in candidates where exists(path) {
            try validatePath(path)
            let descriptor = try makeDescriptor()
            do {
                try connect(descriptor, path)
            } catch {
                close(descriptor)
                switch error as? CodexDesktopConnectionError {
                case .endpointUnavailable, .deadlineExceeded:
                    lastAvailabilityError = error
                    continue
                default: throw error
                }
            }
            do { return try complete(descriptor) }
            catch {
                close(descriptor)
                throw error
            }
        }
        throw lastAvailabilityError ?? CodexDesktopConnectionError.endpointUnavailable
    }
}

private enum CodexDesktopPeer {
    static let application = URL(fileURLWithPath: "/Applications/ChatGPT.app")

    static func openVerifiedEndpoint() throws -> (wire: CodexDesktopWire, version: String, build: String) {
        if CodexDesktopVersionPrecheck.refuses(infoPlist: application.appendingPathComponent("Contents/Info.plist")) {
            throw CodexDesktopConnectionError.unsupportedDesktopVersion
        }
        let uid = getuid()
        let home = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil }
            ?? NSHomeDirectory() + "/.codex"
        let candidates = [home + "/ipc/ipc.sock", NSTemporaryDirectory() + "codex-ipc/ipc-\(uid).sock"]
        return try CodexDesktopEndpointSelection.open(candidates: candidates,
            exists: { path in
                var info = stat()
                return lstat(path, &info) == 0
            }, validatePath: { try verifyPath($0, uid: uid) },
            makeDescriptor: {
                let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
                guard descriptor >= 0 else { throw CodexDesktopConnectionError.endpointUnavailable }
                return descriptor
            }, connect: connectDescriptor,
            complete: { descriptor in
                let peer = try verifyConnectedPeer(descriptor)
                // Wire takes ownership only after peer verification has completed.
                return (try CodexDesktopWire(descriptor: descriptor), peer.version, peer.build)
            }, close: { Darwin.close($0) })
    }

    private static func connectDescriptor(_ descriptor: Int32, path: String) throws {
        guard fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0 else { throw CodexDesktopConnectionError.connectionClosed }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw CodexDesktopConnectionError.unsafeEndpoint }
        withUnsafeMutableBytes(of: &address.sun_path) { target in target.copyBytes(from: bytes) }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if connected != 0 {
            guard errno == EINPROGRESS else { throw CodexDesktopConnectionError.endpointUnavailable }
            var pollFD = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
            guard poll(&pollFD, 1, 2_000) > 0 else { throw CodexDesktopConnectionError.deadlineExceeded }
            var error: Int32 = 0
            var length = socklen_t(MemoryLayout.size(ofValue: error))
            guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &error, &length) == 0, error == 0 else {
                throw CodexDesktopConnectionError.endpointUnavailable
            }
        }
    }

    static func verifyPath(_ path: String, uid: uid_t) throws {
        var socketInfo = stat(), parentInfo = stat()
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent().path
        guard lstat(path, &socketInfo) == 0, lstat(parent, &parentInfo) == 0,
              socketInfo.st_mode & S_IFMT == S_IFSOCK, socketInfo.st_uid == uid,
              socketInfo.st_mode & 0o077 == 0,
              parentInfo.st_mode & S_IFMT == S_IFDIR, parentInfo.st_uid == uid,
              parentInfo.st_mode & 0o022 == 0 else { throw CodexDesktopConnectionError.unsafeEndpoint }
    }

    static func verifyConnectedPeer(_ descriptor: Int32) throws -> (version: String, build: String) {
        var uid: uid_t = 0, gid: gid_t = 0, pid: pid_t = 0
        var length = socklen_t(MemoryLayout.size(ofValue: pid))
        guard getpeereid(descriptor, &uid, &gid) == 0, uid == getuid(),
              getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0, pid > 0 else {
            throw CodexDesktopConnectionError.untrustedPeer
        }
        var guest: SecCode?
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        var requirement: SecRequirement?
        let text = #"anchor apple generic and identifier "com.openai.codex" and certificate leaf[subject.OU] = "2DC432GLL2""#
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &guest) == errSecSuccess,
              let guest,
              SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess,
              let requirement,
              SecCodeCheckValidity(guest, [], requirement) == errSecSuccess else {
            throw CodexDesktopConnectionError.untrustedPeer
        }
        var signingInfo: CFDictionary?
        var guestStaticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(guest, [], &guestStaticCode) == errSecSuccess,
              let guestStaticCode,
              SecCodeCopySigningInformation(guestStaticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &signingInfo) == errSecSuccess,
              let info = signingInfo as? [String: Any],
              let executable = info[kSecCodeInfoMainExecutable as String] as? URL,
              executable.standardizedFileURL.path == application.appendingPathComponent("Contents/MacOS/ChatGPT").path else {
            throw CodexDesktopConnectionError.untrustedPeer
        }
        let bundle = application
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &staticCode) == errSecSuccess,
              let staticCode,
              SecStaticCodeCheckValidity(staticCode, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures), requirement) == errSecSuccess,
              let dictionary = NSDictionary(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")),
              let version = dictionary["CFBundleShortVersionString"] as? String,
              let build = dictionary["CFBundleVersion"] as? String,
              CodexDesktopCompatibility.isReviewed(version: version, build: build) else {
            throw CodexDesktopConnectionError.unsupportedDesktopVersion
        }
        return (version, build)
    }
}
