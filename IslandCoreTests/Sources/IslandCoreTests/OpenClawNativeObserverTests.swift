import Foundation
import XCTest
@testable import IslandCore

final class OpenClawNativeObserverTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let root = ProcessInfo.processInfo.environment["DEV_ISLAND_TEST_TMPDIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? repo.appendingPathComponent(".build/native-observer-tests", isDirectory: true)
        directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for file in OpenClawHookPack.render(port: 17_824).files {
            try file.data.write(to: directory.appendingPathComponent(file.name))
        }
        let credential = directory.appendingPathComponent(LocalHookAuthorizationStore.relativeHeaderFilePath)
        try FileManager.default.createDirectory(at: credential.deletingLastPathComponent(), withIntermediateDirectories: true)
        try localHookTestAuthorization.headerFileData.write(to: credential)
    }

    override func tearDownWithError() throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    func testUserRunUsesOnlyMetadataAndExplicitTerminalEvidence() throws {
        try runNode(#"""
        const privatePayload = new Proxy({}, { get() { throw new Error('payload must not be read') } })
        const ctx = context('one')
        Object.defineProperty(ctx, 'senderId', { get() { throw new Error('sender must not be read') } })
        assert.equal(before(privatePayload, ctx), undefined)
        lifecycle('one', 1, { phase: 'start' })
        lifecycle('one', 2, { phase: 'finishing' })
        await until(1)
        assert.equal(requests.length, 1)
        const data = { phase: 'end', aborted: false, stopReason: 'end_turn' }
        Object.defineProperty(data, 'error', { get() { throw new Error('error content must not be read') } })
        lifecycle('one', 3, data)
        lifecycle('one', 4, { phase: 'end' })
        await until(2)
        assert.deepEqual(requests.map(r => r.body.event), ['run:start', 'run:end'])
        for (const { body, options, url } of requests) {
          assert.deepEqual(Object.keys(body).sort(), ['cwd', 'event', 'event_sequence', 'observer_id', 'run_id', 'schema_version', 'session_id', 'session_key'])
          assert.equal(body.schema_version, 2)
          assert.equal(body.run_id, 'one')
          assert.equal(body.session_id, 'transcript-one')
          assert.equal(body.cwd, '/synthetic/project')
          assert.match(body.observer_id, /^[0-9a-f-]{36}$/)
          assert.equal(url, 'http://127.0.0.1:17824/hooks/openclaw')
          assert.equal(options.redirect, 'error')
          assert.equal(options.headers['X-Dev-Island-Authorization'], 'v1.' + 'a'.repeat(64))
          assert(options.signal instanceof AbortSignal)
        }
        assert.deepEqual(requests.map(r => r.body.event_sequence), [1, 2])
        assert.equal(requests[0].body.observer_id, requests[1].body.observer_id)
        """#)
    }

    func testAmbiguousFallbackWithdrawsThenRetryCanRegisterAgain() throws {
        try runNode(#"""
        before({}, context('retry'))
        lifecycle('retry', 1, { phase: 'error', error: 'PRIVATE PROVIDER ERROR' })
        lifecycle('retry', 2, { phase: 'end' })
        before({}, context('retry'))
        lifecycle('retry', 1, { phase: 'error' }) // delayed old event cannot retire the retry
        lifecycle('retry', 3, { phase: 'end', aborted: true, stopReason: 'timeout' })
        before({}, context('retry'))
        lifecycle('retry', 4, { phase: 'end', replayInvalid: true })
        before({}, context('retry'))
        lifecycle('retry', 5, { phase: 'end', livenessState: 'abandoned' })
        before({}, context('retry'))
        lifecycle('retry', 6, { phase: 'end', stopReason: 'end_turn' })
        before({}, context('invalid-status'))
        lifecycle('invalid-status', 1, { phase: 'end', status: 'failed' })
        before({}, context('invalid-liveness'))
        lifecycle('invalid-liveness', 1, { phase: 'end', livenessState: 'paused' })
        await until(14)
        assert.deepEqual(requests.map(r => r.body.event), [
          'run:start', 'run:unobserved', 'run:start', 'run:unobserved',
          'run:start', 'run:unobserved', 'run:start', 'run:unobserved', 'run:start', 'run:end',
          'run:start', 'run:unobserved', 'run:start', 'run:unobserved',
        ])
        assert.deepEqual(requests.map(r => r.body.event_sequence), Array.from({ length: 14 }, (_, i) => i + 1))
        assert(!JSON.stringify(requests).includes('PRIVATE'))
        """#)
    }

    func testOnlyClassifiedUserRunsAndMatchingLifecycleCanChangeState() throws {
        try runNode(#"""
        for (const trigger of ['heartbeat', 'cron', undefined, 'unknown']) before({}, { ...context('skip-' + trigger), trigger })
        for (const key of ['agent:main:heartbeat', 'agent:main:cron:1', 'agent:main:subagent:1', 'main', 'agent:main:', 'agent:main:bad\nkey']) {
          before({}, { ...context('skip-' + key), sessionKey: key })
        }
        lifecycle('unregistered', 1, { phase: 'end' })
        await handler({ type: 'agent', action: 'bootstrap', sessionKey: key, context: {} })
        await handler({ type: 'message', action: 'sent', sessionKey: key, context: { success: true } })
        before({}, context('user-a'))
        before({}, context('user-b'))
        before({}, { ...context('user-a'), trigger: 'heartbeat' })
        lifecycle('user-b', 1, { phase: 'end' }, { sessionKey: 'agent:main:other' })
        lifecycle('user-b', 2, { phase: 'end' }, { sessionId: 'other-transcript' })
        lifecycle('user-b', 0, { phase: 'end' })
        lifecycle('user-b', 3, { phase: 'end', status: 'cancelled', aborted: true })
        await until(4)
        assert.deepEqual(requests.map(r => [r.body.run_id, r.body.event]), [
          ['user-a', 'run:start'], ['user-b', 'run:start'], ['user-a', 'run:unobserved'], ['user-b', 'run:cancelled'],
        ])
        """#)
    }

    func testResetSharesIdentityAndOrderingAcrossIndependentModuleLoads() throws {
        try runNode(#"""
        const duplicate = await import(new URL('observer.mjs?independent-loader=1', process.env.OBSERVER_ENTRY).href)
        duplicate.observer.start(context('old'))
        await handler({ type: 'command', action: 'reset', sessionKey: key, context: {
          previousSessionEntry: { sessionId: 'transcript-one' }, sessionEntry: { sessionId: 'transcript-two' },
        } })
        lifecycle('old', 1, { phase: 'end' })
        before({}, context('old'))
        before({}, context('same-transcript'))
        lifecycle('same-transcript', 1, { phase: 'end' })
        before({}, { ...context('new'), sessionId: 'transcript-two' })
        lifecycle('new', 1, { phase: 'end' }, { sessionId: 'transcript-two' })
        await until(6)
        assert.deepEqual(requests.map(r => r.body.event), ['run:start', 'command:reset', 'run:start', 'run:end', 'run:start', 'run:end'])
        assert.equal(new Set(requests.map(r => r.body.observer_id)).size, 1)
        assert.deepEqual(requests.map(r => r.body.event_sequence), [1, 2, 3, 4, 5, 6])
        assert.equal(requests[1].body.run_id, undefined)
        assert.equal(requests[1].body.session_id, 'transcript-one')
        assert.equal(requests[2].body.run_id, 'same-transcript')
        assert.equal(requests[4].body.run_id, 'new')
        """#)
    }

    func testQueueIsNonblockingAndPreservesResetOrderWhileNetworkIsStalled() throws {
        try runNode(#"""
        let release
        const gate = new Promise(resolve => { release = resolve })
        globalThis.fetch = async (url, options) => {
          const body = JSON.parse(options.body)
          requests.push({ body, url, options })
          if (body.event === 'run:start') await gate
          return { ok: true }
        }
        before({}, context('ordered'))
        lifecycle('ordered', 1, { phase: 'end' })
        await handler({ type: 'command', action: 'new', sessionKey: key, context: { sessionId: 'transcript-one' } })
        await until(1)
        await new Promise(resolve => setTimeout(resolve, 30))
        assert.equal(requests.length, 1)
        release()
        await until(3)
        assert.deepEqual(requests.map(r => r.body.event), ['run:start', 'run:end', 'command:new'])
        """#)
    }

    func testTransportAndRunBookkeepingAreBoundedWithoutEvictingActiveRuns() throws {
        try runNode(#"""
        let release
        const gate = new Promise(resolve => { release = resolve })
        globalThis.fetch = async (url, options) => {
          requests.push({ url, options, body: JSON.parse(options.body) })
          await gate
          return { ok: true }
        }
        for (let i = 0; i < 32; i++) before({}, context('bounded-' + i))
        for (let i = 0; i < 32; i++) lifecycle('bounded-' + i, 1, { phase: 'end' })
        // 32 accepted starts plus their reserved 32 terminal packets saturate transport.
        await handler({ type: 'command', action: 'reset', sessionKey: key, context: { sessionId: 'transcript-one' } })
        await until(1)
        release()
        await until(65)
        assert.equal(requests.filter(r => r.body.event === 'run:start').length, 32)
        assert.equal(requests.filter(r => r.body.event === 'run:end').length, 32, 'every accepted start retains a terminal slot')
        assert.equal(requests[64].body.event, 'command:reset', 'reset deferral preserves order without dropping it')
        assert.deepEqual(requests.map(r => r.body.event_sequence), Array.from({ length: 65 }, (_, i) => i + 1))
        before({}, context('room-after-reset'))
        lifecycle('room-after-reset', 1, { phase: 'end' })
        await until(67)
        assert.deepEqual(requests.slice(65).map(r => [r.body.run_id, r.body.event]), [
          ['room-after-reset', 'run:start'], ['room-after-reset', 'run:end'],
        ])
        """#)
    }

    func testRejectedConcurrentStartWithdrawsSessionUntilResetInsteadOfFalseCompletion() throws {
        try runNode(#"""
        for (let i = 0; i < 32; i++) before({}, context('covered-' + i))
        // This genuine user run cannot be admitted while the other 32 starts reserve terminals.
        before({}, context('lost-concurrent-run'))
        for (let i = 0; i < 32; i++) lifecycle('covered-' + i, 1, { phase: 'end' })
        await until(64)
        assert.equal(requests.filter(r => r.body.event === 'run:start').length, 32)
        assert.equal(requests.filter(r => r.body.event === 'run:unobserved').length, 32)
        assert(!requests.some(r => r.body.event === 'run:end'))
        before({}, context('still-gapped'))
        lifecycle('still-gapped', 1, { phase: 'end' })
        await new Promise(resolve => setTimeout(resolve, 30))
        assert.equal(requests.length, 64)
        await handler({ type: 'command', action: 'reset', sessionKey: key, context: { sessionId: 'transcript-one' } })
        before({}, context('coverage-restored'))
        lifecycle('coverage-restored', 1, { phase: 'end' })
        await until(67)
        assert.deepEqual(requests.slice(64).map(r => r.body.event), ['command:reset', 'run:start', 'run:end'])
        """#)
    }

    private func runNode(_ body: String) throws {
        let nodeCandidates = [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/node-v22.22.1-darwin-arm64/bin/node"),
        ] + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":")
            .map { URL(fileURLWithPath: String($0)).appendingPathComponent("node") }
        guard let node = nodeCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            throw XCTSkip("OpenClaw native observer verification requires Node")
        }
        let setup = #"""
        import assert from 'node:assert/strict'
        const requests = []
        globalThis.fetch = async (url, options) => {
          requests.push({ url, options, body: JSON.parse(options.body) })
          return { ok: true }
        }
        const hooks = new Map()
        let subscription
        const plugin = (await import(process.env.OBSERVER_ENTRY)).default
        const handler = (await import(process.env.OBSERVER_HANDLER)).default
        plugin.register({
          on(name, hook) { hooks.set(name, hook) },
          agent: { events: { registerAgentEventSubscription(value) { subscription = value } } },
        })
        assert.deepEqual([...hooks.keys()], ['before_agent_run'])
        assert.deepEqual(subscription.streams, ['lifecycle'])
        const before = hooks.get('before_agent_run')
        const key = 'agent:main:qa-conversation'
        const context = runId => ({ runId, sessionKey: key, sessionId: 'transcript-one', trigger: 'user', workspaceDir: '/synthetic/project' })
        const lifecycle = (runId, seq, data, extras = {}) => subscription.handle({ stream: 'lifecycle', runId, seq, data, sessionKey: key, sessionId: 'transcript-one', ...extras })
        const until = async count => {
          const deadline = Date.now() + 3000
          while (requests.length < count && Date.now() < deadline) await new Promise(resolve => setTimeout(resolve, 5))
          assert.equal(requests.length, count)
        }
        """#
        let script = directory.appendingPathComponent("verify.mjs")
        try Data((setup + "\n" + body + "\n").utf8).write(to: script)
        let process = Process()
        process.executableURL = node
        process.arguments = [script.path]
        process.environment = [
            "HOME": directory.path,
            "PATH": "/usr/bin:/bin",
            "TMPDIR": directory.path,
            "OBSERVER_ENTRY": directory.appendingPathComponent(OpenClawHookPack.pluginEntryFileName).absoluteString,
            "OBSERVER_HANDLER": directory.appendingPathComponent(OpenClawHookPack.handlerFileName).absoluteString,
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let stderr = Pipe()
        process.standardError = stderr
        try process.run()
        let watchdog = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: watchdog)
        process.waitUntilExit()
        watchdog.cancel()
        let errors = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, errors)
    }
}
