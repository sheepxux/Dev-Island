import CryptoKit
import Foundation

/// Native Hermes observer, loaded only after Hermes' own plugin enable action.
/// The three files travel with Dev Island; Python's standard library is enough.
/// The existing HermesEvent decoder remains the transport contract.
enum HermesNativePlugin {
    static let pluginID = "dev-island"
    static let managedMarker = "Dev Island managed native plugin: hermes"
    static let activationFileName = ".dev-island-active"
    static let fileNames = ["plugin.yaml", "__init__.py", activationFileName]
    static let pinnedVersion = "0.21.5"
    static let pinnedCommit = "8fe53200c7fcb65ef0650d6ede59b28d5cd761e9"

    static func render(port: Int) -> [String: Data] {
        precondition((1...65_535).contains(port), "Hermes plugin port is invalid")
        let source = renderModule(port: port)
        let digest = SHA256.hash(data: source).map { String(format: "%02x", $0) }.joined()
        return [
            "plugin.yaml": Data("""
            # \(managedMarker) v1
            name: \(pluginID)
            version: "1.0.0"
            description: "Local lifecycle and approval attention for Dev Island"
            kind: standalone
            requires_hermes: ">=\(pinnedVersion)"
            provides_hooks:
              - on_session_start
              - pre_llm_call
              - pre_approval_request
              - post_approval_response
              - on_session_end
              - on_session_finalize

            """.utf8),
            "__init__.py": source,
            activationFileName: Data("\(managedMarker) v1\nsha256:\(digest)\n".utf8),
        ]
    }

    private static func renderModule(port: Int) -> Data {
        Data(#"""
        # \#(managedMarker) v1
        # Reviewed Hermes \#(pinnedVersion), source \#(pinnedCommit).
        # No tools, prompt transforms, vendor patches or shell commands.
        import hashlib
        import json
        import math
        import os
        import queue
        import socket
        import stat
        import threading
        import time
        import unicodedata

        _PORT = \#(port)
        _EVENTS = ("on_session_start", "pre_llm_call", "pre_approval_request",
                   "post_approval_response", "on_session_end", "on_session_finalize")
        _MARKER = b"\#(managedMarker) v1\nsha256:"
        _SOURCE = os.path.abspath(__file__)
        _ACTIVATION = os.path.join(os.path.dirname(_SOURCE), "\#(activationFileName)")
        _MAX_BODY = 16384
        _MAX_QUEUE = 64
        _SEND_SECONDS = 1.0
        _runtime = None

        \#(HermesPluginStorageRuntime.source)

        def _identity(info):
            return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns)

        def _owned_file(path, maximum):
            # O_NONBLOCK prevents a FIFO substitution from blocking the Hermes worker.
            fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
            try:
                info = os.fstat(fd)
                if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid()
                        or info.st_nlink != 1 or info.st_mode & 0o077
                        or not 0 < info.st_size <= maximum):
                    return None
                data = os.read(fd, maximum + 1)
                after = os.fstat(fd)
                if len(data) != info.st_size or _identity(info) != _identity(after):
                    return None
                return data, _identity(info)
            finally:
                os.close(fd)

        def _text(value, limit):
            # Check length before trimming/encoding, never walk an unbounded vendor value.
            if type(value) is not str or len(value) > limit:
                return None
            value = value.strip()
            if (not value or len(value.encode("utf-8")) > limit
                    or any(unicodedata.category(c) in ("Cc", "Cf", "Cs") for c in value)):
                return None
            return value

        def _body(event, session_id, cwd, completed, failed, interrupted, surface, turn_id=None, origin=None):
            session = _text(session_id, 256)
            if session is None:
                return None
            packet = {"hook_event_name": event, "session_id": session}
            if origin is not None:
                packet["origin"] = origin
            # Immutable vendor turn identity guards delayed lifecycle/approval
            # callbacks. Never parse it or replace it with a session key.
            # The vendor's legacy approval context uses "" when no turn is known.
            if turn_id is not None and not (type(turn_id) is str and turn_id == ""):
                turn = _text(turn_id, 256)
                if turn is None:
                    return None
                packet["turn_id"] = turn
            directory = _text(cwd, 4096)
            if directory and directory.startswith("/"):
                packet["cwd"] = directory
            extra = {}
            for key, value in (("completed", completed), ("failed", failed), ("interrupted", interrupted)):
                if value is not None:
                    if type(value) is not bool:
                        return None
                    extra[key] = value
            if type(surface) is str and surface == "smart":
                extra["surface"] = "smart"
            if extra:
                packet["extra"] = extra
            body = json.dumps(packet, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
            return body if len(body) <= _MAX_BODY else None

        def _terminal_headers(platform):
            # Desktop may inherit a terminal's environment. Never route its cards there.
            if platform != "cli":
                return {}
            result = {}
            for name, variable, limit in (
                ("X-Dev-Island-Terminal-Bundle", "__CFBundleIdentifier", 255),
                ("X-Dev-Island-Terminal-Program", "TERM_PROGRAM", 64),
                ("X-Dev-Island-Tmux", "TMUX", 1024),
                ("X-Dev-Island-Tmux-Pane", "TMUX_PANE", 24),
            ):
                value = _text(os.environ.get(variable), limit)
                if value is not None and value.isascii():
                    result[name] = value
            try:
                tty = _text(os.ttyname(0), 80)
                if tty and tty.isascii():
                    result["X-Dev-Island-TTY"] = tty
            except OSError:
                pass
            return result

        class _Sender:
            def __init__(self):
                source = _owned_file(_SOURCE, 262144)
                active = _owned_file(_ACTIVATION, 256)
                if source is None or active is None:
                    raise ValueError("inactive")
                expected = _MARKER + hashlib.sha256(source[0]).hexdigest().encode("ascii") + b"\n"
                if active[0] != expected:
                    raise ValueError("inactive")
                self._storage_identity = _storage_binding()
                self._source_identity = source[1]
                self._activation_identity = active[1]
                self._activation_bytes = expected
                self._origin = None
                try:
                    # This is Hermes' existing process-identity helper. A
                    # missing dependency only omits provenance; observation
                    # keeps working and no dependency is installed here.
                    from hermes_cli.active_sessions import _own_start_time
                    started = _own_start_time()
                    pid = os.getpid()
                    if (type(started) in (int, float) and math.isfinite(started)
                            and 0 < started < 253402300800 and type(pid) is int and 0 < pid <= 2147483647):
                        self._origin = {"surface": "desktop", "pid": pid, "process_start_time": started}
                except Exception:
                    pass
                home = os.environ.get("HOME")
                self._authorization_path = (os.path.join(home, "\#(LocalHookAuthorizationStore.relativeHeaderFilePath)")
                                            if type(home) is str and home.startswith("/") else None)
                self._queue = queue.Queue(maxsize=_MAX_QUEUE)
                self._stopped = threading.Event()
                self._thread = threading.Thread(target=self._run, name="dev-island-hermes", daemon=True)

            def start(self):
                self._thread.start()

            def origin(self, platform):
                if (type(platform) is str and platform == "desktop" and self._origin is not None
                        and os.getpid() == self._origin["pid"]):
                    return dict(self._origin)
                return None

            def stop(self):
                # No joins in Hermes callbacks/unload. The daemon exits on its next bounded poll.
                self._stopped.set()

            def _active(self):
                if self._stopped.is_set():
                    return False
                try:
                    source = os.stat(_SOURCE, follow_symlinks=False)
                    active = _owned_file(_ACTIVATION, 256)
                    valid = (_storage_binding() == self._storage_identity
                             and _identity(source) == self._source_identity
                             and active is not None and active[1] == self._activation_identity
                             and active[0] == self._activation_bytes)
                    if valid:
                        return True
                except Exception:
                    # Any invalid external binding is permanent withdrawal,
                    # including malformed JSON shapes and unavailable mount APIs.
                    pass
                # Never revive an old process after disconnect/reinstall, even with identical bytes.
                self.stop()
                return False

            def enqueue(self, body, platform):
                if self._stopped.is_set():
                    return
                try:
                    self._queue.put_nowait((body, platform))
                except queue.Full:
                    pass  # Observation can be lost; never invent a terminal outcome.

            def _authorization(self):
                if self._authorization_path is None:
                    return None
                result = _owned_file(self._authorization_path, \#(LocalHookAuthorizationStore.maximumHeaderFileBytes))
                if result is None:
                    return None
                data = result[0]
                if data.endswith(b"\n"):
                    data = data[:-1]
                prefix = b"\#(LocalHookAuthorization.headerName): "
                if not data.startswith(prefix):
                    return None
                value = data[len(prefix):]
                if (len(value) != \#(LocalHookAuthorization.encodedValueByteCount)
                        or not value.startswith(b"\#(LocalHookAuthorization.versionPrefix)")
                        or any(c not in b"0123456789abcdef" for c in value[\#(LocalHookAuthorization.versionPrefix.utf8.count):])):
                    return None
                return value.decode("ascii")

            def _send(self, body, platform):
                if not self._active():
                    return
                credential = self._authorization()
                if credential is None:
                    return
                headers = {
                    "Host": "127.0.0.1:" + str(_PORT),
                    "Content-Type": "application/json",
                    "Content-Length": str(len(body)),
                    "Connection": "close",
                    "\#(LocalHooksInstaller.requestHeaderName)": "\#(LocalHooksInstaller.requestHeaderValue)",
                    "\#(LocalHookAuthorization.headerName)": credential,
                }
                headers.update(_terminal_headers(platform))
                request = ("POST /hooks/hermes HTTP/1.1\r\n" + "".join(
                    key + ": " + value + "\r\n" for key, value in headers.items()) + "\r\n").encode("ascii") + body
                # No DNS, proxies, redirects, response bodies or cookies. One total HTTP budget.
                deadline = time.monotonic() + _SEND_SECONDS
                with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as connection:
                    connection.settimeout(_SEND_SECONDS)
                    connection.connect(("127.0.0.1", _PORT))
                    if not self._active():
                        return
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        return
                    connection.settimeout(remaining)
                    connection.sendall(request)
                    # Wait for bounded response headers before the next queued event so requests
                    # cannot overtake each other merely because the server schedules two sockets.
                    response = b""
                    while b"\r\n\r\n" not in response and len(response) < 8192:
                        remaining = deadline - time.monotonic()
                        if remaining <= 0:
                            return
                        connection.settimeout(remaining)
                        part = connection.recv(min(2048, 8192 - len(response)))
                        if not part:
                            return
                        response += part

            def _run(self):
                while not self._stopped.is_set():
                    try:
                        body, platform = self._queue.get(timeout=0.1)
                    except queue.Empty:
                        continue
                    try:
                        self._send(body, platform)
                    except Exception:
                        pass  # No vendor data or credential is ever logged.
                    finally:
                        self._queue.task_done()
                # Release queued metadata when a marker is revoked or Hermes unloads the plugin.
                while True:
                    try:
                        self._queue.get_nowait()
                        self._queue.task_done()
                    except queue.Empty:
                        return

        def _callback(sender, event):
            # Hermes filters kwargs to narrow callback signatures. Prompt/history/commands
            # are never requested, traversed, encoded or retained by this observer.
            def observe(session_id=None, cwd=None, completed=None, failed=None,
                        interrupted=None, surface=None, platform=None, turn_id=None):
                try:
                    if cwd is None:
                        cwd = os.getcwd()  # Same fallback as Hermes' shell-hook envelope.
                    body = _body(event, session_id, cwd, completed, failed, interrupted, surface, turn_id,
                                 sender.origin(platform))
                    if body is not None:
                        # Approval surface="cli" is also used by Desktop; it cannot identify a terminal.
                        frontend = "cli" if type(platform) is str and platform in ("cli", "tui") else "other"
                        sender.enqueue(body, frontend)
                except Exception:
                    pass
                return None
            return observe

        def register(ctx):
            global _runtime
            if _runtime is not None:
                _runtime.stop()
            _runtime = None
            sender = None
            try:
                sender = _Sender()
                for event in _EVENTS:
                    ctx.register_hook(event, _callback(sender, event))
                ctx.on_unload(sender.stop)
                sender.start()
                _runtime = sender
            except Exception:
                if sender is not None:
                    sender.stop()
        """#.utf8)
    }
}
