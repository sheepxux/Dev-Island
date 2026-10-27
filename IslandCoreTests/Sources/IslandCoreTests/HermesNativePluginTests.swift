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
            XCTAssertEqual(event.generationId, "native-turn-fixture")
            XCTAssertTrue(event.rejectsSupersededGenerationRestart)
            XCTAssertEqual(event.action, action)
            XCTAssertFalse(String(decoding: body, as: UTF8.self).contains("PRIVATE-NATIVE-FIXTURE"))
        }
    }

    func testMalformedIdentityAndNonBooleanOutcomesAreDropped() throws {
        _ = try runFixture("invalid")
    }

    func testNativeMissingAndEmptyLegacyTurnContextsRemainUnversioned() throws {
        let data = try runFixture("legacy-turn")
        let packets = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(packets.count, 2)
        for packet in packets {
            let event = try XCTUnwrap(LocalAgentDescriptor.hermes.decodeEvent(
                try JSONSerialization.data(withJSONObject: packet)))
            XCTAssertNil(event.generationId)
            XCTAssertFalse(event.rejectsSupersededGenerationRestart)
            XCTAssertEqual(event.action, .running)
        }
    }

    func testProcessOriginIsOptionalDesktopOnlyAndDoesNotSurviveFork() throws {
        let data = try runFixture("origin")
        let packets = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(packets.count, 8)
        for (index, packet) in packets.enumerated() {
            let event = try XCTUnwrap(LocalAgentDescriptor.hermes.decodeEvent(
                try JSONSerialization.data(withJSONObject: packet)))
            XCTAssertEqual(event.action, .running)
            if index == 0 {
                let origin = try XCTUnwrap(event.runtimeOrigin)
                XCTAssertGreaterThan(origin.pid, 0)
                XCTAssertEqual(origin.processStartMicroseconds, 1_790_000_000_125_000)
            } else {
                XCTAssertNil(event.runtimeOrigin)
            }
        }
    }

    func testCredentialReadsRejectUnsafeFilesAndObserveRotation() throws {
        _ = try runFixture("credentials")
    }

    func testMarkerRevocationSourceReplacementAndUnloadStopOldCallbacks() throws {
        _ = try runFixture("revocation")
    }

    func testExternalLeafRelocationVolumeRevocationAndRollbackNeverReviveRetainedSenders() throws {
        _ = try runFixture("external-relocation")
    }

    func testExternalStorageGuardUsesTheNativeDarwinVolumeABIAndHonorsHostOwnershipFlags() throws {
        _ = try runFixture("external-native-volume")
    }

    func testExternalStorageKeepsDeliveringAfterARestartRenumbersDevices() throws {
        _ = try runFixture("external-restart")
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
        let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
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
        if scenario == "external-native-volume" {
            let volume = try HermesPluginStorageVolume.live(directory)
            try JSONEncoder().encode(volume).write(to: directory.appendingPathComponent("actual-volume.json"))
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
    import types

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

    if scenario == "origin":
        package = types.ModuleType("hermes_cli")
        package.__path__ = []
        active_sessions = types.ModuleType("hermes_cli.active_sessions")
        active_sessions._own_start_time = lambda: 1790000000.125
        sys.modules["hermes_cli"] = package
        sys.modules["hermes_cli.active_sessions"] = active_sessions

    if scenario in ("external-relocation", "external-native-volume", "external-restart"):
        # Fixture the vendor's manifest-relative loader path; no Hermes import or CLI.
        plugin_leaf = directory / "profile/plugins/dev-island"
        plugin_leaf.mkdir(parents=True, mode=0o700)
        write(plugin_leaf / "__init__.py", original_source)
        write(plugin_leaf / ".dev-island-active", original_marker)
        source = plugin_leaf / "__init__.py"
        marker = plugin_leaf / ".dev-island-active"
        # Exercise the real storage-binding validator while isolating the host's
        # mount flags. The fixture never enables ownership or mounts a volume.
        import ctypes
        native_volume = {"flags": 0x00001000, "fsid": (11, 22), "mount": b""}
        original_cdll = ctypes.CDLL
        def fixture_statfs(fd, output):
            os.fstat(fd)  # The production validator still opens and verifies the real payload FD.
            mount = output._obj
            mount.flags = native_volume["flags"]
            mount.fsid[0], mount.fsid[1] = native_volume["fsid"]
            mount.mount = native_volume["mount"]
            return 0
        class FixtureSymbols:
            def __getattr__(self, name):
                import platform
                expected = "fstatfs" if platform.machine().lower() in ("arm64", "aarch64") else "fstatfs$INODE64"
                if name != expected:
                    raise AttributeError(name)
                return fixture_statfs
        ctypes.CDLL = lambda *args, **kwargs: FixtureSymbols()

    module, ctx = load()
    try:
        if scenario == "origin":
            for platform in ("desktop", "cli", "tui", None):
                fire(ctx, platform=platform, turn_id="origin-turn")
            real_getpid = module.os.getpid
            try:
                module.os.getpid = lambda: real_getpid() + 1
                fire(ctx, turn_id="origin-turn")
            finally:
                module.os.getpid = real_getpid
            drained(module)
            ctx.unload()
            for invalid in (True, float("nan"), None):
                active_sessions._own_start_time = lambda value=invalid: value
                module, ctx = load()
                fire(ctx, turn_id="origin-turn")
                drained(module)
                ctx.unload()
            eventually(lambda: len(server.requests) == 8)
            packets = [json.loads(request[2]) for request in server.requests]
            assert set(packets[0]["origin"]) == {"surface", "pid", "process_start_time"}
            assert all("origin" not in packet for packet in packets[1:])
            print(json.dumps(packets))
        elif scenario == "lifecycle":
            sentinel = "PRIVATE-NATIVE-FIXTURE"
            cases = [(event, {}) for event in module._EVENTS]
            cases[4] = ("on_session_end", {"completed": True, "failed": False, "interrupted": False})
            cases += [("on_session_end", {"failed": True}), ("on_session_end", {"interrupted": True}),
                      ("pre_approval_request", {"surface": "smart"}),
                      ("post_approval_response", {"surface": "smart"}), ("on_session_end", {})]
            for event, fields in cases:
                fire(ctx, event, **fields, session_id=" native-hermes-fixture ",
                     turn_id=" native-turn-fixture ",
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
                assert set(packet) <= {"hook_event_name", "session_id", "turn_id", "cwd", "extra"}
                assert set(packet.get("extra", {})) <= {"completed", "failed", "interrupted", "surface"}
                packets.append(packet)
            print(json.dumps(packets))

        elif scenario == "invalid":
            for session in (None, "", " \n", "a" * 257, "é" * 129, "id\nline", 42, ["id"]):
                fire(ctx, session_id=session, session_key="must-not-fallback")
            for flag in (1, "true", [], {}):
                fire(ctx, "on_session_end", completed=flag)
            for turn in (" ", "a" * 257, "é" * 129, "id\nline", "id\u200bline", 42, ["turn"]):
                fire(ctx, turn_id=turn)
            drained(module)
            assert not server.requests
            fire(ctx, cwd="relative-path")
            eventually(lambda: len(server.requests) == 1)
            assert "cwd" not in json.loads(server.requests[0][2])

        elif scenario == "legacy-turn":
            fire(ctx, "post_approval_response")
            fire(ctx, "post_approval_response", turn_id="")
            drained(module)
            eventually(lambda: len(server.requests) == 2)
            packets = [json.loads(body) for _, _, body in server.requests]
            assert all("turn_id" not in packet for packet in packets)
            print(json.dumps(packets))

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

        elif scenario in ("external-relocation", "external-native-volume", "external-restart"):
            old_module, old_ctx = module, ctx
            # The managed locator records the physical target. Foundation may
            # pass /var while realpath returns /private/var on macOS.
            external = Path(os.path.realpath(directory / "external payload/dev-island"))
            external.parent.mkdir(mode=0o700)
            external.mkdir(mode=0o700)
            write(external / "__init__.py", original_source)
            write(external / ".dev-island-active", original_marker)
            backup = plugin_leaf.with_name("retired-dev-island")
            marker.unlink()
            plugin_leaf.rename(backup)
            plugin_leaf.symlink_to(external, target_is_directory=True)
            def directory_identity(path):
                info = path.lstat()
                return {"device": info.st_dev, "inode": info.st_ino}
            binding = {"schema": 1, "connector": "hermes", "profile": str(plugin_leaf.parent.parent),
                       "base": directory_identity(external.parent), "payload": directory_identity(external),
                       "link": directory_identity(plugin_leaf), "generation": "00000000-0000-0000-0000-000000000001",
                       "volume": {"identifier": "fixture-volume", "mountURL": external.parent.as_uri(),
                                  "enforcesOwnership": True, "isLocal": True, "isExternal": True,
                                  "fileSystemID": [11, 22]}}
            if scenario == "external-native-volume":
                binding["volume"] = json.loads((directory / "actual-volume.json").read_text())
            if scenario == "external-restart":
                # Recorded before a restart: macOS has since renumbered every device.
                for key in ("base", "payload", "link"):
                    binding[key]["device"] += 2
                binding["volume"]["fileSystemID"] = [33, 44]
            binding_bytes = json.dumps(binding).encode()
            write(external.parent / "location.json", binding_bytes)
            native_volume["mount"] = str(external.parent).encode()
            # Path.is_dir and a manifest-relative __init__ path mirror the reviewed loader.
            assert plugin_leaf.is_dir() and plugin_leaf.is_symlink()
            write(auth, credential.replace(b"a" * 64, b"b" * 64))
            fire(old_ctx, session_id="retired-before-move")
            eventually(lambda: old_module._runtime._stopped.is_set())
            eventually(lambda: not old_module._runtime._thread.is_alive())
            assert not server.requests, "retained internal sender survived relocation"

            if scenario == "external-native-volume":
                # This wrapper records the selected ABI symbol and delegates to real libc.
                # A noowners host should reject the binding; no volume flags are changed.
                import platform
                symbols = []
                class NativeSymbols:
                    def __init__(self):
                        self.library = original_cdll(None)
                    def __getattr__(self, name):
                        symbols.append(name)
                        return getattr(self.library, name)
                ctypes.CDLL = lambda *args, **kwargs: NativeSymbols()
                usable = binding["volume"]["enforcesOwnership"] and binding["volume"]["isLocal"]
                try:
                    observed = module._storage_binding()
                    assert usable and observed is not None, "host flags unexpectedly admitted storage"
                except ValueError:
                    assert not usable, "native ABI rejected an ownership-enforcing local volume"
                expected_symbol = "fstatfs" if platform.machine().lower() in ("arm64", "aarch64") else "fstatfs$INODE64"
                assert symbols and set(symbols) == {expected_symbol}, symbols
                ctypes.CDLL = original_cdll
            else:
                module, ctx = load()
                assert module._SOURCE == str(source.absolute())
                assert Path(module._SOURCE).parent.is_symlink(), "fixture lost the vendor discovery alias"
                fire(ctx, session_id="external-after-move")
                drained(module)
                eventually(lambda: len(server.requests) == 1)
                assert json.loads(server.requests[0][2])["session_id"] == "external-after-move"
                assert server.requests[0][1]["X-Dev-Island-Authorization"] == "v1." + "b" * 64

                # Ownership can change without changing uid, inode, source or marker bytes.
                native_volume["flags"] |= 0x00200000
                fire(ctx, session_id="noowners-must-not-transmit")
                eventually(lambda: module._runtime._stopped.is_set())
                eventually(lambda: not module._runtime._thread.is_alive())
                assert len(server.requests) == 1, "noowners volume remained active"
                native_volume["flags"] = 0x00001000
                fire(ctx, session_id="restored-volume-old-worker")
                assert module._runtime._queue.empty(), "mount restoration revived a stopped worker"
                module, ctx = load()
                fire(ctx, session_id="fresh-after-volume-restoration")
                drained(module)
                eventually(lambda: len(server.requests) == 2)

                for invalid in (b"[]", b'{"schema":1,"connector":"hermes","profile":"/missing"}'):
                    write(external.parent / "location.json", invalid)
                    fire(ctx, session_id="invalid-binding-must-not-transmit")
                    eventually(lambda: module._runtime._stopped.is_set())
                    eventually(lambda: not module._runtime._thread.is_alive())
                    assert len(server.requests) == 2, "invalid binding remained active"
                    write(external.parent / "location.json", binding_bytes)
                    fire(ctx, session_id="restored-binding-old-worker")
                    assert module._runtime._queue.empty(), "binding restoration revived a stopped worker"
                    module, ctx = load()

                # Restoring identical bytes after a failed transaction cannot revive either worker.
                external_module, external_ctx = module, ctx
                plugin_leaf.unlink()
                backup.rename(plugin_leaf)
                write(marker, original_marker)
                fire(external_ctx, session_id="retired-after-rollback")
                eventually(lambda: external_module._runtime._stopped.is_set())
                eventually(lambda: not external_module._runtime._thread.is_alive())
                fire(old_ctx, session_id="retired-before-move")
                assert old_module._runtime._queue.empty()
                assert len(server.requests) == 2, "rollback revived a retained sender"
                module, ctx = load()
                fire(ctx, session_id="fresh-after-rollback")
                drained(module)
                eventually(lambda: len(server.requests) == 3)
                assert json.loads(server.requests[2][2])["session_id"] == "fresh-after-rollback"
                ctypes.CDLL = original_cdll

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
