import Foundation
import XCTest
@testable import IslandCore

final class OpenClawNativeObserverTests: XCTestCase {
    private var directory: URL!
    private var packDirectory: URL!

    override func setUpWithError() throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let root = ProcessInfo.processInfo.environment["DEV_ISLAND_TEST_TMPDIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? repo.appendingPathComponent(".build/native-observer-tests", isDirectory: true)
        directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        packDirectory = directory.appendingPathComponent(".openclaw/hooks/dev-island", isDirectory: true)
        try FileManager.default.createDirectory(at: packDirectory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        for file in OpenClawHookPack.render(port: 17_824).files {
            let url = packDirectory.appendingPathComponent(file.name)
            try file.data.write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        // The production entry uses the host's public SDK alias. Give this
        // native Node fixture an isolated package; it must never start a client.
        let sdk = directory.appendingPathComponent("node_modules/openclaw")
        try FileManager.default.createDirectory(at: sdk, withIntermediateDirectories: true)
        try Data(#"{"name":"openclaw","type":"module","exports":{"./plugin-sdk/gateway-runtime":"./gateway-runtime.js"}}"#.utf8)
            .write(to: sdk.appendingPathComponent("package.json"))
        try Data("""
        export function createOperatorApprovalsGatewayClient() { throw new Error("unexpected approval factory") }
        export function startGatewayClientWhenEventLoopReady() { throw new Error("unexpected approval start") }
        """.utf8).write(to: sdk.appendingPathComponent("gateway-runtime.js"))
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
          assert.deepEqual(Object.keys(body).sort(), ['cwd', 'event', 'event_sequence', 'loaded_storage', 'observer_id', 'plugin_build', 'run_id', 'schema_version', 'session_id', 'session_key'])
          assert.equal(body.schema_version, 2)
          assert.equal(body.run_id, 'one')
          assert.equal(body.session_id, 'transcript-one')
          assert.equal(body.cwd, '/synthetic/project')
          assert.match(body.observer_id, /^[0-9a-f-]{36}$/)
          assert.match(body.plugin_build, /^[0-9a-f]{64}$/)
          assert.equal(body.loaded_storage.protocolVersion, 2)
          assert.equal(body.loaded_storage.buildIdentifier, body.plugin_build)
          assert.match(body.loaded_storage.profileKey, /^[0-9a-f]{24}$/)
          assert.equal(body.loaded_storage.generation, null)
          assert.equal(url, 'http://127.0.0.1:17824/hooks/openclaw')
          assert.equal(options.redirect, 'error')
          assert.equal(options.headers['X-Dev-Island-Authorization'], 'v1.' + 'a'.repeat(64))
          assert(options.signal instanceof AbortSignal)
        }
        assert.deepEqual(requests.map(r => r.body.event_sequence), [1, 2])
        assert.equal(requests[0].body.observer_id, requests[1].body.observer_id)
        """#)
    }

    func testRetainedModulePermanentlyRetiresAfterSourceReplacementEvenWhenBytesAreRestored() throws {
        try runNode(#"""
        before({}, context('before-update'))
        lifecycle('before-update', 1, { phase: 'end' })
        await until(2)
        const loadedBuild = requests[0].body.plugin_build
        assert.match(loadedBuild, /^[0-9a-f]{64}$/)
        const fs = await import('node:fs/promises')
        const file = new URL('index.js', process.env.OBSERVER_ENTRY)
        const original = await fs.readFile(file)
        const sibling = new URL('replacement.js', process.env.OBSERVER_ENTRY)
        await fs.writeFile(sibling, original, { mode: 0o600 })
        await fs.rename(sibling, file)
        before({}, context('after-replacement'))
        lifecycle('after-replacement', 1, { phase: 'end' })
        await new Promise(resolve => setTimeout(resolve, 60))
        assert.equal(requests.length, 2, 'identical bytes cannot preserve a loaded source inode')
        await fs.writeFile(file, original)
        await fs.writeFile(process.env.OBSERVER_AUTHORIZATION, 'X-Dev-Island-Authorization: v1.' + 'b'.repeat(64) + '\n')
        before({}, context('after-restore'))
        await handler({ type: 'command', action: 'reset', sessionKey: key, context: { sessionId: 'transcript-one' } })
        await new Promise(resolve => setTimeout(resolve, 60))
        assert.equal(requests.length, 2, 'retired modules cannot regain authority after source restoration')
        """#)
    }

    func testOldCallbackSignaturesCannotBorrowNewRegistrationBuildEligibility() throws {
        try runNode(#"""
        const { observer } = await import(new URL('observer.mjs', process.env.OBSERVER_ENTRY))
        before({}, context('qualified'))
        await until(1)
        assert.match(requests[0].body.plugin_build, /^[0-9a-f]{64}$/)
        // A retained old native entry invokes the shared API without the new
        // per-invocation qualification, even after a new entry registered.
        observer.lifecycle({ stream: 'lifecycle', runId: 'qualified', seq: 1,
          sessionKey: key, sessionId: 'transcript-one', data: { phase: 'end' } })
        observer.start(context('legacy-signature'))
        observer.lifecycle({ stream: 'lifecycle', runId: 'legacy-signature', seq: 1,
          sessionKey: key, sessionId: 'transcript-one', data: { phase: 'end' } })
        await until(4)
        assert(requests.slice(1).every(request => request.body.plugin_build === undefined))
        before({}, context('new-signature'))
        await until(5)
        assert.equal(requests[4].body.plugin_build, requests[0].body.plugin_build)
        await handler({ type: 'command', action: 'reset', sessionKey: key,
          context: { sessionId: 'transcript-one' } })
        await until(6)
        assert.equal(requests[5].body.event, 'command:reset')
        assert.equal(requests[5].body.plugin_build, undefined)
        """#)
    }

    func testMixedLoadedModuleStampsWithholdBuildAndStorageReceipts() throws {
        let variants = ["index.js", "observer.mjs", "approvals-protocol.mjs", "approvals.mjs"].map { ($0, false) }
            + ["observer.mjs", "approvals-protocol.mjs", "approvals.mjs"].map { ($0, true) }
        for (name, missing) in variants {
            let file = packDirectory.appendingPathComponent(name)
            let original = try Data(contentsOf: file)
            let build = OpenClawHookPack.buildIdentifier(port: 17_824)
            let text = String(decoding: original, as: UTF8.self)
            let changed = missing ? text.replacingOccurrences(of: "export const pluginBuild =", with: "const pluginBuild =")
                : text.replacingOccurrences(of: build, with: String(repeating: "e", count: 64))
            XCTAssertNotEqual(Data(changed.utf8), original, name)
            try Data(changed.utf8).write(to: file)
            defer { try? original.write(to: file) }
            try runNode(#"""
            before({}, context('mixed-installation'))
            lifecycle('mixed-installation', 1, { phase: 'end' })
            await until(2)
            for (const { body } of requests) {
              assert.equal(body.plugin_build, undefined, 'mixed modules cannot claim the current complete build')
              assert.equal(body.loaded_storage, undefined, 'mixed modules cannot qualify a loaded receipt')
            }
            """#)
        }
    }

    func testNewBuildDoesNotAdoptLegacyGlobalSingleton() throws {
        try runNode(#"""
        before({}, context('new-build'))
        lifecycle('new-build', 1, { phase: 'end' })
        await until(2)
        assert(requests.every(request => /^[0-9a-f]{64}$/.test(request.body.plugin_build)))
        """#, beforeImport: #"""
        globalThis[Symbol.for('dev-island.openclaw.observer.v2-subagents1:http://127.0.0.1:17824/hooks/openclaw')] = {
          start() { throw new Error('legacy singleton was adopted') },
          lifecycle() { throw new Error('legacy singleton was adopted') },
          reset() { throw new Error('legacy singleton was adopted') },
        }
        """#)
    }

    func testQueuedEnvelopesAreWithdrawnIfTheirLoadedSourceChangesWhileNetworkIsBlocked() throws {
        try runNode(#"""
        let release
        const blocked = new Promise(resolve => { release = resolve })
        globalThis.fetch = async (url, options) => {
          requests.push({ url, options, body: JSON.parse(options.body) })
          if (requests.length === 1) await blocked
          return { ok: true }
        }
        before({}, context('block-queue'))
        await until(1)
        before({}, context('queued-current-caller'))
        lifecycle('queued-current-caller', 1, { phase: 'end' })
        const fs = await import('node:fs/promises')
        const file = new URL('observer.mjs', process.env.OBSERVER_ENTRY)
        const source = await fs.readFile(file, 'utf8')
        await fs.writeFile(file, source + '\n// changed while queued\n')
        release()
        await new Promise(resolve => setTimeout(resolve, 80))
        assert.equal(requests.length, 1, 'queued frames require fresh source validation before fetch')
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

    func testExternalMigrationMakesBothRealLoadersShareOneGenerationAndAvoidsDefaultHookPrecedence() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        let location = try fixture.move()
        let sdk = fixture.root.appendingPathComponent("node_modules/openclaw", isDirectory: true)
        try FileManager.default.createDirectory(at: sdk, withIntermediateDirectories: true)
        try Data(#"{"name":"openclaw","type":"module","exports":{"./plugin-sdk/gateway-runtime":"./gateway-runtime.js"}}"#.utf8)
            .write(to: sdk.appendingPathComponent("package.json"))
        try Data("export function createOperatorApprovalsGatewayClient() { throw Error('unexpected') }; export function startGatewayClientWhenEventLoopReady() { throw Error('unexpected') }".utf8)
            .write(to: sdk.appendingPathComponent("gateway-runtime.js"))
        let authorization = fixture.home.appendingPathComponent(LocalHookAuthorizationStore.relativeHeaderFilePath)
        try FileManager.default.createDirectory(at: authorization.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try fixture.write(localHookTestAuthorization.headerFileData, to: authorization)
        try runNode(#"""
        const fs = await import('node:fs')
        const path = await import('node:path')
        const { fileURLToPath } = await import('node:url')
        const external = path.dirname(fileURLToPath(process.env.OBSERVER_ENTRY))
        // Reviewed 2026.6.6 semantics: only real directory children are scanned,
        // and the later default managed Hook overrides an extraDirs candidate.
        const scan = directory => fs.readdirSync(directory, { withFileTypes: true })
          .filter(entry => entry.isDirectory() && fs.existsSync(path.join(directory, entry.name, 'HOOK.md')))
          .map(entry => ({ name: entry.name, source: path.join(directory, entry.name) }))
        const extra = scan(path.dirname(external))
        const defaults = scan(path.join(process.env.HOME, '.openclaw/hooks'))
        assert.equal(extra.length, 1); assert.equal(defaults.length, 0)
        const discovered = new Map([...extra, ...defaults].map(entry => [entry.name, entry.source]))
        assert.equal(discovered.get('dev-island'), external)
        const symlinkParent = path.join(process.env.HOME, 'symlink-scanner')
        fs.mkdirSync(symlinkParent, { mode: 0o700 })
        fs.symlinkSync(external, path.join(symlinkParent, 'dev-island'))
        assert.deepEqual(scan(symlinkParent), [], 'a leaf symlink would silently disappear from Hook discovery')
        before({}, context('external-native'))
        await until(1)
        const loaded = requests[0].body.loaded_storage
        assert.match(loaded.generation, /^[0-9a-f-]{36}$/i)
        const duplicate = await import(new URL('observer.mjs?second-loader=1', process.env.OBSERVER_ENTRY))
        assert(duplicate.observer)
        await handler({ type: 'command', action: 'reset', sessionKey: key, context: { sessionId: 'transcript-one' } })
        lifecycle('external-native', 1, { phase: 'end' })
        await until(2)
        assert.deepEqual(requests.map(value => value.body.event), ['run:start', 'command:reset'])
        assert.equal(new Set(requests.map(value => value.body.observer_id)).size, 1)
        assert.deepEqual(requests.map(value => value.body.event_sequence), [1, 2])
        assert.deepEqual(requests[1].body.loaded_storage, loaded)
        """#, home: fixture.home, source: location.payload.url)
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

    func testChildNeedsExactSpawnAndAdmittedUserToolResultAndForwardsOnlyIdentity() throws {
        try runNode(#"""
        before({}, context('parent'))
        const privateGet = { get() { throw new Error('private child text must not be read') } }
        const event = { runId: 'child', childSessionKey: childKey('child') }
        Object.defineProperty(event, 'label', privateGet)
        spawned(event, childContext('child'))
        await until(1)
        const tool = { toolName: 'sessions_spawn', runId: 'parent',
          result: { details: { status: 'accepted', childSessionKey: childKey('child'), runId: 'child' } } }
        Object.defineProperty(tool, 'params', privateGet)
        Object.defineProperty(tool.result, 'content', privateGet)
        afterTool(tool, { toolName: 'sessions_spawn', runId: 'parent', sessionKey: key })
        spawn('child'); result('child')
        endChild('child'); endChild('child')
        await until(3)
        assert.deepEqual(requests.map(r => r.body.event), ['run:start', 'subagent:start', 'subagent:end'])
        for (const { body } of requests.slice(1)) {
          assert.deepEqual(Object.keys(body).sort(), ['event', 'event_sequence', 'loaded_storage', 'observer_id', 'parent_run_id', 'parent_session_key', 'plugin_build', 'run_id', 'schema_version', 'session_key'])
          assert.equal(body.plugin_build, process.env.OBSERVER_BUILD)
          assert.deepEqual(body.loaded_storage, requests[0].body.loaded_storage)
          assert.equal(body.parent_run_id, 'parent')
          assert.equal(body.parent_session_key, key)
          assert.equal(body.session_key, childKey('child'))
          assert.equal(body.run_id, 'child')
        }
        assert.deepEqual(requests.map(r => r.body.event_sequence), [1, 2, 3])
        """#)
    }

    func testChildJoinRejectsHeartbeatOnSameMainKeyAndMismatchedParents() throws {
        try runNode(#"""
        before({}, context('parent'))
        before({}, { ...context('heartbeat'), trigger: 'heartbeat' })
        spawn('background'); result('background', 'heartbeat'); endChild('background')
        spawn('unknown-parent'); result('unknown-parent', 'missing')
        spawned({ runId: 'mismatch', childSessionKey: childKey('mismatch') },
          { ...childContext('mismatch'), requesterSessionKey: 'agent:main:other' })
        result('mismatch')
        result('tool-only')
        spawn('spawn-only')
        await until(1)
        await new Promise(resolve => setTimeout(resolve, 30))
        assert.equal(requests.length, 1)
        result('valid'); spawn('valid'); endChild('valid', 'error')
        await until(3)
        assert.deepEqual(requests.map(r => r.body.event), ['run:start', 'subagent:start', 'subagent:failed'])
        """#)
    }

    func testChildTerminalBeforeJoinAndRootResetNeverLeaveInventedRunningActivity() throws {
        try runNode(#"""
        before({}, context('parent'))
        endChild('fast'); spawn('fast'); result('fast')
        spawn('active'); result('active')
        await handler({ type: 'command', action: 'reset', sessionKey: key, context: {} })
        result('active'); spawn('active'); endChild('active')
        await until(6)
        assert.deepEqual(requests.map(r => r.body.event), [
          'run:start', 'subagent:start', 'subagent:end', 'subagent:start', 'subagent:unobserved', 'command:reset'
        ])
        before({}, context('fresh-parent'))
        spawn('fresh'); result('fresh', 'fresh-parent'); endChild('fresh', 'killed')
        await until(9)
        assert.deepEqual(requests.slice(6).map(r => r.body.event), ['run:start', 'subagent:start', 'subagent:unobserved'])
        """#)
    }

    func testJoinCacheCapsAt128AndResetReleasesOwnerCapacity() throws {
        try runNode(#"""
        before({}, context('parent'))
        for (let i = 0; i < 128; i++) spawn('unjoined-' + i)
        spawn('overflow'); result('overflow')
        await until(1)
        await handler({ type: 'command', action: 'reset', sessionKey: key, context: {} })
        before({}, context('fresh-parent'))
        spawn('accepted'); result('accepted', 'fresh-parent'); endChild('accepted')
        await until(5)
        assert.deepEqual(requests.map(r => r.body.event), ['run:start', 'command:reset', 'run:start', 'subagent:start', 'subagent:end'])
        """#)
    }

    func testChildAdmissionStopsWhenParentRunHasAlreadyFinished() throws {
        try runNode(#"""
        before({}, context('parent'))
        spawn('late')
        lifecycle('parent', 1, { phase: 'end' })
        result('late'); endChild('late')
        await until(2)
        await new Promise(resolve => setTimeout(resolve, 30))
        assert.deepEqual(requests.map(r => r.body.event), ['run:start', 'run:end'])
        """#)
    }

    func testUnobservedConcurrentParentRunDoesNotRetireAnotherRunsChild() throws {
        try runNode(#"""
        before({}, context('parent-a')); before({}, context('parent-b'))
        spawn('b-child'); result('b-child', 'parent-b')
        lifecycle('parent-a', 1, { phase: 'error' })
        endChild('b-child')
        await until(5)
        assert.deepEqual(requests.map(r => [r.body.run_id, r.body.event]), [
          ['parent-a', 'run:start'], ['parent-b', 'run:start'], ['b-child', 'subagent:start'],
          ['parent-a', 'run:unobserved'], ['b-child', 'subagent:end'],
        ])
        """#)
    }

    func testBackgroundOnlyMetadataCannotConsumeUserJoinCapacity() throws {
        try runNode(#"""
        before({}, { ...context('heartbeat'), trigger: 'heartbeat' })
        for (let i = 0; i < 256; i++) { spawn('background-' + i); endChild('background-' + i) }
        before({}, context('parent'))
        spawn('user-child'); result('user-child'); endChild('user-child')
        await until(3)
        assert.deepEqual(requests.map(r => r.body.event), ['run:start', 'subagent:start', 'subagent:end'])
        """#)
    }

    func testEvictedEarlyTerminalBlocksOnlyAffectedTurnAndNextUserTurnRecovers() throws {
        try runNode(#"""
        before({}, context('parent'))
        endChild('fast-evicted')
        for (let i = 0; i < 128; i++) spawn('pending-' + i)
        spawn('fast-evicted'); result('fast-evicted')
        lifecycle('parent', 1, { phase: 'end' })
        before({}, context('fresh-parent'))
        spawn('fresh'); result('fresh', 'fresh-parent'); endChild('fresh')
        await until(5)
        assert.deepEqual(requests.map(r => r.body.event), ['run:start', 'run:end', 'run:start', 'subagent:start', 'subagent:end'])
        assert(!requests.some(r => r.body.run_id === 'fast-evicted'))
        """#)
    }

    func testEvictedTerminalAlsoGuardsInactiveParentRetryDuringAnotherActiveRun() throws {
        try runNode(#"""
        before({}, context('parent-a')); before({}, context('parent-b'))
        endChild('fast-a')
        lifecycle('parent-a', 1, { phase: 'error' })
        for (let i = 0; i < 128; i++) spawn('pending-b-' + i)
        before({}, context('parent-a'))
        spawn('fast-a'); result('fast-a', 'parent-a')
        await until(4)
        await new Promise(resolve => setTimeout(resolve, 30))
        assert.deepEqual(requests.map(r => [r.body.run_id, r.body.event]), [
          ['parent-a', 'run:start'], ['parent-b', 'run:start'],
          ['parent-a', 'run:unobserved'], ['parent-a', 'run:start'],
        ])
        """#)
    }

    func testRootRegistryPressureCannotEvictLostChildCoverageRetryGuard() throws {
        try runNode(#"""
        before({}, context('parent-a')); before({}, context('parent-b'))
        endChild('fast-a')
        lifecycle('parent-a', 1, { phase: 'error' })
        for (let i = 0; i < 128; i++) spawn('pending-' + i)
        await until(3)
        // A+B plus510 retired roots fill the native512-entry root registry.
        // Drain in small batches so this tests bookkeeping, not queue capacity.
        for (let i = 0; i < 510; i++) {
          before({}, context('retired-' + i))
          lifecycle('retired-' + i, 1, { phase: 'end' })
          if (i % 8 === 7) await until(3 + (i + 1) * 2)
        }
        await until(1023)
        before({}, context('forces-eviction'))
        lifecycle('forces-eviction', 1, { phase: 'end' })
        before({}, context('parent-a'))
        spawn('fast-a'); result('fast-a', 'parent-a')
        await until(1026)
        await new Promise(resolve => setTimeout(resolve, 30))
        assert(!requests.some(r => r.body.event.startsWith('subagent:')))
        """#)
    }

    private func runNode(_ body: String, beforeImport: String = "", home: URL? = nil, source: URL? = nil) throws {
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
        \#(beforeImport)
        const plugin = (await import(process.env.OBSERVER_ENTRY)).default
        const handler = (await import(process.env.OBSERVER_HANDLER)).default
        plugin.register({
          on(name, hook) { hooks.set(name, hook) },
          agent: { events: { registerAgentEventSubscription(value) { subscription = value } } },
        })
        assert.deepEqual([...hooks.keys()], ['before_agent_run', 'subagent_spawned', 'after_tool_call', 'subagent_ended'])
        assert.deepEqual(subscription.streams, ['lifecycle'])
        const before = hooks.get('before_agent_run')
        const spawned = hooks.get('subagent_spawned')
        const afterTool = hooks.get('after_tool_call')
        const childEnd = hooks.get('subagent_ended')
        const key = 'agent:main:qa-conversation'
        const context = runId => ({ runId, sessionKey: key, sessionId: 'transcript-one', trigger: 'user', workspaceDir: '/synthetic/project' })
        const lifecycle = (runId, seq, data, extras = {}) => subscription.handle({ stream: 'lifecycle', runId, seq, data, sessionKey: key, sessionId: 'transcript-one', ...extras })
        const childKey = id => 'agent:main:subagent:' + id
        const childContext = id => ({ runId: id, childSessionKey: childKey(id), requesterSessionKey: key })
        const spawn = id => spawned({ runId: id, childSessionKey: childKey(id) }, childContext(id))
        const result = (id, parent = 'parent') => afterTool({ toolName: 'sessions_spawn', runId: parent,
          result: { details: { status: 'accepted', childSessionKey: childKey(id), runId: id } } },
          { toolName: 'sessions_spawn', runId: parent, sessionKey: key })
        const endChild = (id, outcome = 'ok') => childEnd({ runId: id, targetSessionKey: childKey(id),
          targetKind: 'subagent', outcome }, childContext(id))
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
            "HOME": (home ?? directory).path,
            "PATH": "/usr/bin:/bin",
            "TMPDIR": directory.path,
            "OBSERVER_ENTRY": (source ?? packDirectory).appendingPathComponent(OpenClawHookPack.pluginEntryFileName).absoluteString,
            "OBSERVER_HANDLER": (source ?? packDirectory).appendingPathComponent(OpenClawHookPack.handlerFileName).absoluteString,
            "OBSERVER_AUTHORIZATION": (home ?? directory).appendingPathComponent(LocalHookAuthorizationStore.relativeHeaderFilePath).path,
            "OBSERVER_BUILD": OpenClawHookPack.buildIdentifier(port: 17_824),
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
