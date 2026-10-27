import Foundation

extension OpenClawApprovalBridgeSource {
    static var runtimeSource: Data {
        runtimeSource(buildIdentifier: OpenClawHookPack.currentBuildIdentifier)
    }

    static func runtimeSource(buildIdentifier: String) -> Data {
        Data(("const managedBuild = \"\(buildIdentifier)\"\n" + #"""
        // Dev Island managed local plugin: openclaw — passive native approvals bridge v1
        import net from "node:net"
        import fs from "node:fs"
        import path from "node:path"
        import { fileURLToPath } from "node:url"
        import { homedir } from "node:os"
        import { createHash, randomUUID } from "node:crypto"
        import { LIMIT, METHOD, VERSION, COMMIT, uuid, identifier, canonical, snapshot, frame, resolveExact } from "./approvals-protocol.mjs"
        import * as protocolModule from "./approvals-protocol.mjs"
        export const pluginBuild = protocolModule.pluginBuild === managedBuild ? managedBuild : undefined
        \#(OpenClawStorageRuntimeSource.source)

        const failure = () => { throw new Error("bridge-unavailable") }
        const own = stat => stat.uid === process.getuid() && (stat.mode & 0o022) === 0
        const same = (a, b) => a.dev === b.dev && a.ino === b.ino
        const keys = (value, allowed) => value && typeof value === "object" && !Array.isArray(value)
          && Object.keys(value).every(key => allowed.includes(key))
        const sources = ["openclaw.plugin.json", "index.js", "approvals-protocol.mjs", "approvals.mjs"]
        const moduleRoot = path.dirname(fileURLToPath(import.meta.url))

        // A same-UID process is inside this trust boundary. Node exposes no
        // public getpeereid; owner-only directories/socket exclude other users.
        export function ownedDirectory(directory) {
          const info = fs.lstatSync(directory)
          if (!info.isDirectory() || !own(info) || (info.mode & 0o077) !== 0) failure()
          return info
        }
        export function fingerprints(root) {
          const result = []
          for (const name of sources) {
            const file = fs.openSync(path.join(root, name), fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK)
            try {
              const info = fs.fstatSync(file)
              if (!info.isFile() || !own(info) || info.size < 1 || info.size > 524288) failure()
              const buffer = Buffer.alloc(info.size + 1)
              const bytes = fs.readSync(file, buffer, 0, buffer.length, 0)
              if (bytes !== info.size || !buffer.subarray(0, bytes).includes("Dev Island managed local plugin: openclaw")) failure()
              result.push(createHash("sha256").update(buffer.subarray(0, bytes)).digest("hex"))
            } finally { fs.closeSync(file) }
          }
          return result.join(":")
        }
        let loadedFingerprint
        try { loadedFingerprint = fingerprints(moduleRoot) } catch {}

        export function supportedConfig(config, environment = process.env, home = process.env.HOME || homedir()) {
          if (!config || typeof config !== "object") return false
          if (["OPENCLAW_GATEWAY_URL", "OPENCLAW_PROFILE", "OPENCLAW_HOME"]
            .some(key => typeof environment[key] === "string" && environment[key].trim())) return false
          for (const key of ["OPENCLAW_STATE_DIR", "OPENCLAW_CONFIG_PATH"]) {
            if (environment[key] !== undefined && typeof environment[key] !== "string") return false
          }
          const state = environment.OPENCLAW_STATE_DIR?.trim(), configPath = environment.OPENCLAW_CONFIG_PATH?.trim()
          if (state || configPath) {
            if (typeof home !== "string" || !path.isAbsolute(home)) return false
            const defaultProfile = path.join(home, ".openclaw")
            if (state && (!path.isAbsolute(state) || state !== defaultProfile)) return false
            try {
              const expected = path.join(fs.realpathSync.native(defaultProfile), "openclaw.json")
              if (configPath && (!path.isAbsolute(configPath) || configPath !== expected)) return false
              const file = fs.lstatSync(expected)
              if (!file.isFile() || !own(file) || file.nlink !== 1) return false
            } catch { return false }
          }
          if (config.gateway?.mode && config.gateway.mode !== "local") return false
          if (config.gateway?.bind && config.gateway.bind !== "loopback") return false
          if (config.gateway?.remote?.url || config.gateway?.tls?.enabled === true) return false
          // Native channel forwarder and iOS resolved follow-ups are private SDK
          // callbacks. Do not bypass them in configurations using forwarding.
          return config.approvals?.exec?.enabled !== true && config.approvals?.plugin?.enabled !== true
        }

        export function decoder(onMessage) {
          let pending = Buffer.alloc(0)
          return chunk => {
            if (!Buffer.isBuffer(chunk)) failure()
            // Consume coalesced frames without accumulating an unbounded queue.
            while (chunk.length) {
              const needed = pending.length < 4 ? 4 : 4 + pending.readUInt32BE(0)
              const count = Math.min(needed - pending.length, chunk.length)
              pending = Buffer.concat([pending, chunk.subarray(0, count)])
              chunk = chunk.subarray(count)
              if (pending.length < 4) continue
              const length = pending.readUInt32BE(0)
              if (length < 2 || length > LIMIT.frame) failure()
              if (pending.length !== length + 4) continue
              const body = pending.subarray(4)
              const text = new TextDecoder("utf-8", { fatal: true }).decode(body)
              pending = Buffer.alloc(0)
              onMessage(JSON.parse(text))
            }
          }
        }

        const stopClient = async client => {
          if (!client) return
          // Stop synchronously first: no reconnect or delayed enqueue may run.
          try { client.stop() } catch {}
          try { await client.stopAndWait({ timeoutMs: 1500 }) } catch {}
        }
        const absentListener = endpoint => new Promise(resolve => {
          const probe = net.createConnection(endpoint)
          const timer = setTimeout(() => { probe.destroy(); resolve(false) }, 250)
          probe.once("connect", () => { clearTimeout(timer); probe.destroy(); resolve(false) })
          probe.once("error", error => { clearTimeout(timer); resolve(error.code === "ECONNREFUSED") })
        })

        // Dependencies are injected only by the generated host entry or isolated
        // tests. The App wire cannot choose paths, SDK factories or RPC methods.
        export function createApprovalService({ loadSDK, root = moduleRoot, home = process.env.HOME || homedir(),
          environment = process.env, loaded = loadedFingerprint } = {}) {
          let server, endpointInfo, directoryInfo, profileIdentity, serviceContext, owner, closing, startup, started = false, lifecycle = 0, retired = false
          const operations = new Set(), armed = new Map(), attempted = new Map(), submissions = new Map()
          const stateRoot = path.join(home, ".openclaw")
          let physicalProfile
          try { physicalProfile = fs.realpathSync.native(stateRoot) } catch { retired = true }
          // libuv unlinks the bind pathname when closing. Pin that pathname to
          // the real profile so a retargeted user alias cannot delete its socket.
          const internalRoot = path.join(physicalProfile || stateRoot, "hooks", "dev-island")
          const runtime = path.join(internalRoot, "runtime")
          const endpoint = path.join(runtime, "approvals.sock")
          const ownedProfile = () => {
            const identity = info => [info.dev, info.ino, info.mode, info.uid].map(String).join(":")
            const entry = fs.lstatSync(stateRoot, { bigint: true })
            if (entry.uid !== BigInt(process.getuid()) || (!entry.isDirectory() && !entry.isSymbolicLink())) failure()
            const physical = fs.realpathSync.native(stateRoot)
            if (physical !== physicalProfile) failure()
            const target = _storageDirectory(physical)
            if (identity(fs.lstatSync(stateRoot, { bigint: true })) !== identity(entry)
              || identity(fs.statSync(stateRoot, { bigint: true })) !== identity(target)) failure()
            const current = JSON.stringify([physical, identity(entry), identity(target)])
            if (profileIdentity !== undefined && profileIdentity !== current) failure()
            profileIdentity = current
            return physical
          }
          const track = promise => {
            operations.add(promise)
            promise.finally(() => operations.delete(promise)).catch(() => {})
            return promise
          }
          const retireStorage = () => {
            retired = true; started = false; armed.clear()
            if (owner) end(owner)
            void stop()
          }
          const owned = () => {
            try {
              if (retired || !pluginBuild || !loaded || root !== moduleRoot || !_storageCheck()) failure()
              const profile = ownedProfile()
              for (const directory of [path.join(profile, "hooks"), path.join(profile, "hooks", "dev-island")]) _storageDirectory(directory)
              if (fingerprints(root) !== loaded) failure()
              if (directoryInfo && !same(ownedDirectory(runtime), directoryInfo)) failure()
              if (endpointInfo) {
                const info = fs.lstatSync(endpoint)
                if (!info.isSocket() || !own(info) || (info.mode & 0o077) !== 0 || !same(info, endpointInfo)) failure()
              }
              ownedProfile()
            } catch { retireStorage(); failure() }
          }
          const current = session => !retired && started && owner === session && !session.dead
          const send = (session, value) => {
            if (!current(session)) return false
            owned()
            const packet = frame(value)
            if (session.socket.writableLength + packet.length > LIMIT.frame + 4) failure()
            session.socket.write(packet)
            return true
          }
          const end = session => {
            if (session.dead) return session.cleanup
            session.dead = true
            for (const [id, permit] of armed) if (permit.session === session) armed.delete(id)
            clearTimeout(session.helloTimer); clearInterval(session.heartbeat); clearTimeout(session.expiry)
            session.controller.abort(); session.entries.clear(); session.socket.destroy()
            // Keep ownership until a still-pending factory also finishes. A
            // rapid reconnect must not accumulate orphan helper factories.
            session.cleanup = track(Promise.allSettled([session.activation, stopClient(session.client)]))
            session.cleanup.finally(() => { if (owner === session) owner = undefined }).catch(() => {})
            return session.cleanup
          }
          const unavailable = (session, state = "unavailable") => {
            if (!current(session) || session.failing) return
            session.failing = true
            try { send(session, { type: "status", state }) } catch {}
            // Withdraw the delivery client immediately. Keep the framed reason
            // readable briefly, but no decision remains armed during this time.
            for (const [id, permit] of armed) if (permit.session === session) armed.delete(id)
            session.nativeReady = false
            try { session.client?.stop() } catch {}
            session.socket.end()
            const timer = setTimeout(() => end(session), 50); timer.unref()
          }
          const publish = session => {
            if (!current(session) || !session.nativeReady) return
            const entries = [...session.entries.values()].filter(entry => entry.expiresAtMs > Date.now())
            session.entries = new Map(entries.map(entry => [entry.kind + ":" + entry.id, entry]))
            send(session, { type: "snapshot", instance: session.instance, sequence: ++session.sequence, entries })
            clearTimeout(session.expiry)
            if (entries.length) session.expiry = setTimeout(() => {
              try { publish(session) } catch { unavailable(session) }
            }, Math.min(2147483647, Math.max(1, Math.min(...entries.map(entry => entry.expiresAtMs)) - Date.now())))
          }
          const readNative = async session => {
            const options = { timeoutMs: 2500, signal: session.controller.signal }
            const [execution, plugin] = await Promise.all([
              session.client.request("exec.approval.list", {}, options),
              session.client.request("plugin.approval.list", {}, options),
            ])
            if (!current(session)) failure()
            const entries = snapshot(execution, plugin, session.instance)
            if (entries.some(entry => entry.kind === "execution" && entry.host !== "gateway")) throw new Error("unsupported")
            return entries
          }
          const refresh = session => {
            if (!current(session) || !session.nativeReady) return Promise.resolve()
            session.dirty = true
            if (session.refreshing) return session.refreshing
            session.refreshing = track((async () => {
              // A requested/resolved event racing either list invalidates both
              // lists. Only a complete event-stable pair replaces the snapshot.
              let passes = 0
              while (current(session) && session.dirty) {
                session.dirty = false
                if (++passes > 8) throw new Error("unsupported")
                const epoch = session.eventEpoch
                const entries = await readNative(session)
                owned()
                if (epoch !== session.eventEpoch) { session.dirty = true; continue }
                session.entries = new Map(entries.map(entry => [entry.kind + ":" + entry.id, entry]))
                publish(session)
                send(session, { type: "status", state: "ready" })
              }
            })().catch(error => unavailable(session, ["unsupported", "unsupported-approval"].includes(error?.message) ? "unsupported" : "unavailable"))
              .finally(() => { session.refreshing = undefined }))
            return session.refreshing
          }
          const activate = async session => {
            try {
              owned()
              if (!supportedConfig(serviceContext.config, environment, home)) { unavailable(session, "unsupported"); return }
              const sdk = await loadSDK()
              if (!current(session)) return
              owned()
              const client = await sdk.createOperatorApprovalsGatewayClient({
                config: serviceContext.config, clientDisplayName: "Dev Island",
                onHelloOk(hello) {
                  if (!current(session)) return
                  try {
                    owned()
                    const methods = ["exec.approval.list", "plugin.approval.list", METHOD]
                    const events = ["exec.approval.requested", "exec.approval.resolved", "plugin.approval.requested", "plugin.approval.resolved"]
                    if (hello.protocol !== 4 || hello.server?.version !== VERSION || !identifier(hello.server?.connId)
                      || !hello.auth?.scopes?.includes("operator.approvals")
                      || !methods.every(method => hello.features?.methods?.includes(method))
                      || !events.every(event => hello.features?.events?.includes(event))) { unavailable(session, "unsupported"); return }
                    session.connId = hello.server.connId; session.nativeReady = true
                    void refresh(session)
                  } catch { unavailable(session) }
                },
                onEvent(event) {
                  if (!current(session)) return
                  try { owned() } catch { return }
                  const gap = Number.isSafeInteger(event.seq) && session.eventSequence !== undefined && event.seq !== session.eventSequence + 1
                  if (Number.isSafeInteger(event.seq)) session.eventSequence = event.seq
                  if (gap || /^(exec|plugin)\.approval\./.test(event.event ?? "")) {
                    ++session.eventEpoch
                    // Withdraw resolved items immediately while the two-list
                    // reconciliation runs. Unknown events close the helper.
                    if (/\.resolved$/.test(event.event ?? "") && identifier(event.payload?.id)) {
                      const kind = event.event.startsWith("exec.") ? "execution" : "plugin"
                      session.entries.delete(kind + ":" + event.payload.id)
                      try { publish(session) } catch { unavailable(session); return }
                    } else if (/^(exec|plugin)\.approval\./.test(event.event ?? "") && !/\.requested$/.test(event.event)) {
                      unavailable(session, "unsupported"); return
                    }
                    void refresh(session)
                  }
                },
                onClose() { unavailable(session) }, onConnectError() { unavailable(session) }, onReconnectPaused() { unavailable(session) },
              })
              if (!current(session)) { await stopClient(client); return }
              session.client = client
              if (client.getConnectionMetadata?.().hasDeviceIdentity !== false) { unavailable(session, "unsupported"); return }
              owned()
              const readiness = await sdk.startGatewayClientWhenEventLoopReady(client)
              if (!current(session)) { await stopClient(client); return }
              owned()
              if (!readiness?.ready) unavailable(session)
            } catch { unavailable(session) }
          }
          const receipt = (session, id, status) => send(session, { type: "receipt", id, instance: session.instance, status })
          const decision = async (session, message) => {
            if (!keys(message, ["type", "id", "kind", "requestID", "revision", "choice"]) || !uuid(message.id)
              || !["execution", "plugin"].includes(message.kind) || !identifier(message.requestID)
              || !/^[a-f0-9]{64}$/.test(message.revision ?? "") || !["allow-once", "deny"].includes(message.choice)) failure()
            owned()
            if (!session.nativeReady || session.submitting) { receipt(session, message.id, "unavailable"); return }
            const expected = session.entries.get(message.kind + ":" + message.requestID)
            if (!expected || expected.expiresAtMs <= Date.now()) { receipt(session, message.id, "handledElsewhere"); return }
            if (expected.revision !== message.revision || !expected.choices.includes(message.choice)) { receipt(session, message.id, "changed"); return }
            const now = Date.now()
            for (const table of [attempted, submissions]) for (const [key, expiry] of table) if (expiry <= now) table.delete(key)
            const requestKey = expected.kind + ":" + expected.id + ":" + expected.createdAtMs
            if (submissions.has(message.id) || attempted.has(requestKey)) { receipt(session, message.id, "unconfirmed"); return }
            if (submissions.size >= 2048 || attempted.size >= 2048) { unavailable(session, "unsupported"); return }
            submissions.set(message.id, Math.max(now + 15000, expected.expiresAtMs + 15000))
            session.submitting = true
            let mayHaveSent = false
            try {
              await refresh(session)
              if (!current(session) || !session.nativeReady) return
              owned()
              const fresh = session.entries.get(expected.kind + ":" + expected.id)
              if (!fresh) { receipt(session, message.id, "handledElsewhere"); return }
              if (fresh.revision !== expected.revision) { receipt(session, message.id, "changed"); return }
              attempted.set(requestKey, expected.expiresAtMs + 15000)
              armed.set(message.id, { session, expected, choice: message.choice, deadline: Date.now() + 2500 })
              mayHaveSent = true
              const result = await session.client.request(METHOD, { id: message.id }, { timeoutMs: 3000, signal: session.controller.signal })
              if (!current(session)) return
              const status = ["confirmed", "handledElsewhere", "changed", "unconfirmed", "unavailable"].includes(result?.status) ? result.status : "unconfirmed"
              receipt(session, message.id, status)
              void refresh(session)
            } catch {
              if (current(session)) receipt(session, message.id, mayHaveSent ? "unconfirmed" : "unavailable")
            } finally { armed.delete(message.id); session.submitting = false }
          }
          const accept = socket => {
            try { owned() } catch { socket.destroy(); return }
            if (!started || owner) { socket.destroy(); return }
            const session = { socket, instance: randomUUID(), dead: false, nativeReady: false, entries: new Map(),
              sequence: 0, eventEpoch: 0, controller: new AbortController(), lastSeen: Date.now() }
            owner = session
            session.helloTimer = setTimeout(() => end(session), 2000)
            socket.on("error", () => end(session)); socket.on("close", () => end(session)); socket.on("end", () => end(session))
            const consume = decoder(message => {
              if (!current(session)) return
              session.lastSeen = Date.now()
              if (!session.hello) {
                if (!keys(message, ["type", "protocol", "appInstance"]) || message.type !== "hello" || message.protocol !== 2 || !uuid(message.appInstance)) failure()
                owned(); session.hello = true; clearTimeout(session.helloTimer)
                send(session, { type: "ready", protocol: 2, instance: session.instance, pid: process.pid, version: VERSION, commit: COMMIT, loadedStorage: _storageLoadedIdentity })
                send(session, { type: "status", state: "checking" })
                session.heartbeat = setInterval(() => {
                  try { owned(); if (Date.now() - session.lastSeen > 15000) end(session) } catch { end(session) }
                }, 1000)
                session.activation = track(activate(session)); return
              }
              if (session.failing) return
              if (message.type === "ping" && keys(message, ["type", "id"]) && uuid(message.id)) send(session, { type: "pong", id: message.id })
              else if (message.type === "refresh" && keys(message, ["type", "id"]) && uuid(message.id)) { owned(); void refresh(session) }
              else if (message.type === "decision") track(decision(session, message).catch(() => end(session)))
              else if (message.type === "stop" && keys(message, ["type"])) end(session)
              else failure()
            })
            socket.on("data", chunk => { try { consume(chunk) } catch { end(session) } })
          }
          const handle = options => track(handleRequest(options))
          const handleRequest = async ({ params, client, context, respond }) => {
            // Public typed GatewayRequestHandlerOptions.context, never retained.
            // The opaque one-use permit binds the RPC to this exact helper and
            // App generation; caller-controlled IDs are never native IDs.
            const permit = keys(params, ["id"]) && uuid(params.id) ? armed.get(params.id) : undefined
            if (!permit || !current(permit.session) || !permit.session.nativeReady || Date.now() > permit.deadline
              || client?.connId !== permit.session.connId) { respond(true, { status: "unavailable" }); return }
            armed.delete(params.id)
            let status = "unavailable"
            try {
              const configReader = context.getRuntimeConfig
              const config = canonical(configReader())
              const gatewayContext = context.resolveGatewayContext?.() ?? context
              const assertCurrent = () => {
                if (!current(permit.session) || !permit.session.nativeReady || Date.now() > permit.deadline
                  || client?.connId !== permit.session.connId || client?.invalidated
                  || context.getRuntimeConfig !== configReader || (context.resolveGatewayContext?.() ?? context) !== gatewayContext) failure()
                owned()
                const latest = configReader()
                if (!supportedConfig(latest, environment, home) || canonical(latest) !== config) {
                  unavailable(permit.session, "unsupported"); failure()
                }
              }
              assertCurrent()
              status = await resolveExact({ context, client, expected: permit.expected, instance: permit.session.instance,
                choice: permit.choice, assertCurrent })
            } catch {}
            respond(true, { status })
          }
          const stop = (fromStartup = false) => {
            ++lifecycle
            if (closing) return closing
            started = false; armed.clear()
            const session = owner
            if (session) end(session)
            const listener = server; server = undefined
            closing = (async () => {
              if (listener) await new Promise(resolve => { try { listener.close(resolve) } catch { resolve() } })
              if (fromStartup !== true && startup) await startup
              await Promise.allSettled([...operations])
              if (endpointInfo) {
                try {
                  if (same(ownedDirectory(runtime), directoryInfo) && same(fs.lstatSync(endpoint), endpointInfo)) fs.unlinkSync(endpoint)
                } catch {}
              }
              endpointInfo = undefined; owner = undefined
            })()
            return closing
          }
          const start = ctx => {
            if (retired || !_storageCheck()) { retireStorage(); return Promise.resolve() }
            if (started) return Promise.resolve()
            if (startup) return startup
            const ticket = ++lifecycle
            const validStart = () => { if (retired || ticket !== lifecycle) failure(); owned() }
            const operation = (async () => {
              if (closing) {
                await closing
                if (ticket !== lifecycle) return
                closing = undefined
              }
              serviceContext = ctx
              try {
              if (!supportedConfig(ctx.config, environment, home) || path.resolve(ctx.stateDir) !== stateRoot
                || Buffer.byteLength(endpoint) + 1 > 104) failure()
              owned()
              try { fs.mkdirSync(runtime, { mode: 0o700 }) } catch (error) { if (error.code !== "EEXIST") throw error }
              directoryInfo = ownedDirectory(runtime)
              let stale
              try { stale = fs.lstatSync(endpoint) } catch (error) { if (error.code !== "ENOENT") throw error }
              if (stale) {
                if (!stale.isSocket() || !own(stale) || (stale.mode & 0o077) !== 0 || !await absentListener(endpoint)) failure()
                validStart()
                owned()
                if (!same(stale, fs.lstatSync(endpoint))) failure()
                fs.unlinkSync(endpoint)
              }
              server = net.createServer(accept)
              const listener = server
              await new Promise((resolve, reject) => {
                const clean = () => { listener.off("error", failed); listener.off("close", closed); listener.off("listening", ready) }
                const failed = () => { clean(); reject(new Error("bridge-unavailable")) }
                const closed = () => failed()
                const ready = () => { clean(); resolve() }
                listener.once("error", failed); listener.once("close", closed); listener.once("listening", ready)
                listener.listen(endpoint)
              })
              validStart()
              server.removeAllListeners("error")
              server.on("error", () => { if (owner) unavailable(owner); void stop() })
              fs.chmodSync(endpoint, 0o600)
              endpointInfo = fs.lstatSync(endpoint); owned(); started = true
              } catch {
              if (!closing) await stop(true)
              // A disabled passive bridge must not take down the lifecycle
              // observer or Gateway startup. No raw error/config is logged.
              ctx.logger?.warn?.("Dev Island native approvals unavailable; use OpenClaw.")
              }
            })()
            startup = operation
            operation.finally(() => { if (startup === operation) startup = undefined }).catch(() => {})
            return operation
          }
          return { id: "dev-island-native-approvals", start, stop, handle, retireStorage }
        }
        export function installApprovalBridge(api, dependencies) {
          if (api.registrationMode !== "full") return
          if (dependencies?.expectedBuild !== pluginBuild || !loadedStorageKey
            || dependencies?.expectedStorageKey !== loadedStorageKey || !_storageCheck()) return
          if (typeof api.registerGatewayMethod !== "function" || typeof api.registerService !== "function") return
          const stateKey = Symbol.for("dev-island.openclaw.approvals.storage-v2")
          const previous = globalThis[stateKey]
          if (previous && previous.loaded !== _storageLoadedKey) previous.service.retireStorage()
          const shared = previous?.loaded === _storageLoadedKey ? previous
            : { loaded: _storageLoadedKey, service: createApprovalService(dependencies) }
          globalThis[stateKey] = shared
          const service = shared.service
          api.registerGatewayMethod(METHOD, service.handle, { scope: "operator.approvals" })
          api.registerService({ id: service.id, start: service.start, stop: service.stop })
          api.lifecycle?.registerRuntimeLifecycle?.({ id: service.id, cleanup(context) {
            if (!context.sessionKey && !context.runId) return service.stop()
          } })
        }
        """#).utf8)
    }
}
