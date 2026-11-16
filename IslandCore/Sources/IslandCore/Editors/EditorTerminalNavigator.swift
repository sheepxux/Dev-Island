import Darwin
import Foundation

/// Asks the editor window that hosts a session to show the session's
/// terminal.
///
/// Every window of an editor that has `EditorTerminalExtension` installed
/// keeps a socket in one folder. For a click on a session, each window of
/// the hosting editor is asked which shell processes its terminals run. The
/// kernel then says which of those shells sits on the very terminal device
/// the session reported, and that window is asked to show that terminal.
///
/// What is trusted, and what is not:
/// - The folder and each socket must belong to this user, and nobody else
///   may be able to write to the folder.
/// - The process answering on a socket must descend from the editor that is
///   about to be activated, and must not sit on a terminal: an editor's own
///   helper never does, while anything started inside one of its terminals
///   does. Nothing is sent to, or heard from, anything else.
/// - A window's answer is only a list of process ids. Which one is the
///   session's is decided here, from the kernel, never taken from the
///   answer.
/// - A window that works on another machine is skipped: its process ids are
///   not this Mac's.
///
/// Nothing a terminal shows is read. The only things sent are the two fixed
/// requests and one process id; the only things received are process ids, a
/// flag, and the path of the folder or workspace file the window has open.
enum EditorTerminalNavigator {
    /// What showing the terminal found out.
    struct Selection: Equatable, Sendable {
        /// The folder or workspace file open in the window that has the
        /// terminal. Opening it with the editor brings that window forward.
        /// `nil` for a window with no folder, or with several loose ones.
        let workspace: URL?
    }

    struct Environment: Sendable {
        var directory: URL
        /// Whether `process` is `ancestor` or one of its descendants.
        var descends: @Sendable (_ process: pid_t, _ ancestor: pid_t) -> Bool
        /// The device of the terminal `process` is attached to.
        var controllingTerminal: @Sendable (pid_t) -> dev_t?
        /// The device number of a terminal by name, such as `ttys012`.
        var terminalDevice: @Sendable (String) -> dev_t?

        static var live: Environment {
            Environment(
                directory: FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent(EditorTerminalExtension.socketDirectoryRelativePath, isDirectory: true),
                descends: { EditorTerminalNavigator.descends($0, from: $1) },
                controllingTerminal: { EditorTerminalNavigator.controllingTerminal(of: $0) },
                terminalDevice: { EditorTerminalNavigator.terminalDevice(named: $0) }
            )
        }
    }

    /// Windows asked for one click. An editor rarely has more than a few.
    static let maximumWindows = 32
    /// Entries of the folder looked at while collecting those.
    static let maximumDirectoryEntries = 256
    /// One request and its answer. A healthy window answers in milliseconds;
    /// its terminals are given 300 ms to name their process.
    static let requestTimeout: TimeInterval = 0.8
    /// All windows together, for one click. A jump waits for this before
    /// the editor comes forward, so windows that hang must not add up.
    static let overallTimeout: TimeInterval = 2
    static let maximumResponseBytes = 64 * 1_024
    static let maximumAncestors = 8
    static let maximumWorkspacePathBytes = 4_096
    /// Looking at the folder a window has open. A folder on a volume that
    /// stopped answering must not hold up the jump.
    static let workspaceCheckTimeout: TimeInterval = 0.3

    /// `nil` when no window of that editor has the session's terminal: the
    /// extension is not installed there, the session ran inside a
    /// multiplexer, or the terminal is gone.
    static func select(
        _ context: SessionJumpContext,
        hostProcessIdentifier: pid_t,
        environment: Environment = .live,
        isCancelled: @Sendable () -> Bool = { false }
    ) -> Selection? {
        // Inside tmux, screen or Zellij the session's device is the
        // multiplexer's, not the one the editor's terminal runs.
        guard !context.isInsideMultiplexer, hostProcessIdentifier > 1,
              let tty = context.tty,
              let device = environment.terminalDevice(tty) else { return nil }
        let deadline = now() + overallTimeout
        for socket in sockets(in: environment.directory) {
            let remaining = deadline - now()
            guard !isCancelled(), remaining > 0 else { return nil }
            guard let listing = request(["v": EditorTerminalExtension.protocolVersion, "op": "list"],
                                        socketPath: socket, hostProcessIdentifier: hostProcessIdentifier,
                                        environment: environment, timeout: min(requestTimeout, remaining)),
                  let window = Window(listing), !window.isRemote,
                  let shell = window.shells.first(where: { environment.controllingTerminal($0) == device })
            else { continue }
            guard !isCancelled() else { return nil }
            // The window that has the terminal is given its full time to
            // show it, whatever the others used up.
            let reply = request(["v": EditorTerminalExtension.protocolVersion, "op": "focus", "pid": Int(shell)],
                                socketPath: socket, hostProcessIdentifier: hostProcessIdentifier,
                                environment: environment)
            // Only one window can have the terminal; what it says is final.
            guard reply?["ok"] as? Bool == true else { return nil }
            return Selection(workspace: window.workspacePath.flatMap { boundedWorkspaceURL($0) })
        }
        return nil
    }

    /// Seconds on a clock that only moves forward.
    private static func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Whether any window of that editor is listening, for Settings.
    static func hasListeningWindow(hostProcessIdentifier: pid_t, environment: Environment = .live) -> Bool {
        guard hostProcessIdentifier > 1 else { return false }
        let deadline = now() + overallTimeout
        return sockets(in: environment.directory).contains { socket in
            let remaining = deadline - now()
            guard remaining > 0 else { return false }
            return request(["v": EditorTerminalExtension.protocolVersion, "op": "list"], socketPath: socket,
                           hostProcessIdentifier: hostProcessIdentifier, environment: environment,
                           timeout: min(requestTimeout, remaining)) != nil
        }
    }

    // MARK: - A window's answer

    struct Window: Equatable {
        let shells: [pid_t]
        let isRemote: Bool
        /// As the window gave it. Nothing on disk is looked at for a window
        /// until it turns out to be the one with the terminal.
        let workspacePath: String?

        init?(_ answer: [String: Any]) {
            guard let terminals = answer["terminals"] as? [Any] else { return nil }
            shells = terminals.prefix(EditorTerminalExtension.maximumTerminals).compactMap { entry in
                guard let entry = entry as? [String: Any], let number = entry["pid"] as? NSNumber,
                      CFGetTypeID(number) != CFBooleanGetTypeID(),
                      let value = Int32(exactly: number), value > 1 else { return nil }
                return value
            }
            // Anything but an explicit `null` means the window is remote.
            isRemote = !(answer["remote"] is NSNull)
            workspacePath = (answer["workspace"] as? String).flatMap { path in
                path.hasPrefix("/") && path.utf8.count <= EditorTerminalNavigator.maximumWorkspacePathBytes
                    && !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
                    ? path : nil
            }
        }
    }

    /// The folder or workspace file to open so that its window comes
    /// forward, or `nil` when opening it would not do that.
    ///
    /// An editor finds the window by the exact path it was opened with, and
    /// macOS hands an application the path with every link resolved. A
    /// window opened through a link (`/tmp/x`, a linked folder in the home)
    /// would not be found again, and the editor would open a second window
    /// on the same folder instead. So only a path that is already the real
    /// one, byte for byte, is used.
    static func workspaceURL(_ path: String) -> URL? {
        guard path.hasPrefix("/"), path.utf8.count <= maximumWorkspacePathBytes,
              !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        guard String(cString: resolved).utf8.elementsEqual(path.utf8) else { return nil }
        var information = stat()
        guard stat(path, &information) == 0 else { return nil }
        let isDirectory = (information.st_mode & S_IFMT) == S_IFDIR
        let isWorkspaceFile = (information.st_mode & S_IFMT) == S_IFREG && path.hasSuffix(".code-workspace")
        guard isDirectory || isWorkspaceFile else { return nil }
        return URL(fileURLWithPath: path, isDirectory: isDirectory)
    }

    /// `workspaceURL`, given up on when the file system does not answer.
    static func boundedWorkspaceURL(
        _ path: String,
        timeout: TimeInterval = workspaceCheckTimeout,
        check: @escaping @Sendable (String) -> URL? = { EditorTerminalNavigator.workspaceURL($0) }
    ) -> URL? {
        let result = WorkspaceCheck()
        let finished = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            result.set(check(path))
            finished.signal()
        }
        guard finished.wait(timeout: .now() + timeout) == .success else { return nil }
        return result.value
    }

    private final class WorkspaceCheck: @unchecked Sendable {
        private let lock = NSLock()
        private var url: URL?
        var value: URL? { lock.withLock { url } }
        func set(_ url: URL?) { lock.withLock { self.url = url } }
    }

    // MARK: - The folder of sockets

    /// The sockets of this user's editor windows, at most `maximumWindows`.
    static func sockets(in directory: URL) -> [String] {
        guard directory.isFileURL else { return [] }
        let path = directory.path
        var information = stat()
        guard lstat(path, &information) == 0,
              (information.st_mode & S_IFMT) == S_IFDIR,
              information.st_uid == geteuid(),
              (information.st_mode & 0o022) == 0,
              let stream = opendir(path) else { return [] }
        defer { closedir(stream) }
        var found: [String] = []
        var seen = 0
        while seen < maximumDirectoryEntries, let entry = readdir(stream) {
            seen += 1
            let name = withUnsafePointer(to: entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { String(cString: $0) }
            }
            guard isSocketName(name) else { continue }
            let candidate = path + "/" + name
            var node = stat()
            guard lstat(candidate, &node) == 0, (node.st_mode & S_IFMT) == S_IFSOCK,
                  node.st_uid == geteuid() else { continue }
            found.append(candidate)
        }
        return Array(found.sorted().prefix(maximumWindows))
    }

    /// Sixteen lowercase hex digits and `.sock`: what the extension writes.
    static func isSocketName(_ name: String) -> Bool {
        let suffix = "." + EditorTerminalExtension.socketFileExtension
        guard name.utf8.count == 16 + suffix.utf8.count, name.hasSuffix(suffix) else { return false }
        return name.utf8.prefix(16).allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    // MARK: - One request

    /// Connects, checks who answers, sends one line and reads one line. `nil`
    /// for anything short of a well-formed answer in the current protocol
    /// from a process of the hosting editor.
    static func request(
        _ body: [String: Any],
        socketPath: String,
        hostProcessIdentifier: pid_t,
        environment: Environment,
        timeout: TimeInterval = requestTimeout
    ) -> [String: Any]? {
        guard var payload = try? JSONSerialization.data(withJSONObject: body),
              payload.count < EditorTerminalExtension.maximumRequestBytes else { return nil }
        payload.append(0x0A)
        let deadline = now() + timeout

        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var enabled: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0 else { return nil }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard pathBytes.count < capacity else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: pathBytes)
            buffer[pathBytes.count] = 0
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if connected != 0 {
            guard errno == EINPROGRESS, wait(descriptor, for: Int16(POLLOUT), until: deadline) else { return nil }
            var failure: Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &failure, &length) == 0, failure == 0 else { return nil }
        }

        // Who is on the other end is asked of the kernel, not of the peer.
        var peer: pid_t = 0
        var peerLength = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERPID, &peer, &peerLength) == 0, peer > 1,
              environment.descends(peer, hostProcessIdentifier),
              environment.controllingTerminal(peer) == nil else { return nil }

        var sent = 0
        while sent < payload.count {
            guard wait(descriptor, for: Int16(POLLOUT), until: deadline) else { return nil }
            let count = payload.withUnsafeBytes { buffer in
                write(descriptor, buffer.baseAddress!.advanced(by: sent), buffer.count - sent)
            }
            if count > 0 {
                sent += count
            } else if count < 0, errno == EINTR || errno == EAGAIN {
                continue
            } else {
                return nil
            }
        }

        var received = Data()
        var chunk = [UInt8](repeating: 0, count: 4_096)
        while received.firstIndex(of: 0x0A) == nil {
            guard received.count <= maximumResponseBytes,
                  wait(descriptor, for: Int16(POLLIN), until: deadline) else { return nil }
            let count = read(descriptor, &chunk, chunk.count)
            if count > 0 {
                received.append(contentsOf: chunk[0..<count])
            } else if count < 0, errno == EINTR || errno == EAGAIN {
                continue
            } else {
                return nil   // closed before a whole line arrived
            }
        }
        guard let end = received.firstIndex(of: 0x0A), end <= maximumResponseBytes,
              let object = try? JSONSerialization.jsonObject(with: received[received.startIndex..<end]),
              let answer = object as? [String: Any],
              (answer["v"] as? NSNumber)?.intValue == EditorTerminalExtension.protocolVersion,
              answer["error"] == nil else { return nil }
        return answer
    }

    private static func wait(_ descriptor: Int32, for events: Int16, until deadline: TimeInterval) -> Bool {
        while true {
            let remaining = deadline - now()
            guard remaining > 0 else { return false }
            var poller = pollfd(fd: descriptor, events: events, revents: 0)
            let ready = poll(&poller, 1, Int32(min(remaining * 1_000, 60_000).rounded(.up)))
            if ready > 0 { return poller.revents & (events | Int16(POLLHUP)) != 0 }
            if ready == 0 { return false }
            guard errno == EINTR else { return false }
        }
    }

    // MARK: - The kernel

    /// Walks up from `process`. The extension runs in a helper process a
    /// step or two below the editor itself.
    static func descends(_ process: pid_t, from ancestor: pid_t) -> Bool {
        descends(process, from: ancestor) { pid in
            if case .found(let record) = AgentProcessWitness.lookup(pid) { return record.parent }
            return nil
        }
    }

    static func descends(_ process: pid_t, from ancestor: pid_t, parent: (pid_t) -> pid_t?) -> Bool {
        var current = process
        for _ in 0...maximumAncestors {
            if current == ancestor { return true }
            guard current > 1, let next = parent(current), next != current else { return false }
            current = next
        }
        return false
    }

    /// `nil` when the process is gone or has no terminal.
    static func controllingTerminal(of process: pid_t) -> dev_t? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, process]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0,
              size >= MemoryLayout<kinfo_proc>.stride, info.kp_proc.p_pid == process,
              Int32(info.kp_proc.p_stat) != SZOMB else { return nil }
        // The kernel's "no device" is minus one.
        let device = info.kp_eproc.e_tdev
        return device == dev_t(-1) ? nil : device
    }

    /// The device number behind a terminal name, when that name is a plain
    /// terminal device that exists.
    static func terminalDevice(named tty: String) -> dev_t? {
        guard let path = TerminalSessionLiveness.devicePath(forTTY: tty) else { return nil }
        var information = stat()
        guard lstat(path, &information) == 0, (information.st_mode & S_IFMT) == S_IFCHR else { return nil }
        return information.st_rdev
    }
}
