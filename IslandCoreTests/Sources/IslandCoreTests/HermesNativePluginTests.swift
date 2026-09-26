import CryptoKit
import Darwin
import Foundation
import XCTest
@testable import IslandCore

final class HermesNativePluginTests: XCTestCase {
    func testRenderedFilesBindActivationToExactSourceAndDeclareOnlyObservers() throws {
        let files = HermesNativePlugin.render(port: 17_824)
        XCTAssertEqual(Set(files.keys), Set(HermesNativePlugin.fileNames))
        let source = try XCTUnwrap(files["__init__.py"])
        let digest = SHA256.hash(data: source).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(files[HermesNativePlugin.activationFileName], Data(
            "\(HermesNativePlugin.managedMarker) v1\nsha256:\(digest)\n".utf8
        ))
        let manifest = String(decoding: try XCTUnwrap(files["plugin.yaml"]), as: UTF8.self)
        XCTAssertTrue(manifest.contains("name: dev-island\n"))
        XCTAssertTrue(manifest.contains("kind: standalone\n"))
        XCTAssertFalse(manifest.contains("capabilities:"))
        XCTAssertFalse(manifest.contains("python_dependencies:"))
        for event in LocalAgentDescriptor.hermes.hookEvents {
            XCTAssertTrue(manifest.contains("  - \(event)\n"))
        }
        XCTAssertTrue(String(decoding: source, as: UTF8.self).contains("_PORT = 17824"))
        XCTAssertFalse(String(decoding: source, as: UTF8.self).contains(localHookTestAuthorization.headerValue))
    }

    func testNativeCallbacksFilterBeforeTransitAndPreserveDecoderSemantics() throws {
        let data = try runFixture("lifecycle")
        let packets = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let expected: [LocalAgentEvent.Action] = [
            .running, .running,
            .waiting(phase: "Needs approval", message: "Approval needed in Hermes Agent"),
            .running, .completed(phase: nil), .sessionEnd,
            .failed(phase: "Turn failed"), .completed(phase: "Interrupted"), .ignored, .ignored, .ignored,
        ]
        XCTAssertEqual(packets.count, expected.count)
        for (packet, action) in zip(packets, expected) {
            let body = try JSONSerialization.data(withJSONObject: packet)
            let event = try XCTUnwrap(LocalAgentDescriptor.hermes.decodeEvent(body))
            XCTAssertEqual(event.sessionId, "native-hermes-fixture")
            XCTAssertEqual(event.action, action)
            XCTAssertFalse(String(decoding: body, as: UTF8.self).contains("PRIVATE-NATIVE-FIXTURE"))
        }
    }

    func testMalformedIdentityAndNonBooleanOutcomesAreDropped() throws {
        _ = try runFixture("invalid")
    }

    func testCredentialReadsRejectUnsafeFilesAndObserveRotation() throws {
        _ = try runFixture("credentials")
    }

    func testMarkerRevocationSourceReplacementAndUnloadStopOldCallbacks() throws {
        _ = try runFixture("revocation")
    }

    func testQueueIsBoundedCallbacksDoNotWaitAndQueuedEventsRecheckRevocation() throws {
        _ = try runFixture("queue")
    }

    func testTransportIgnoresProxiesRedirectsAndResponseStallsAndScopesTerminalHints() throws {
        _ = try runFixture("transport")
    }

    /// Python is a fixture runtime, never an invocation of Hermes or its plugin manager.
    private func runFixture(_ scenario: String) throws -> Data {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") else {
            throw XCTSkip("Python is required to exercise the bundled native Hermes observer")
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("hermes-native-plugin-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        for (name, data) in HermesNativePlugin.render(port: 17_824) {
            let path = directory.appendingPathComponent(name)
            try data.write(to: path)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
        }
        let fixture = directory.appendingPathComponent("fixture.py")
        try Data(Self.pythonFixture.utf8).write(to: fixture)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", "-B", fixture.path, scenario, directory.path]
        process.currentDirectoryURL = directory
        process.environment = [
            "HOME": directory.path, "PATH": "/usr/bin:/bin",
            "HTTP_PROXY": "http://127.0.0.1:1", "HTTPS_PROXY": "http://127.0.0.1:1",
            "ALL_PROXY": "http://127.0.0.1:1",
            "__CFBundleIdentifier": "com.apple.Terminal", "TERM_PROGRAM": "Apple_Terminal",
            "TMUX": "/tmp/native-hermes-fixture,42,1", "TMUX_PANE": "%3",
        ]
        let stdout = Pipe(), stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        try process.run()
        guard ended.wait(timeout: .now() + 20) == .success else {
            Darwin.kill(process.processIdentifier, SIGKILL)
            _ = ended.wait(timeout: .now() + 2)
            XCTFail("Native plugin fixture exceeded its process deadline: \(scenario)")
            return Data()
        }
        let errors = stderr.fileHandleForReading.readDataToEndOfFile()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: errors, as: UTF8.self))
        return stdout.fileHandleForReading.readDataToEndOfFile()
    }

    private static let pythonFixture = #"""
    import importlib.util
    import inspect
    import json
    import os
    from pathlib import Path
    import socket
    import socketserver
    import sys
    import threading
    import time

    scenario, directory = sys.argv[1], Path(sys.argv[2])
    source = directory / "__init__.py"
    marker = directory / ".dev-island-active"
    original_source, original_marker = source.read_bytes(), marker.read_bytes()
    auth = directory / "Library/Application Support/island-app/local-hook-authorization.header"
    auth.parent.mkdir(parents=True, mode=0o700)
    credential = b"X-Dev-Island-Authorization: v1." + b"a" * 64 + b"\n"

    def write(path, data):
        path.write_bytes(data)
        path.chmod(0o600)

    write(auth, credential)

    class Receiver(socketserver.ThreadingTCPServer):
        allow_reuse_address = True
        daemon_threads = True
        def __init__(self):
            self.requests = []
            self.lock = threading.Lock()
            self.response = b""
            self.stall = False
            super().__init__(("127.0.0.1", 0), Handler)
            self.thread = threading.Thread(target=self.serve_forever, kwargs={"poll_interval": 0.02}, daemon=True)
            self.thread.start()

    class Handler(socketserver.BaseRequestHandler):
        def handle(self):
            self.request.settimeout(2)
            data = b""
            while b"\r\n\r\n" not in data and len(data) <= 24576:
                part = self.request.recv(4096)
                if not part:
                    return
                data += part
            head, body = data.split(b"\r\n\r\n", 1)
            lines = head.decode("ascii").split("\r\n")
            headers = dict(line.split(": ", 1) for line in lines[1:])
            length = int(headers["Content-Length"])
            while len(body) < length and len(body) <= 16384:
                part = self.request.recv(4096)
                if not part:
                    return
                body += part
            with self.server.lock:
                self.server.requests.append((lines[0], headers, body))
            if self.server.stall:
                time.sleep(2)
            if self.server.response:
                try:
                    self.request.sendall(self.server.response)
                except OSError:
                    pass

    server = Receiver()

    def eventually(predicate):
        end = time.monotonic() + 3
        while time.monotonic() < end:
            if predicate():
                return
            time.sleep(0.005)
        assert predicate(), "fixture condition timed out"

    class Context:
        def __init__(self):
            self.hooks, self.unload = {}, None
        def register_hook(self, event, callback):
            self.hooks[event] = callback
        def on_unload(self, callback):
            self.unload = callback

    def load():
        spec = importlib.util.spec_from_file_location("native_fixture", source)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        # An ephemeral fixture port; production has its renderer-pinned constant.
        module._PORT = server.server_address[1]
        ctx = Context()
        module.register(ctx)
        assert set(ctx.hooks) == set(module._EVENTS)
        assert module._runtime is not None
        return module, ctx

    def fire(ctx, event="pre_llm_call", **values):
        payload = {"session_id": "native-hermes-fixture", "cwd": "/fixture/work", "platform": "desktop"}
        payload.update(values)
        callback = ctx.hooks[event]
        # Mirrors Hermes PluginDispatchMixin._hook_callback_kwargs at the reviewed source pin.
        names = inspect.signature(callback).parameters
        assert not any(p.kind == inspect.Parameter.VAR_KEYWORD for p in names.values())
        result = callback(**{key: value for key, value in payload.items() if key in names})
        assert result is None, "observer returned a directive"

    def drained(module):
        eventually(lambda: module._runtime._queue.unfinished_tasks == 0)

    module, ctx = load()
    try:
        if scenario == "lifecycle":
            sentinel = "PRIVATE-NATIVE-FIXTURE"
            cases = [(event, {}) for event in module._EVENTS]
            cases[4] = ("on_session_end", {"completed": True, "failed": False, "interrupted": False})
            cases += [("on_session_end", {"failed": True}), ("on_session_end", {"interrupted": True}),
                      ("pre_approval_request", {"surface": "smart"}),
                      ("post_approval_response", {"surface": "smart"}), ("on_session_end", {})]
            for event, fields in cases:
                fire(ctx, event, **fields, session_id=" native-hermes-fixture ",
                     user_message=sentinel, conversation_history=[sentinel] * 100000,
                     command=sentinel, error=sentinel, title=sentinel)
            drained(module)
            eventually(lambda: len(server.requests) == len(cases))
            packets = []
            for line, headers, body in server.requests:
                assert line == "POST /hooks/hermes HTTP/1.1"
                assert headers["X-Dev-Island-Authorization"] == "v1." + "a" * 64
                assert len(body) < 512 and sentinel.encode() not in body
                packet = json.loads(body)
                assert set(packet) <= {"hook_event_name", "session_id", "cwd", "extra"}
                assert set(packet.get("extra", {})) <= {"completed", "failed", "interrupted", "surface"}
                packets.append(packet)
            print(json.dumps(packets))

        elif scenario == "invalid":
            for session in (None, "", " \n", "a" * 257, "é" * 129, "id\nline", 42, ["id"]):
                fire(ctx, session_id=session, session_key="must-not-fallback")
            for flag in (1, "true", [], {}):
                fire(ctx, "on_session_end", completed=flag)
            drained(module)
            assert not server.requests
            fire(ctx, cwd="relative-path")
            eventually(lambda: len(server.requests) == 1)
            assert "cwd" not in json.loads(server.requests[0][2])

        elif scenario == "credentials":
            for kind in ("missing", "symlink", "hardlink", "public", "fifo", "directory", "oversize", "bad", "multiline"):
                auth.unlink()
                peer = auth.with_name("peer")
                if kind in ("symlink", "hardlink"):
                    write(peer, credential)
                    if kind == "symlink":
                        auth.symlink_to(peer)
                    else:
                        os.link(peer, auth)
                elif kind == "public":
                    write(auth, credential)
                    auth.chmod(0o644)
                elif kind == "fifo":
                    os.mkfifo(auth, 0o600)
                elif kind == "directory":
                    auth.mkdir(mode=0o700)
                elif kind == "oversize":
                    write(auth, b"a" * 129)
                elif kind == "bad":
                    write(auth, credential.replace(b"aaaa", b"AAAA", 1))
                elif kind == "multiline":
                    write(auth, credential + b"x\n")
                fire(ctx)
                drained(module)
                assert not server.requests, kind
                if kind == "directory":
                    auth.rmdir()
                elif kind != "missing":
                    auth.unlink()
                if peer.exists():
                    peer.unlink()
                write(auth, credential)
            fire(ctx)
            eventually(lambda: len(server.requests) == 1)
            rotated = auth.with_name("rotated")
            write(rotated, credential.replace(b"a" * 64, b"b" * 64))
            os.replace(rotated, auth)
            fire(ctx)
            eventually(lambda: len(server.requests) == 2)
            assert server.requests[1][1]["X-Dev-Island-Authorization"] == "v1." + "b" * 64

        elif scenario == "revocation":
            for kind in ("removed", "replaced", "source-replaced", "symlink", "unload"):
                old = module._runtime
                if kind == "removed":
                    marker.unlink()
                elif kind == "replaced":
                    replacement = marker.with_name("replacement")
                    write(replacement, original_marker)
                    os.replace(replacement, marker)
                elif kind == "source-replaced":
                    replacement = source.with_name("replacement")
                    write(replacement, original_source)
                    os.replace(replacement, source)
                elif kind == "symlink":
                    marker.unlink()
                    replacement = marker.with_name("replacement")
                    write(replacement, original_marker)
                    marker.symlink_to(replacement)
                else:
                    ctx.unload()
                fire(ctx)
                eventually(lambda: old._stopped.is_set())
                eventually(lambda: not old._thread.is_alive())
                assert not server.requests, kind
                if marker.is_symlink():
                    marker.unlink()
                write(marker, original_marker)
                fire(ctx)
                assert old._queue.empty(), "revoked sender revived"
                module, ctx = load()

        elif scenario == "queue":
            sender = module._runtime
            entered, release = threading.Event(), threading.Event()
            send = sender._send
            def stalled(body, platform):
                entered.set()
                release.wait(3)
                send(body, platform)
            sender._send = stalled
            fire(ctx)
            assert entered.wait(2)
            started = time.monotonic()
            for n in range(1000):
                fire(ctx, session_id="queue-" + str(n))
            assert time.monotonic() - started < 1, "callback waited for transport"
            assert sender._queue.qsize() == module._MAX_QUEUE == 64
            marker.unlink()
            release.set()
            eventually(lambda: not sender._thread.is_alive())
            assert sender._queue.empty() and sender._queue.unfinished_tasks == 0
            assert not server.requests, "queued event passed revocation"

        elif scenario == "transport":
            redirect = Receiver()
            try:
                server.response = ("HTTP/1.1 307 Temporary Redirect\r\nLocation: http://127.0.0.1:%d/leak\r\n"
                                   "Content-Length: 0\r\n\r\n" % redirect.server_address[1]).encode()
                fire(ctx, platform="cli")
                drained(module)
                eventually(lambda: len(server.requests) == 1)
                assert not redirect.requests
                headers = server.requests[0][1]
                assert headers["X-Dev-Island-Terminal-Bundle"] == "com.apple.Terminal"
                assert headers["X-Dev-Island-Tmux-Pane"] == "%3"
                for platform, surface in (("desktop", "cli"), (None, "cli"), ("gateway", "gateway")):
                    fire(ctx, "pre_approval_request", platform=platform, surface=surface)
                drained(module)
                eventually(lambda: len(server.requests) == 4)
                for _, headers, _ in server.requests[1:]:
                    assert not any(key.startswith("X-Dev-Island-Terminal") or key.startswith("X-Dev-Island-Tmux")
                                   for key in headers)
                # A peer that keeps the socket open without responding reaches the total deadline.
                server.response = b""
                server.stall = True
                started = time.monotonic()
                fire(ctx)
                drained(module)
                elapsed = time.monotonic() - started
                assert 0.8 <= elapsed < 1.5
                eventually(lambda: len(server.requests) == 5)
                server.shutdown()
                server.server_close()
                started = time.monotonic()
                fire(ctx)
                drained(module)
                assert time.monotonic() - started < 1.5
            finally:
                redirect.shutdown()
                redirect.server_close()
        else:
            raise AssertionError("unknown fixture scenario")
    finally:
        ctx.unload()
        server.shutdown()
        server.server_close()
    """#
}
