import Foundation
import XCTest
@testable import IslandCore

final class OpenClawApprovalBridgeSourceTests: XCTestCase {
    private var directory: URL!
    private var packDirectory: URL!

    override func setUpWithError() throws {
        // A short private HOME exercises Darwin's real sockaddr_un path bound.
        // Project/QA paths are otherwise frequently longer than that bound.
        let base = ProcessInfo.processInfo.environment["DEV_ISLAND_APPROVAL_TEST_HOME_BASE"]
            ?? "/Volumes/T7 Shield/MacMini/CodexFiles"
        guard FileManager.default.fileExists(atPath: base) else {
            throw XCTSkip("Set DEV_ISLAND_APPROVAL_TEST_HOME_BASE to an existing short test directory")
        }
        directory = URL(fileURLWithPath: base).appendingPathComponent("oa-" + UUID().uuidString.prefix(8))
        packDirectory = directory.appendingPathComponent(".openclaw/hooks/dev-island")
        try FileManager.default.createDirectory(at: packDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for file in OpenClawHookPack.render(port: 17_824).files {
            let url = packDirectory.appendingPathComponent(file.name)
            try file.data.write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    override func tearDownWithError() throws {
        if let directory { try FileManager.default.removeItem(at: directory) }
    }

    func testProjectionAndAtomicExactResolution() throws { try runNode(Self.protocolChecks) }
    func testPassiveServiceOwnsOneConnectionAndNeverReplaysADecision() throws { try runNode(Self.runtimeChecks) }
    func testLateFactoryDisconnectAndSourceReplacementWithdrawCapability() throws { try runNode(Self.lifecycleChecks) }

    func testExternalSevenFilePackKeepsTheApprovalSocketInTheShortLocalRuntimeShell() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        let location = try fixture.move()
        try runNode(Self.externalChecks, home: fixture.home, source: location.payload.url)
    }

    func testProfileAliasReplacementToSameDestinationWithdrawsApproval() throws {
        try runProfileAliasCheck(#"""
        fs.renameSync(profileAlias, profileAlias + '.previous')
        fs.symlinkSync(profileTarget, profileAlias)
        """#)
    }

    func testProfileAliasRetargetWithdrawsApprovalBeforeNativeMutation() throws {
        try runProfileAliasCheck(#"""
        const replacement = path.join(process.env.HOME, 'r')
        const replacementRuntime = path.join(replacement, 'hooks/dev-island/runtime')
        const replacementEndpoint = path.join(replacementRuntime, 'approvals.sock')
        fs.mkdirSync(replacementRuntime, { recursive: true, mode: 0o700 })
        const replacementListener = net.createServer(socket => socket.end())
        await new Promise((resolve, reject) => {
          replacementListener.once('error', reject); replacementListener.listen(replacementEndpoint, resolve)
        })
        fs.chmodSync(replacementEndpoint, 0o600)
        fs.renameSync(profileAlias, profileAlias + '.previous')
        fs.symlinkSync(replacement, profileAlias)
        """#, afterStop: #"""
        assert(fs.lstatSync(replacementEndpoint).isSocket(), 'retiring the old bridge must preserve a replacement listener')
        const probe = net.createConnection(replacementEndpoint)
        await new Promise((resolve, reject) => { probe.once('connect', resolve); probe.once('error', reject) })
        probe.end()
        await new Promise(resolve => replacementListener.close(resolve))
        """#)
    }

    func testProfileAliasDoesNotAllowLinkedPrivateChildren() throws {
        try runProfileAliasCheck(#"""
        const hooks = path.join(profileTarget, 'hooks')
        fs.renameSync(hooks, hooks + '.previous')
        fs.symlinkSync(hooks + '.previous', hooks)
        """#)
    }

    func testProfileAliasTargetMustRemainPrivate() throws {
        try runProfileAliasCheck("fs.chmodSync(profileTarget, 0o755)")
    }

    func testDefaultProfileSelectorsRejectOtherPathsAndLinkedConfigFiles() throws {
        let source = try aliasProfile()
        try runNode(Self.defaultProfileSelectors + #"""

        assert(supportedConfig({}, selectors, selectorHome))
        assert(supportedConfig({}, { OPENCLAW_STATE_DIR: logicalProfile }, selectorHome))
        assert(supportedConfig({}, { OPENCLAW_CONFIG_PATH: configPath }, selectorHome))
        assert(!supportedConfig({}, selectors, path.join(selectorHome, 'other-home')))
        const otherProfile = path.join(selectorHome, 'other-profile')
        fs.mkdirSync(otherProfile, { mode: 0o700 })
        fs.writeFileSync(path.join(otherProfile, 'openclaw.json'), '{}', { mode: 0o600 })
        const otherAlias = path.join(selectorHome, 'other-alias')
        fs.symlinkSync(physicalProfile, otherAlias)
        for (const changed of [
          { OPENCLAW_STATE_DIR: otherProfile }, { OPENCLAW_STATE_DIR: physicalProfile },
          { OPENCLAW_STATE_DIR: otherAlias }, { OPENCLAW_STATE_DIR: '.openclaw' },
          { OPENCLAW_CONFIG_PATH: path.join(otherProfile, 'openclaw.json') },
          { OPENCLAW_CONFIG_PATH: path.join(physicalProfile, 'another.json') },
          { OPENCLAW_CONFIG_PATH: path.join(otherAlias, 'openclaw.json') },
          { OPENCLAW_CONFIG_PATH: path.join(logicalProfile, 'openclaw.json') },
          { OPENCLAW_CONFIG_PATH: 'openclaw.json' }, { OPENCLAW_STATE_DIR: 1 },
          { OPENCLAW_PROFILE: 'default' }, { OPENCLAW_PROFILE: 'qa' },
          { OPENCLAW_HOME: selectorHome }, { OPENCLAW_GATEWAY_URL: 'ws://127.0.0.1' },
        ]) assert(!supportedConfig({}, { ...selectors, ...changed }, selectorHome), JSON.stringify(changed))
        fs.renameSync(configPath, configPath + '.original')
        fs.symlinkSync(configPath + '.original', configPath)
        assert(!supportedConfig({}, selectors, selectorHome), 'even a link to the original config is unsupported')
        assert(!supportedConfig({}, { OPENCLAW_STATE_DIR: logicalProfile }, selectorHome), 'state-only selection must also reject a linked config')
        const rejected = fake({ environment: selectors })
        await rejected.start()
        assert.equal(rejected.stats().factoryCalls, 0)
        assert(!fs.existsSync(path.join(runtimeRoot, 'approvals.sock')))
        await rejected.service.stop()
        """#, source: source)
    }

    func testDefaultProfileSelectorsPermitResolutionButRecheckBeforeNativeMutation() throws {
        let source = try aliasProfile()
        try runNode(Self.defaultProfileSelectors + #"""

        for (const changeSelector of [false, true]) {
          const environment = { ...selectors }
          const fixture = fake({ environment, rpc: ({ params, service, native }) => {
            if (changeSelector) environment.OPENCLAW_CONFIG_PATH = path.join(physicalProfile, 'another.json')
            return new Promise(resolve => service.handle({ params, client: clientIdentity, context: native,
              respond: (_ok, result) => resolve(result) }))
          } })
          await fixture.start()
          assert.equal(fixture.stats().factoryCalls, 0, 'selectors do not activate the passive listener')
          const app = await openApp()
          await until(() => app.latest()?.entries.length === 1)
          const entry = app.latest().entries[0]
          app.socket.write(frame({ type: 'decision', id: randomUUID(), kind: entry.kind,
            requestID: entry.id, revision: entry.revision, choice: 'deny' }))
          if (changeSelector) {
            await until(() => fixture.stats().stopped)
            assert.equal(fixture.native.resolved.length, 0, 'changed selectors must not reach the native resolver')
          } else {
            await until(() => app.messages.some(value => value.type === 'receipt'))
            assert.equal(app.messages.find(value => value.type === 'receipt').status, 'confirmed')
            assert.equal(fixture.native.resolved.length, 1)
          }
          app.socket.end()
          await fixture.service.stop()
        }
        """#, source: source)
    }

    func testLongCanonicalProfileDoesNotStartApprovalListener() throws {
        let source = try aliasProfile(longDestination: true)
        try runNode(#"""
        assert(Buffer.byteLength(path.join(root, 'runtime/approvals.sock')) + 1 > 104)
        assert(Buffer.byteLength(path.join(runtimeRoot, 'approvals.sock')) + 1 <= 104)
        const fixture = fake()
        await fixture.start()
        assert.equal(fixture.stats().factoryCalls, 0)
        assert(!fs.existsSync(path.join(runtimeRoot, 'approvals.sock')), 'long canonical endpoints must fall back to OpenClaw')
        await fixture.service.stop()
        """#, source: source)
    }

    private func runProfileAliasCheck(_ mutation: String, afterStop: String = "") throws {
        let source = try aliasProfile()
        try runNode(Self.profileAliasStart + "\n" + mutation + "\n" + Self.profileAliasFinish + "\n" + afterStop,
                    source: source)
    }

    private func aliasProfile(longDestination: Bool = false) throws -> URL {
        let profile = directory.appendingPathComponent(".openclaw")
        let destination = directory.appendingPathComponent(longDestination ? "external-profile-" + String(repeating: "x", count: 120) : "p")
        try FileManager.default.moveItem(at: profile, to: destination)
        try FileManager.default.createSymbolicLink(at: profile, withDestinationURL: destination)
        return destination.appendingPathComponent("hooks/dev-island")
    }

    private func runNode(_ body: String, home: URL? = nil, source: URL? = nil) throws {
        let candidates = [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/node/bin/node")]
            + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":")
            .map { URL(fileURLWithPath: String($0)).appendingPathComponent("node") }
        guard let node = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else { throw XCTSkip("Requires Node") }
        let script = directory.appendingPathComponent("verify.mjs")
        try Data((Self.setup + "\n" + body + "\nclearTimeout(watchdog)\n").utf8).write(to: script)
        let process = Process()
        process.executableURL = node
        process.arguments = [script.path]
        process.environment = ["HOME": (home ?? directory).path, "TMPDIR": directory.path, "PATH": "/usr/bin:/bin",
                               "APPROVAL_ROOT": (source ?? packDirectory).path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: data, as: UTF8.self))
    }

    private static let setup = #"""
    import assert from 'node:assert/strict'
    import fs from 'node:fs'
    import path from 'node:path'
    import net from 'node:net'
    import { pathToFileURL } from 'node:url'
    import { randomUUID } from 'node:crypto'
    const watchdog = setTimeout(() => { console.error('fixture timeout'); process.exit(2) }, 12000)
    const root = process.env.APPROVAL_ROOT
    const runtimeRoot = path.join(process.env.HOME, '.openclaw/hooks/dev-island/runtime')
    const proto = await import(pathToFileURL(path.join(root, 'approvals-protocol.mjs')))
    const runtime = await import(pathToFileURL(path.join(root, 'approvals.mjs')))
    const { canonical, project, snapshot, resolveExact, frame, METHOD, VERSION, LIMIT } = proto
    const { createApprovalService, decoder, supportedConfig, fingerprints } = runtime
    const instance = randomUUID()
    const record = (id = randomUUID(), overrides = {}) => ({ id, createdAtMs: Date.now() - 100,
      expiresAtMs: Date.now() + 20000, request: { command: 'printf test', host: 'gateway', cwd: '/synthetic',
      sessionKey: 'agent:main:qa', allowedDecisions: ['allow-once', 'allow-always', 'deny'], ...overrides } })
    const clientIdentity = { connId: 'qa-helper', connect: { scopes: ['operator.approvals'] }, internal: { approvalRuntime: true } }
    const pause = ms => new Promise(resolve => setTimeout(resolve, ms))
    const until = async predicate => {
      const deadline = Date.now() + 2500
      while (!predicate() && Date.now() < deadline) await pause(5)
      assert(predicate(), 'condition not reached')
    }
    const contextFor = (execution, plugin = []) => {
      const events = [], resolved = []
      const manager = records => ({
        getLocalSnapshot(id) { return records.find(record => record.id === id) ?? null },
        async getSnapshot() { assert.fail('async persisted lookup is not an exact local binding') },
        lookupApprovalId() { assert.fail('prefix lookup forbidden') },
        async resolve(id, decision, by, { guard }) {
          assert.equal(guard.family, 'native-compatibility')
          guard.assertCurrent()
          await pause(2)
          guard.assertCurrent()
          const row = records.find(record => record.id === id)
          if (!row || row.resolvedAtMs !== undefined) return false
          row.resolvedAtMs = Date.now(); row.decision = decision; resolved.push({ id, decision, by }); return true
        },
      })
      return { events, resolved, getRuntimeConfig: () => ({}), execApprovalManager: manager(execution), pluginApprovalManager: manager(plugin),
        getApprovalClientConnIds({ approvalKind, record, filter }) { assert.equal(approvalKind, record.id.startsWith('plugin:') ? 'plugin' : 'exec'); assert(filter(clientIdentity, record)); return new Set(['qa-helper', 'native-ui']) },
        broadcastToConnIds(name, value, recipients, options) { events.push({ name, value, recipients, options }) },
      }
    }
    const openApp = async () => {
      const messages = []
      const socket = net.createConnection(path.join(runtimeRoot, 'approvals.sock'))
      socket.on('error', () => {})
      socket.on('data', decoder(value => messages.push(value)))
      await new Promise((resolve, reject) => { socket.once('connect', resolve); socket.once('error', reject) })
      socket.write(frame({ type: 'hello', protocol: 2, appInstance: randomUUID() }))
      return { socket, messages, latest: () => messages.filter(value => value.type === 'snapshot').at(-1) }
    }
    const fake = ({ execution = [record()], plugin = [], beforeFactory, rpc, onList, environment = {} } = {}) => {
      let service, callbacks, factoryCalls = 0, starts = 0, stops = 0, stopped = false, attempts = 0, lists = 0, eventSeq = 0
      const native = contextFor(execution, plugin)
      const list = records => records.filter(row => row.resolvedAtMs === undefined)
        .map(({ id, request, createdAtMs, expiresAtMs }) => ({ id, request, createdAtMs, expiresAtMs }))
      native.broadcastToConnIds = (name, value, recipients, options) => {
        native.events.push({ name, value, recipients, options })
        callbacks.onEvent({ event: name, payload: value, seq: ++eventSeq })
      }
      const client = {
        getConnectionMetadata: () => ({ hasDeviceIdentity: false }),
        stop() { ++stops; stopped = true }, async stopAndWait() { await pause(2) },
        async request(method, params) {
          if (method === METHOD) {
            ++attempts
            if (rpc) return rpc({ params, service, native, callbacks })
            return new Promise(resolve => service.handle({ params, client: clientIdentity, context: native, respond: (_ok, result) => resolve(result) }))
          }
          ++lists
          if (onList) await onList({ method, lists, callbacks, execution, plugin })
          if (method === 'exec.approval.list') return list(execution)
          if (method === 'plugin.approval.list') return list(plugin)
          assert.fail('unexpected gateway method')
        },
      }
      const loadSDK = async () => ({
        async createOperatorApprovalsGatewayClient(options) { ++factoryCalls; callbacks = options; if (beforeFactory) await beforeFactory(); return client },
        async startGatewayClientWhenEventLoopReady() {
          ++starts
          callbacks.onHelloOk({ protocol: 4, server: { version: VERSION, connId: 'qa-helper' }, auth: { scopes: ['operator.approvals'] },
            features: { methods: ['exec.approval.list', 'plugin.approval.list', METHOD],
            events: ['exec.approval.requested', 'exec.approval.resolved', 'plugin.approval.requested', 'plugin.approval.resolved'] } })
          return { ready: true }
        },
      })
      service = createApprovalService({ loadSDK, root, home: process.env.HOME, environment })
      return { service, native, execution, plugin, get callbacks() { return callbacks },
        stats: () => ({ factoryCalls, starts, stops, stopped, attempts, lists }),
        start: () => service.start({ config: {}, stateDir: path.join(process.env.HOME, '.openclaw'), logger: { warn() {} } }) }
    }
    """#

    private static let protocolChecks = #"""
    assert.equal(canonical({ b: 1, a: 2, omitted: undefined }), canonical({ a: 2, b: 1 }))
    assert.throws(() => canonical({ get a() { throw Error('accessor') } }))
    assert.throws(() => canonical({ a: Infinity }))
    const source = record()
    source.request.systemRunPlan = { argv: ['PRIVATE SECRET'], env: { SECRET: 'never project' } }
    const projected = project(source, 'execution', instance)
    assert.deepEqual(projected.choices, ['allow-once', 'deny'])
    assert(!JSON.stringify(projected).includes('SECRET'))
    for (const key of ['command', 'cwd', 'sessionKey', 'policy']) {
      const edited = structuredClone(source); edited.request[key] = 'different'
      assert.notEqual(project(edited, 'execution', instance).revision, projected.revision)
    }
    const internal = { ...source, requestedByConnId: 'metadata-only', resolvedBy: undefined }
    assert.equal(project(internal, 'execution', instance).revision, projected.revision)
    const plug = record('plugin:' + randomUUID(), { title: 'Change setting', description: 'This changes a synthetic setting' })
    delete plug.request.allowedDecisions
    assert.deepEqual(project(plug, 'plugin', instance).choices, ['allow-once', 'deny'])
    assert.throws(() => snapshot(Array.from({ length: 65 }, () => record()), [], instance))
    assert.throws(() => project(record(undefined, { command: 'x'.repeat(32769) }), 'execution', instance))
    const whole = [frame({ type: 'one' }), frame({ type: 'two' })]
    const decoded = [], consume = decoder(value => decoded.push(value))
    const joined = Buffer.concat(whole)
    for (let i = 0; i < joined.length; i += 3) consume(joined.subarray(i, i + 3))
    assert.deepEqual(decoded.map(v => v.type), ['one', 'two'])
    const large = Buffer.alloc(4); large.writeUInt32BE(LIMIT.frame + 1)
    assert.throws(() => decoder(() => {})(large))
    assert.throws(() => decoder(() => {})(Buffer.from([0, 0, 0, 2, 0xc0, 0xc0])))
    for (const environment of [{ OPENCLAW_PROFILE: 'qa' }, { OPENCLAW_GATEWAY_URL: 'ws://127.0.0.1' }, { OPENCLAW_STATE_DIR: '/other' }]) assert(!supportedConfig({}, environment))
    for (const config of [{ gateway: { mode: 'remote' } }, { approvals: { exec: { enabled: true } } }, { approvals: { plugin: { enabled: true } } }]) assert(!supportedConfig(config, {}))
    assert(supportedConfig({}, {}))

    const exact = record(), expected = project(exact, 'execution', instance)
    const longer = { ...record(exact.id + '-longer') }
    const missingContext = contextFor([longer])
    assert.equal(await resolveExact({ context: missingContext, client: clientIdentity, expected, instance, choice: 'deny' }), 'handledElsewhere')
    assert.equal(missingContext.resolved.length, 0, 'no old-ID prefix fallback')
    const native = contextFor([exact])
    const args = { context: native, client: clientIdentity, expected, instance, choice: 'allow-once' }
    assert.equal(await resolveExact({ ...args, client: { ...clientIdentity, internal: {} } }), 'unavailable')
    exact.request.cwd = '/changed'
    assert.equal(await resolveExact(args), 'changed')
    exact.request.cwd = '/synthetic'
    assert.equal(await resolveExact(args), 'confirmed')
    assert.equal(await resolveExact(args), 'handledElsewhere')
    assert.equal(native.resolved.length, 1)
    assert.equal(native.events.length, 1)
    assert.equal(native.events[0].name, 'exec.approval.resolved')
    assert.deepEqual(native.events[0].recipients, new Set(['qa-helper', 'native-ui']))
    assert.deepEqual(native.events[0].options, { dropIfSlow: true })
    const pluginContext = contextFor([], [plug])
    assert.equal(await resolveExact({ context: pluginContext, client: clientIdentity, expected: project(plug, 'plugin', instance), instance, choice: 'deny' }), 'confirmed')
    assert.equal(pluginContext.events[0].name, 'plugin.approval.resolved')
    const broadcastFailure = record(), badContext = contextFor([broadcastFailure])
    badContext.broadcastToConnIds = () => { throw Error('no broadcast') }
    assert.equal(await resolveExact({ context: badContext, client: clientIdentity, expected: project(broadcastFailure, 'execution', instance), instance, choice: 'deny' }), 'unconfirmed')
    assert.equal(badContext.resolved.length, 1)

    // No confirmation precedes durable completion, and late authority loss
    // must refuse the mutation at the native persistence guard.
    for (const change of ['record', 'revision', 'expired', 'client', 'permit']) {
      const row = record(), rows = [row], delayed = contextFor(rows)
      let release, started = false, permitted = true
      const wait = new Promise(resolve => { release = resolve })
      delayed.execApprovalManager.resolve = async (id, decision, by, { guard }) => {
        guard.assertCurrent(); started = true
        await wait
        guard.assertCurrent()
        delayed.resolved.push({ id, decision, by })
        row.resolvedAtMs = Date.now()
        return true
      }
      const client = structuredClone(clientIdentity)
      let settled = false
      const result = resolveExact({ context: delayed, client, expected: project(row, 'execution', instance), instance,
        choice: 'deny', assertCurrent() { if (!permitted) throw Error('withdrawn') } }).finally(() => { settled = true })
      assert(started); await pause(3); assert(!settled); assert.equal(delayed.resolved.length, 0)
      if (change === 'record') rows[0] = structuredClone(row)
      if (change === 'revision') row.request.cwd = '/changed'
      if (change === 'expired') row.expiresAtMs = Date.now() - 1
      if (change === 'client') client.invalidated = true
      if (change === 'permit') permitted = false
      release()
      assert.equal(await result, 'unconfirmed')
      assert.equal(delayed.resolved.length, 0)
      assert.equal(delayed.events.length, 0)
    }
    assert.equal(proto.visibleTo({ connect: { scopes: ['operator.approvals'], device: { id: 'reviewer' } } },
      { approvalReviewerDeviceIds: ['reviewer'], requestedByDeviceId: 'requester' }), true)
    assert.equal(proto.visibleTo({ ...clientIdentity, invalidated: true }, {}), false)
    assert.equal(proto.visibleTo({ connect: { scopes: ['operator.approvals'] } }, { approvalReviewerDeviceIds: ['reviewer'] }), false)
    """#

    private static let runtimeChecks = #"""
    let registrations = 0
    runtime.installApprovalBridge({ registrationMode: 'discovery', registerService() { ++registrations } }, { loadSDK() { assert.fail() } })
    assert.equal(registrations, 0)
    const fixture = fake()
    await fixture.start()
    assert.equal(fixture.stats().factoryCalls, 0, 'passive listener does not consume approvals')
    assert.equal(fs.statSync(runtimeRoot).mode & 0o777, 0o700)
    assert.equal(fs.statSync(path.join(runtimeRoot, 'approvals.sock')).mode & 0o777, 0o600)
    const app = await openApp()
    await until(() => app.latest()?.entries.length === 1)
    assert.equal(fixture.stats().factoryCalls, 1)
    const ready = app.messages.find(value => value.type === 'ready')
    assert.equal(ready.pid, process.pid)
    assert.equal(ready.protocol, 2)
    assert.equal(ready.loadedStorage.protocolVersion, 2)
    assert.equal(ready.loadedStorage.generation, null)
    assert.match(ready.loadedStorage.profileKey, /^[0-9a-f]{24}$/)
    assert.match(ready.loadedStorage.buildIdentifier, /^[0-9a-f]{64}$/)
    assert.equal(ready.version, VERSION)
    const secondary = net.createConnection(path.join(runtimeRoot, 'approvals.sock'))
    secondary.on('error', () => {})
    await new Promise(resolve => secondary.on('close', resolve))
    assert.equal(fixture.stats().factoryCalls, 1)
    const entry = app.latest().entries[0], id = randomUUID()
    let unauthorized
    fixture.service.handle({ params: { id }, client: clientIdentity, context: fixture.native, respond: (_, result) => { unauthorized = result } })
    assert.equal(unauthorized.status, 'unavailable')
    const command = { type: 'decision', id, kind: entry.kind, requestID: entry.id, revision: entry.revision, choice: 'allow-once' }
    app.socket.write(frame(command))
    await until(() => app.messages.some(value => value.type === 'receipt' && value.id === id))
    assert.equal(app.messages.find(value => value.type === 'receipt').status, 'confirmed')
    assert.equal(fixture.native.resolved.length, 1)
    app.socket.write(frame(command))
    await pause(25)
    assert.equal(fixture.stats().attempts, 1)
    assert.equal(fixture.native.resolved.length, 1)
    await until(() => app.latest().entries.length === 0)
    app.socket.end(); await until(() => fixture.stats().stopped)
    await fixture.service.stop()
    assert(!fs.existsSync(path.join(runtimeRoot, 'approvals.sock')))

    const timeout = fake({ rpc: async () => { throw Error('lost reply') } })
    await timeout.start()
    const retryApp = await openApp()
    await until(() => retryApp.latest()?.entries.length === 1)
    const target = retryApp.latest().entries[0]
    const submission = { type: 'decision', id: randomUUID(), kind: target.kind, requestID: target.id, revision: target.revision, choice: 'deny' }
    retryApp.socket.write(frame(submission))
    await until(() => retryApp.messages.some(v => v.type === 'receipt'))
    assert.equal(retryApp.messages.find(v => v.type === 'receipt').status, 'unconfirmed')
    retryApp.socket.write(frame({ ...submission, id: randomUUID() }))
    await pause(30)
    assert.equal(timeout.stats().attempts, 1, 'uncertain native attempt is never replayed')
    retryApp.socket.end(); await until(() => timeout.stats().stopped); await pause(10)
    const reconnected = await openApp()
    await until(() => reconnected.latest()?.entries.length === 1)
    const next = reconnected.latest().entries[0]
    assert.notEqual(next.revision, target.revision, 'new owner gets new revision scope')
    reconnected.socket.write(frame({ ...submission, id: randomUUID(), revision: next.revision }))
    await until(() => reconnected.messages.some(v => v.type === 'receipt'))
    assert.equal(reconnected.messages.find(v => v.type === 'receipt').status, 'unconfirmed')
    assert.equal(timeout.stats().attempts, 1, 'reconnecting cannot bypass the native attempt tombstone')
    reconnected.socket.end(); await timeout.service.stop()

    const guarded = fake({ rpc: async ({ params, service, native }) => {
      let status
      const call = (client, input) => service.handle({ params: input, client, context: native, respond: (_, value) => { status = value.status } })
      await call({ ...clientIdentity, connId: 'different-helper' }, params)
      assert.equal(status, 'unavailable'); assert.equal(native.resolved.length, 0)
      await call(clientIdentity, { id: randomUUID() })
      assert.equal(status, 'unavailable'); assert.equal(native.resolved.length, 0)
      await call(clientIdentity, params)
      assert.equal(status, 'confirmed'); assert.equal(native.resolved.length, 1)
      await call(clientIdentity, params)
      assert.equal(status, 'unavailable'); assert.equal(native.resolved.length, 1)
      return { status: 'confirmed' }
    } })
    await guarded.start()
    const guardedApp = await openApp()
    await until(() => guardedApp.latest()?.entries.length === 1)
    const guardedEntry = guardedApp.latest().entries[0]
    guardedApp.socket.write(frame({ type: 'decision', id: randomUUID(), kind: guardedEntry.kind,
      requestID: guardedEntry.id, revision: guardedEntry.revision, choice: 'deny' }))
    await until(() => guardedApp.messages.some(v => v.type === 'receipt'))
    assert.equal(guardedApp.messages.find(v => v.type === 'receipt').status, 'confirmed')
    guardedApp.socket.end(); await guarded.service.stop()
    """#

    private static let defaultProfileSelectors = #"""
    const selectorHome = process.env.HOME
    const logicalProfile = path.join(selectorHome, '.openclaw')
    const physicalProfile = fs.realpathSync.native(logicalProfile)
    const configPath = path.join(physicalProfile, 'openclaw.json')
    fs.writeFileSync(configPath, '{}', { mode: 0o600 })
    const selectors = { OPENCLAW_STATE_DIR: logicalProfile, OPENCLAW_CONFIG_PATH: configPath }
    """#

    private static let profileAliasStart = defaultProfileSelectors + #"""

    const profileAlias = path.join(process.env.HOME, '.openclaw')
    const profileTarget = fs.realpathSync.native(profileAlias)
    assert(fs.lstatSync(profileAlias).isSymbolicLink())
    assert(Buffer.byteLength(path.join(root, 'runtime/approvals.sock')) + 1 <= 104)
    assert(Buffer.byteLength(path.join(runtimeRoot, 'approvals.sock')) + 1 <= 104)
    const fixture = fake({ environment: selectors })
    await fixture.start()
    assert(fs.statSync(path.join(runtimeRoot, 'approvals.sock')).isSocket())
    assert.equal(fixture.stats().factoryCalls, 0, 'alias support keeps the listener passive')
    const app = await openApp()
    await until(() => app.latest()?.entries.length === 1)
    const entry = app.latest().entries[0]
    """#

    private static let profileAliasFinish = #"""
    app.socket.write(frame({ type: 'decision', id: randomUUID(), kind: entry.kind,
      requestID: entry.id, revision: entry.revision, choice: 'deny' }))
    await until(() => fixture.stats().stopped)
    assert.equal(fixture.stats().attempts, 0, 'changed profile authority must not reach the native resolver')
    assert.equal(fixture.native.resolved.length, 0)
    await fixture.service.stop()
    await until(() => app.socket.destroyed)
    """#

    private static let externalChecks = #"""
    assert.notEqual(root, path.dirname(runtimeRoot))
    assert.deepEqual(fs.readdirSync(root).sort(), ['HOOK.md', 'handler.js', 'openclaw.plugin.json', 'index.js',
      'observer.mjs', 'approvals-protocol.mjs', 'approvals.mjs'].sort())
    const fixture = fake()
    await fixture.start()
    assert(fs.statSync(path.join(runtimeRoot, 'approvals.sock')).isSocket())
    assert(!fs.existsSync(path.join(root, 'runtime')), 'external code must not create a long socket path')
    const app = await openApp()
    await until(() => app.latest()?.entries.length === 1)
    const ready = app.messages.find(value => value.type === 'ready')
    assert.equal(ready.protocol, 2)
    assert.match(ready.loadedStorage.generation, /^[0-9a-f-]{36}$/i)
    const loaded = structuredClone(ready.loadedStorage)
    const base = path.dirname(path.dirname(root))
    const recordPath = path.join(base, 'location.json')
    const original = fs.readFileSync(recordPath)
    const replacement = path.join(base, 'replacement.json')
    fs.writeFileSync(replacement, original, { mode: 0o600 })
    fs.renameSync(replacement, recordPath)
    app.socket.write(frame({ type: 'refresh', id: randomUUID() }))
    await until(() => fixture.stats().stopped)
    assert.equal(fixture.stats().attempts, 0)
    assert.deepEqual(ready.loadedStorage, loaded, 'ready captures identity at evaluation and never adopts a replacement binding')
    await fixture.service.stop()
    assert(!fs.existsSync(path.join(root, 'runtime')))
    """#

    private static let lifecycleChecks = #"""
    const duringStart = fake()
    const startingListener = duringStart.start()
    await duringStart.service.stop(); await startingListener
    assert(!fs.existsSync(path.join(runtimeRoot, 'approvals.sock')), 'shutdown joins and fences a listener still starting')
    assert.equal(duringStart.stats().factoryCalls, 0)

    let release
    const gate = new Promise(resolve => { release = resolve })
    const late = fake({ beforeFactory: () => gate })
    await late.start()
    const first = await openApp()
    await until(() => late.stats().factoryCalls === 1)
    first.socket.destroy(); await pause(15)
    const blockedReconnect = net.createConnection(path.join(runtimeRoot, 'approvals.sock'))
    blockedReconnect.on('error', () => {})
    await new Promise(resolve => blockedReconnect.on('close', resolve))
    assert.equal(late.stats().factoryCalls, 1, 'pending factory retains owner to bound rapid reconnects')
    const stopping = late.service.stop()
    release(); await stopping
    assert.equal(late.stats().starts, 0)
    assert(late.stats().stops > 0, 'late factory is joined and its client closed')

    const node = fake({ execution: [record(undefined, { host: 'node', nodeId: 'remote-node' })] })
    await node.start()
    const nodeApp = await openApp()
    await until(() => nodeApp.messages.some(value => value.type === 'status' && value.state === 'unsupported'))
    await until(() => node.stats().stopped)
    assert.equal(node.stats().attempts, 0)
    await node.service.stop()

    let raced = false
    const race = fake({ onList: async ({ method, callbacks, execution }) => {
      if (!raced && method === 'exec.approval.list') {
        raced = true
        execution[0].resolvedAtMs = Date.now()
        callbacks.onEvent({ event: 'exec.approval.resolved', payload: { id: execution[0].id }, seq: 4 })
        await pause(5)
      }
    } })
    await race.start()
    const raceApp = await openApp()
    await until(() => raceApp.latest() !== undefined && race.stats().lists >= 4)
    assert(raceApp.messages.filter(v => v.type === 'snapshot').every(v => v.entries.length === 0), 'raced stale list never resurrects approval')
    race.callbacks.onEvent({ event: 'unrelated', seq: 12 })
    await until(() => race.stats().lists >= 6)
    const original = fs.readFileSync(path.join(root, 'index.js'))
    fs.appendFileSync(path.join(root, 'index.js'), '\n// updated\n')
    raceApp.socket.write(frame({ type: 'refresh', id: randomUUID() }))
    await until(() => race.stats().stopped)
    fs.writeFileSync(path.join(root, 'index.js'), original)
    await race.service.stop()

    // A foreign file is never unlinked as a stale socket.
    const endpoint = path.join(runtimeRoot, 'approvals.sock')
    fs.writeFileSync(endpoint, 'foreign', { mode: 0o600 })
    const foreign = fake(); await foreign.start()
    assert.equal(fs.readFileSync(endpoint, 'utf8'), 'foreign')
    assert.equal(foreign.stats().factoryCalls, 0)
    await foreign.service.stop(); fs.unlinkSync(endpoint)
    """#
}
