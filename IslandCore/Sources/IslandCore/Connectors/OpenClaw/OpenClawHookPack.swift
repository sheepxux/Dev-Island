import Foundation
import CryptoKit

/// Managed observer for the reviewed OpenClaw 2026.9.8 SDK. The native plugin
/// observes classified user runs; the internal hook only observes session resets.
/// Both loaders share a bounded runtime and ordered, authenticated loopback queue.
enum OpenClawHookPack {
    static let schemaVersion = 2
    static let managedMarker = "Dev Island managed local plugin: openclaw"
    static let pinnedVersion = "2026.9.8"
    static let pinnedCommit = "fc23bc8"
    static let hookName = "dev-island"
    static let manifestFileName = "HOOK.md"
    static let handlerFileName = "handler.js"
    static let pluginManifestFileName = "openclaw.plugin.json"
    static let pluginEntryFileName = "index.js"
    static let sharedRuntimeFileName = "observer.mjs"
    static let events = ["command:new", "command:reset"]
    static let gatewayRestartCommand = "openclaw gateway restart --safe"
    // Explicit renderer slots avoid hashing a value which contains itself.
    static let buildPlaceholder = String(repeating: "_", count: 64)
    static let currentBuildIdentifier = buildIdentifier(port: LocalHooksInstaller.defaultPort)

    static func reviewedStoragePayloads(port: Int) -> [[String: Data]] {
        [OpenClawReviewedHookPack.render(port: port), render(port: port)].map {
            Dictionary(uniqueKeysWithValues: $0.files.map { ($0.name, $0.data) })
        }
    }

    static func render(port: Int) -> ManagedHookPack {
        precondition((1...65_535).contains(port), "OpenClaw hook pack port is invalid")
        let placeholders = placeholderFiles(port: port)
        let identifier = canonicalBuildIdentifier(files: placeholders)
        let files = files(port: port, buildIdentifier: identifier)
        precondition(files.map(\.name) == placeholders.map(\.name))
        precondition(files.allSatisfy { $0.data.range(of: Data(buildPlaceholder.utf8)) == nil })
        return ManagedHookPack(directoryName: hookName, files: files)
    }

    static func buildIdentifier(port: Int) -> String {
        canonicalBuildIdentifier(files: placeholderFiles(port: port))
    }

    static func canonicalBuildIdentifier(files: [ManagedHookPack.File]) -> String {
        var hasher = SHA256()
        hasher.update(data: Data("dev-island.openclaw.pack-build.v1\0".utf8))
        func append(_ data: Data) {
            var length = UInt64(data.count).bigEndian
            withUnsafeBytes(of: &length) { hasher.update(data: Data($0)) }
            hasher.update(data: data)
        }
        for file in files {
            append(Data(file.name.utf8))
            append(file.data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func placeholderFiles(port: Int) -> [ManagedHookPack.File] {
        files(port: port, buildIdentifier: buildPlaceholder)
    }

    private static func files(port: Int, buildIdentifier: String) -> [ManagedHookPack.File] {
        [
            .init(name: manifestFileName, data: manifest(port: port, buildIdentifier: buildIdentifier)),
            .init(name: handlerFileName, data: handler(port: port, buildIdentifier: buildIdentifier)),
            .init(name: pluginManifestFileName, data: pluginManifest(buildIdentifier: buildIdentifier)),
            .init(name: pluginEntryFileName, data: pluginEntry(buildIdentifier: buildIdentifier)),
            .init(name: sharedRuntimeFileName, data: observer(port: port, buildIdentifier: buildIdentifier)),
            .init(name: OpenClawApprovalBridgeSource.protocolFileName,
                  data: OpenClawApprovalBridgeSource.protocolSource(buildIdentifier: buildIdentifier)),
            .init(name: OpenClawApprovalBridgeSource.runtimeFileName,
                  data: OpenClawApprovalBridgeSource.runtimeSource(buildIdentifier: buildIdentifier)),
        ]
    }

    static func manifest(port: Int) -> Data { manifest(port: port, buildIdentifier: buildIdentifier(port: port)) }
    static func handler(port: Int) -> Data { handler(port: port, buildIdentifier: buildIdentifier(port: port)) }
    static func pluginManifest() -> Data { pluginManifest(buildIdentifier: currentBuildIdentifier) }
    static func pluginEntry() -> Data { pluginEntry(buildIdentifier: currentBuildIdentifier) }
    static func observer(port: Int) -> Data { observer(port: port, buildIdentifier: buildIdentifier(port: port)) }

    private static func manifest(port: Int, buildIdentifier: String) -> Data {
        let eventList = events.map { "\"\($0)\"" }.joined(separator: ", ")
        return Data("""
        ---
        name: \(hookName)
        description: "Dev Island managed local hook: observes session resets"
        metadata:
          { "openclaw": { "emoji": "🏝", "events": [\(eventList)], "os": ["darwin"] } }
        ---
        # \(managedMarker)
        <!-- Managed build: \(buildIdentifier) -->
        Managed by Dev Island; do not edit. Shares reset ordering with the native observer at http://127.0.0.1:\(port)/hooks/openclaw. Only session/run identity, workspace path and categorical lifecycle state are sent; no message content is sent.

        """.utf8)
    }

    private static func pluginManifest(buildIdentifier: String) -> Data {
        Data("""
        {
          "id": "\(hookName)",
          "name": "Dev Island",
          "description": "\(managedMarker) (build \(buildIdentifier))",
          "version": "3.3.0",
          "activation": { "onStartup": true },
          "configSchema": { "type": "object", "additionalProperties": false, "properties": {} }
        }

        """.utf8)
    }

    private static func handler(port: Int, buildIdentifier: String) -> Data {
        Data("""
        // \(managedMarker) v2
        // Managed build: \(buildIdentifier)
        // OpenClaw \(pinnedVersion) (\(pinnedCommit)). Managed by Dev Island; do not edit.
        import { observer } from "./\(sharedRuntimeFileName)"

        export default async function handler(event) {
          try { observer.reset(event) } catch {}
        }

        """.utf8)
    }

    private static func pluginEntry(buildIdentifier: String) -> Data {
        Data("""
        // \(managedMarker) v3
        // OpenClaw \(pinnedVersion) (\(pinnedCommit)). Managed by Dev Island; do not edit.
        // The host requires hooks.allowConversationAccess=true for before_agent_run.
        // Its payload is never inspected, retained, forwarded or modified.
        import * as observerModule from "./\(sharedRuntimeFileName)"
        import * as approvalModule from "./\(OpenClawApprovalBridgeSource.runtimeFileName)"
        import { createOperatorApprovalsGatewayClient, startGatewayClientWhenEventLoopReady } from "openclaw/plugin-sdk/gateway-runtime"
        const pluginBuild = "\(buildIdentifier)"
        const observer = observerModule.observer
        const receiptBuild = observerModule.pluginBuild === pluginBuild
          && approvalModule.pluginBuild === pluginBuild
          && observerModule.loadedStorageKey && observerModule.loadedStorageKey === approvalModule.loadedStorageKey ? pluginBuild : undefined

        export default {
          id: "\(hookName)",
          register(api) {
            if (typeof api.on !== "function" || typeof api.agent?.events?.registerAgentEventSubscription !== "function") {
              throw new Error("Dev Island requires the OpenClaw 2026.9.8 observer API")
            }
            api.on("before_agent_run", (_payload, context) => {
              try { observer.start(context, receiptBuild) } catch {}
            })
            api.on("subagent_spawned", (event, context) => {
              try { observer.childSpawned(event, context, receiptBuild) } catch {}
            })
            api.on("after_tool_call", (event, context) => {
              try { observer.childToolResult(event, context, receiptBuild) } catch {}
            })
            api.on("subagent_ended", (event, context) => {
              try { observer.childEnded(event, context, receiptBuild) } catch {}
            })
            api.agent.events.registerAgentEventSubscription({
              id: "dev-island-lifecycle",
              streams: ["lifecycle"],
              handle(event) { try { observer.lifecycle(event, receiptBuild) } catch {} },
            })
            approvalModule.installApprovalBridge(api, { expectedBuild: receiptBuild, expectedStorageKey: observerModule.loadedStorageKey, loadSDK: async () => ({ createOperatorApprovalsGatewayClient, startGatewayClientWhenEventLoopReady }) })
          },
        }

        """.utf8)
    }

    private static func observer(port: Int, buildIdentifier: String) -> Data {
        Data(
            """
            // \(managedMarker) v2
            // OpenClaw \(pinnedVersion) (\(pinnedCommit)). Managed by Dev Island; do not edit.
            import { open } from "node:fs/promises"
            import { constants } from "node:fs"
            import { homedir } from "node:os"
            import { randomUUID } from "node:crypto"
            export const pluginBuild = "\(buildIdentifier)"
            \(OpenClawStorageRuntimeSource.source)

            const endpoint = "http://127.0.0.1:\(port)/hooks/openclaw"
            const authorizationPath = (() => {
              try {
                const home = process.env.HOME || homedir()
                return typeof home === "string" && home.length > 0
                  ? home + "/\(LocalHookAuthorizationStore.relativeHeaderFilePath)"
                  : undefined
              } catch {
                return undefined
              }
            })()

            const authorization = async () => {
              if (!authorizationPath) return undefined
              let file
              try {
                file = await open(authorizationPath, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK)
                const info = await file.stat()
                if (!info.isFile() || info.size < 1 || info.size > \(LocalHookAuthorizationStore.maximumHeaderFileBytes)) return undefined
                const buffer = Buffer.alloc(\(LocalHookAuthorizationStore.maximumHeaderFileBytes + 1))
                const { bytesRead } = await file.read(buffer, 0, buffer.length, 0)
                if (bytesRead < 1 || bytesRead > \(LocalHookAuthorizationStore.maximumHeaderFileBytes)) return undefined
                let text = buffer.subarray(0, bytesRead).toString("utf8")
                if (text.endsWith("\\n")) text = text.slice(0, -1)
                if (text.includes("\\n") || text.includes("\\r")) return undefined
                const prefix = "\(LocalHookAuthorization.headerName): \(LocalHookAuthorization.versionPrefix)"
                if (!text.startsWith(prefix)) return undefined
                const value = text.slice("\(LocalHookAuthorization.headerName): ".length)
                if (value.length !== \(LocalHookAuthorization.encodedValueByteCount)) return undefined
                const suffix = value.slice("\(LocalHookAuthorization.versionPrefix)".length)
                if (![...suffix].every((character) => "0123456789abcdef".includes(character))) return undefined
                return value
              } catch {
                return undefined
              } finally {
                if (file) await file.close().catch(() => {})
              }
            }

            const headers = async () => {
              const credential = await authorization()
              if (!credential) return undefined
              return {
                "Content-Type": "application/json",
                "\(LocalHooksInstaller.requestHeaderName)": "\(LocalHooksInstaller.requestHeaderValue)",
                "\(LocalHookAuthorization.headerName)": credential,
              }
            }

            const identifier = (value) => typeof value === "string" && value.length > 0
              && value.trim() === value && Buffer.byteLength(value, "utf8") <= 256
              && !/[\\u0000-\\u001f\\u007f]/.test(value)
            const isConversationKey = (key) => {
              if (!identifier(key) || Buffer.byteLength(key, "utf8") > \(LocalAgentEvent.maximumSessionIDBytes)) return false
              const lower = key.toLowerCase()
              const match = /^agent:[^:]+:(.+)$/.exec(lower)
              if (!match) return false
              const rest = match[1]
              if (rest.startsWith("cron:") || rest.startsWith("hook:") || rest.startsWith("subagent:")) return false
              return !lower.includes(":subagent:") && !lower.includes(":heartbeat")
            }
            const workspace = (value) => typeof value === "string" && value.startsWith("/")
              && Buffer.byteLength(value, "utf8") <= \(LocalAgentEvent.maximumCWDBytes) ? value : undefined

            const createObserver = () => {
              const observerID = randomUUID()
              let sequence = 0
              let pending = 0
              let reservedTerminals = 0
              const deliveries = new Map()
              const runs = new Map()
              const deferredResets = new Map()
              const gapSessions = new Set()
              let globallyGapped = false
              const MAX_RUNS = 512
              const MAX_RESETS = 256
              const MAX_GAPS = 1024
              let storageRetired = false
              const requests = new Set()
              const retireStorage = () => {
                storageRetired = true
                deliveries.clear(); runs.clear(); deferredResets.clear(); gapSessions.clear()
                for (const request of requests) request.abort()
                requests.clear()
              }
              const storageCurrent = () => {
                if (storageRetired) return false
                if (_storageCheck()) return true
                retireStorage(); return false
              }

              const send = async (body) => {
                if (!storageCurrent()) return
                const requestHeaders = await headers()
                if (!requestHeaders || !storageCurrent()) return
                const controller = new AbortController()
                requests.add(controller)
                const timeout = setTimeout(() => controller.abort(), 1000)
                return fetch(endpoint, {
                  method: "POST", redirect: "error", headers: requestHeaders,
                  body: JSON.stringify(body), signal: controller.signal,
                }).finally(() => { clearTimeout(timeout); requests.delete(controller) })
              }
              const envelope = (event, sessionKey, fields = {}, receiptBuild) => {
                const body = {
                  schema_version: \(schemaVersion), event, session_key: sessionKey,
                  observer_id: observerID, event_sequence: ++sequence,
                }
                if (receiptBuild === pluginBuild) body.plugin_build = pluginBuild
                if (receiptBuild === pluginBuild || event.startsWith("command:")) body.loaded_storage = _storageLoadedIdentity
                if (identifier(fields.runID)) body.run_id = fields.runID
                if (identifier(fields.sessionID)) body.session_id = fields.sessionID
                if (identifier(fields.parentSessionKey)) body.parent_session_key = fields.parentSessionKey
                if (identifier(fields.parentRunID)) body.parent_run_id = fields.parentRunID
                if (fields.cwd) body.cwd = fields.cwd
                return body
              }
              const enqueue = (body) => {
                if (!storageCurrent()) return
                // Copy only primitives before any await; vendor objects never enter the queue.
                // A child's packets share its root's queue. A valid parent
                // start therefore arrives before a child can be attached.
                const sessionKey = body.parent_session_key || body.session_key
                const previous = deliveries.get(sessionKey) || Promise.resolve()
                pending += 1
                const next = previous.then(() => send(body)).catch(() => {}).finally(() => {
                  pending -= 1
                  if (deliveries.get(sessionKey) === next) deliveries.delete(sessionKey)
                  flushResets()
                })
                deliveries.set(sessionKey, next)
              }
              const flushResets = () => {
                if (!storageCurrent()) return
                for (const [key, body] of deferredResets) {
                  if (pending + reservedTerminals >= 64) break
                  deferredResets.delete(key)
                  enqueue(body)
                }
              }
              const retire = (record, event, receiptBuild) => {
                if (!record.active) return
                record.active = false
                reservedTerminals -= 1
                // Every accepted start reserves this queue slot, even when delivery is stalled.
                enqueue(envelope(event, record.sessionKey, record, receiptBuild))
                if (event === "run:unobserved") retireChildren(record.sessionKey, false, record.runID, receiptBuild)
              }
              const makeRoom = () => {
                if (runs.size < MAX_RUNS) return true
                for (const [id, record] of runs) {
                  if (!record.active && !record.reset && !record.childJoinGap) {
                    runs.delete(id)
                    return true
                  }
                }
                // Never evict active, reset or lost-child-coverage tombstones
                // to accept new activity; an old run may still retry.
                return false
              }
              const markCoverageGap = (sessionKey, receiptBuild) => {
                if (!gapSessions.has(sessionKey) && gapSessions.size >= MAX_GAPS) globallyGapped = true
                else gapSessions.add(sessionKey)
                // Losing a concurrent run means the remaining runs cannot prove session completion.
                for (const record of runs.values()) {
                  if (globallyGapped || record.sessionKey === sessionKey) retire(record, "run:unobserved", receiptBuild)
                }
                retireChildren(globallyGapped ? undefined : sessionKey, false, undefined, receiptBuild)
              }
              \(OpenClawSubagentObserverSource.runtime)
              const methods = {
                childSpawned, childToolResult, childEnded,
                start(context, receiptBuild) {
                  if (!context || typeof context !== "object" || !identifier(context.runId)) return
                  const existing = runs.get(context.runId)
                  if (existing?.reset) return
                  if (context.trigger !== "user" || !isConversationKey(context.sessionKey)) {
                    if (existing) retire(existing, "run:unobserved", receiptBuild)
                    return
                  }
                  const sessionID = identifier(context.sessionId) ? context.sessionId : undefined
                  if (existing && (existing.sessionKey !== context.sessionKey || existing.sessionID !== sessionID)) return
                  if (existing?.active) return
                  if (globallyGapped || gapSessions.has(context.sessionKey)) return
                  if (deferredResets.has(context.sessionKey) || pending + reservedTerminals + 2 > 64
                    || (!existing && !makeRoom())) {
                    markCoverageGap(context.sessionKey, receiptBuild)
                    return
                  }
                  prepareChildStaging(context.sessionKey)
                  const record = existing || {
                    runID: context.runId, sessionKey: context.sessionKey, sessionID,
                    cwd: workspace(context.workspaceDir), sourceSequence: 0, active: false, reset: false,
                  }
                  runs.set(record.runID, record)
                  record.active = true
                  reservedTerminals += 1
                  enqueue(envelope("run:start", record.sessionKey, record, receiptBuild))
                },
                lifecycle(event, receiptBuild) {
                  if (!event || event.stream !== "lifecycle" || !identifier(event.runId)) return
                  const record = runs.get(event.runId)
                  if (!record?.active || record.reset) return
                  if (event.sessionKey !== undefined && event.sessionKey !== record.sessionKey) return
                  if (event.sessionId !== undefined && event.sessionId !== record.sessionID) return
                  if (!Number.isSafeInteger(event.seq) || event.seq <= record.sourceSequence) return
                  record.sourceSequence = event.seq
                  const data = event.data
                  if (!data || typeof data !== "object") return
                  if (data.phase === "error") {
                    // Error may be an intermediate model/auth fallback. No timer can prove finality.
                    retire(record, "run:unobserved", receiptBuild)
                  } else if (data.phase === "end") {
                    if (data.status === "cancelled" && data.aborted === true) {
                      retire(record, "run:cancelled", receiptBuild)
                    } else if ((data.aborted === undefined || data.aborted === false)
                      && (data.replayInvalid === undefined || data.replayInvalid === false)
                      && data.status === undefined
                      && (data.livenessState === undefined || data.livenessState === "working")
                      && (data.stopReason === undefined || data.stopReason === "end_turn" || data.stopReason === "stop")) {
                      retire(record, "run:end", receiptBuild)
                    } else {
                      retire(record, "run:unobserved", receiptBuild)
                    }
                  }
                },
                reset(event) {
                  if (!event || event.type !== "command" || (event.action !== "new" && event.action !== "reset")
                    || !isConversationKey(event.sessionKey)) return
                  const context = event.context && typeof event.context === "object" ? event.context : {}
                  const candidateID = context.previousSessionEntry?.sessionId ?? context.sessionEntry?.sessionId ?? context.sessionId
                  const sessionID = identifier(candidateID) ? candidateID : undefined
                  gapSessions.delete(event.sessionKey)
                  retireChildren(event.sessionKey, true)
                  for (const record of runs.values()) {
                    if (record.sessionKey === event.sessionKey) {
                      if (record.active) reservedTerminals -= 1
                      record.active = false
                      record.reset = true
                    }
                  }
                  const body = envelope("command:" + event.action, event.sessionKey, { sessionID })
                  if (pending + reservedTerminals < 64) {
                    deferredResets.delete(event.sessionKey)
                    enqueue(body)
                  } else if (deferredResets.has(event.sessionKey) || deferredResets.size < MAX_RESETS) {
                    // Coalesce reset-only activity; source-time sequence is retained through deferral.
                    deferredResets.set(event.sessionKey, body)
                  } else {
                    // This session has no accepted active run: its reset needs no terminal reservation.
                    return
                  }
                  flushResets()
                },
              }
              return { retireStorage, ...Object.fromEntries(Object.entries(methods).map(([name, method]) =>
                [name, (...arguments_) => { if (storageCurrent()) return method(...arguments_) }])) }
            }

            // OpenClaw may evaluate the entry with Jiti and the hook with native import().
            // One process-local symbol keeps both loaders on the same queue and run registry.
            const stateKey = Symbol.for("dev-island.openclaw.observer.storage-v2:" + endpoint)
            const previous = globalThis[stateKey]
            if (previous && previous.loaded !== _storageLoadedKey) previous.observer.retireStorage()
            const shared = previous?.loaded === _storageLoadedKey ? previous : { loaded: _storageLoadedKey, observer: createObserver() }
            globalThis[stateKey] = shared
            export const observer = shared.observer

            """.utf8
        )
    }
}
