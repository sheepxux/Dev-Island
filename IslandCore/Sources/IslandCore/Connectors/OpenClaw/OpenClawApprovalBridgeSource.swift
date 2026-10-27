import Foundation

/// Bounded native approval projection and exact resolution for the reviewed SDK.
/// The only mutation uses the manager exposed by the public, typed Gateway
/// handler context. No private import, prefix lookup, or general RPC proxy.
enum OpenClawApprovalBridgeSource {
    static let protocolFileName = "approvals-protocol.mjs"
    static let runtimeFileName = "approvals.mjs"
    static let method = "dev-island.approvals.resolve"

    static var protocolSource: Data {
        protocolSource(buildIdentifier: OpenClawHookPack.currentBuildIdentifier)
    }

    static func protocolSource(buildIdentifier: String) -> Data {
        Data(("export const pluginBuild = \"\(buildIdentifier)\"\n" + #"""
        // Dev Island managed local plugin: openclaw — approvals protocol v1
        import { createHash } from "node:crypto"

        export const LIMIT = Object.freeze({ frame: 262144, record: 65536, count: 64, command: 32768 })
        export const METHOD = "dev-island.approvals.resolve"
        export const VERSION = "2026.9.8"
        export const COMMIT = "fc23bc8"
        export const uuid = value => typeof value === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value)
        const fail = () => { throw new Error("unsupported-approval") }
        export const identifier = value => typeof value === "string" && value.length > 0 && value.trim() === value
          && Buffer.byteLength(value) <= 256 && !/[\u0000-\u001f\u007f]/.test(value)
        const text = (value, limit, required = false) => {
          if (value === undefined || value === null) { if (required) fail(); return undefined }
          if (typeof value !== "string" || Buffer.byteLength(value) > limit || value.includes("\0")
            || (required && !value.trim())) fail()
          return value
        }
        const plain = value => value !== null && typeof value === "object" && !Array.isArray(value)
          && [Object.prototype, null].includes(Object.getPrototypeOf(value))
        export function canonical(value) {
          let nodes = 0
          const visit = (item, depth) => {
            if (++nodes > 4096 || depth > 24) fail()
            if (item === null || typeof item === "boolean") return JSON.stringify(item)
            if (typeof item === "number") { if (!Number.isFinite(item)) fail(); return JSON.stringify(item) }
            if (typeof item === "string") { if (Buffer.byteLength(item) > LIMIT.record) fail(); return JSON.stringify(item) }
            if (Array.isArray(item)) {
              if (item.length > 1024) fail()
              return "[" + item.map(value => visit(value, depth + 1)).join(",") + "]"
            }
            if (!plain(item)) fail()
            const descriptors = Object.getOwnPropertyDescriptors(item)
            const keys = Object.keys(descriptors).sort()
            if (keys.length > 256) fail()
            return "{" + keys.map(key => {
              const field = descriptors[key]
              if (!field.enumerable || !Object.hasOwn(field, "value") || Buffer.byteLength(key) > 256) fail()
              // Gateway records contain optional undefined fields before JSON
              // transport. Match JSON's omission of these object properties.
              if (field.value === undefined) return undefined
              return JSON.stringify(key) + ":" + visit(field.value, depth + 1)
            }).filter(value => value !== undefined).join(",") + "}"
          }
          const result = visit(value, 0)
          if (Buffer.byteLength(result) > LIMIT.record) fail()
          return result
        }
        export function offeredChoices(request, kind) {
          const native = request.allowedDecisions
          let choices
          if (native === undefined) {
            // Reviewed plugin requests may omit choices. These are the native
            // 2026.9.8 defaults; the bridge never offers a persistent grant.
            if (kind !== "plugin") fail()
            choices = ["allow-once", "deny"]
          } else {
            if (!Array.isArray(native) || native.length === 0 || native.length > 3
              || new Set(native).size !== native.length
              || native.some(value => !["allow-once", "allow-always", "deny"].includes(value))) fail()
            choices = native.filter(value => value !== "allow-always")
          }
          if (!choices.length) fail()
          return choices
        }
        export function project(record, kind, instance) {
          if (!plain(record) || !plain(record.request) || !identifier(record.id) || !uuid(instance)
            || !["execution", "plugin"].includes(kind)
            || (kind === "plugin") !== record.id.startsWith("plugin:")
            || !Number.isSafeInteger(record.createdAtMs) || record.createdAtMs < 0
            || !Number.isSafeInteger(record.expiresAtMs) || record.expiresAtMs <= record.createdAtMs) fail()
          const request = record.request
          const native = { id: record.id, request, createdAtMs: record.createdAtMs, expiresAtMs: record.expiresAtMs }
          const revision = createHash("sha256").update(instance + "\n" + kind + "\n" + canonical(native)).digest("hex")
          const result = { kind, id: record.id, revision, createdAtMs: record.createdAtMs,
            expiresAtMs: record.expiresAtMs, choices: offeredChoices(request, kind) }
          if (request.sessionKey != null) {
            if (!identifier(request.sessionKey)) fail()
            result.sessionKey = request.sessionKey
          }
          const put = (key, value, limit, required) => {
            const checked = text(value, limit, required)
            if (checked !== undefined) result[key] = checked
          }
          if (kind === "execution") {
            put("command", request.command, LIMIT.command, true)
            put("host", request.host, 128)
            put("nodeID", request.nodeId, 256)
            put("cwd", request.cwd, 4096)
            put("warningText", request.warningText, 8192)
            if (request.host === "node" && !identifier(request.nodeId)) fail()
          } else {
            put("title", request.title, 1024, true)
            put("description", request.description, 8192, true)
            put("severity", request.severity, 32)
            put("toolName", request.toolName, 256)
          }
          return Object.freeze(result)
        }
        export function snapshot(execution, plugin, instance, now = Date.now()) {
          if (!Array.isArray(execution) || !Array.isArray(plugin) || execution.length + plugin.length > LIMIT.count) fail()
          const entries = execution.map(record => project(record, "execution", instance))
            .concat(plugin.map(record => project(record, "plugin", instance)))
          if (new Set(entries.map(entry => entry.kind + ":" + entry.id)).size !== entries.length) fail()
          const live = entries.filter(entry => entry.expiresAtMs > now)
          if (Buffer.byteLength(JSON.stringify({ type: "snapshot", instance, sequence: Number.MAX_SAFE_INTEGER, entries: live })) > LIMIT.frame) fail()
          return live
        }
        export function frame(value) {
          const body = Buffer.from(JSON.stringify(value))
          if (body.length < 2 || body.length > LIMIT.frame) fail()
          const header = Buffer.alloc(4); header.writeUInt32BE(body.length)
          return Buffer.concat([header, body])
        }
        export function visibleTo(client, record) {
          if (client?.invalidated || client?.authenticatedUserProfile || client?.authenticatedUserId) return false
          const scopes = client?.connect?.scopes ?? []
          if (scopes.includes("operator.admin") || (scopes.includes("operator.approvals") && client?.internal?.approvalRuntime === true)) return true
          const clean = value => typeof value === "string" && value.trim() ? value.trim() : null
          const reviewer = clean(client?.connect?.device?.id)
          const reviewers = Array.isArray(record.approvalReviewerDeviceIds) ? record.approvalReviewerDeviceIds.map(clean).filter(Boolean) : []
          if (scopes.includes("operator.approvals") && reviewer && reviewers.includes(reviewer)) return true
          const device = clean(record.requestedByDeviceId)
          if (device) return device === reviewer
          const connection = clean(record.requestedByConnId)
          if (connection) return connection === clean(client?.connId)
          if (clean(record.requestedByClientId) || reviewers.length) return false
          return true
        }
        // v2026.9.8 persists resolutions asynchronously. The public manager's
        // native-compatibility guard rechecks our exact binding at its commit
        // boundary; a Promise is never itself treated as a successful verdict.
        export async function resolveExact({ context, client, expected, instance, choice, assertCurrent = () => {} }) {
          const available = () => !client?.invalidated && !client?.authenticatedUserProfile && !client?.authenticatedUserId
            && client?.connect?.scopes?.includes("operator.approvals") && client?.internal?.approvalRuntime === true
          if (!expected || !["allow-once", "deny"].includes(choice) || !available()
            || typeof context?.getApprovalClientConnIds !== "function" || typeof context?.broadcastToConnIds !== "function") return "unavailable"
          const manager = expected.kind === "execution" ? context.execApprovalManager : context.pluginApprovalManager
          if (typeof manager?.getLocalSnapshot !== "function" || typeof manager?.resolve !== "function") return "unavailable"
          const record = manager.getLocalSnapshot(expected.id)
          if (!record || record.id !== expected.id || record.resolvedAtMs !== undefined || record.expiresAtMs <= Date.now()) return "handledElsewhere"
          let current
          try { current = project(record, expected.kind, instance) } catch { return "unavailable" }
          if (current.revision !== expected.revision || !current.choices.includes(choice)) return "changed"
          const guard = { family: "native-compatibility", assertCurrent() {
            assertCurrent()
            if (!available() || manager.getLocalSnapshot(expected.id) !== record || record.resolvedAtMs !== undefined
              || record.expiresAtMs <= Date.now() || project(record, expected.kind, instance).revision !== expected.revision) fail()
          } }
          const resolvedBy = "Dev Island"
          try {
            guard.assertCurrent()
            if (await manager.resolve(record.id, choice, resolvedBy, { guard }) !== true) return "handledElsewhere"
          } catch { return "unconfirmed" }
          const event = { id: record.id, decision: choice, resolvedBy, ts: Date.now(), request: record.request }
          const approvalKind = expected.kind === "execution" ? "exec" : "plugin"
          try {
            const recipients = context.getApprovalClientConnIds({ approvalKind, record, filter: other => visibleTo(other, record) })
            context.broadcastToConnIds(approvalKind + ".approval.resolved", event, recipients, { dropIfSlow: true })
            context.approvalEvents?.publishResolved(approvalKind, event)
          } catch { return "unconfirmed" } // The native mutation cannot be rolled back.
          // Same best-effort native follow-up as the public Gateway handlers.
          try { await context.approvalWebPushDelivery?.handleResolved(event) } catch {}
          return "confirmed"
        }
        """#).utf8)
    }
}
