import Foundation

/// Dev Island's managed OpenClaw internal hook pack, pinned to OpenClaw
/// 2026.6.6 (`8c802aa`).
///
/// The Gateway discovers `~/.openclaw/hooks/<name>/HOOK.md` plus a handler
/// module and `import()`s the handler into its own Node process once, at
/// startup, when `hooks.internal.entries.<name>.enabled` is set. The handler
/// filters the Gateway's event before loopback transit: message content,
/// sender identity, provider metadata, the configuration object and
/// bootstrap files never enter the envelope. Delivery is fire-and-forget
/// with a one-second abort, so a stopped Dev Island cannot delay the awaited
/// `agent:bootstrap` and `command:*` turn paths.
enum OpenClawHookPack {
    static let schemaVersion = OpenClawEvent.currentSchemaVersion
    static let managedMarker = "Dev Island managed local plugin: openclaw"
    static let pinnedVersion = "2026.6.6"
    static let pinnedCommit = "8c802aa"
    /// Directory name under `~/.openclaw/hooks/` and the hook's config name.
    static let hookName = "dev-island"
    static let manifestFileName = "HOOK.md"
    static let handlerFileName = "handler.js"
    static let events = [
        "agent:bootstrap", "message:received", "message:sent",
        "command:new", "command:reset", "command:stop",
    ]
    /// The user-run restart that makes the Gateway load the pack. It
    /// preflights active work and drains before restarting; Dev Island never
    /// runs it because Gateway process lifetime belongs to the operator.
    static let gatewayRestartCommand = "openclaw gateway restart --safe"

    static func render(port: Int) -> ManagedHookPack {
        precondition((1...65_535).contains(port), "OpenClaw hook pack port is invalid")
        return ManagedHookPack(
            directoryName: hookName,
            files: [
                ManagedHookPack.File(name: manifestFileName, data: manifest(port: port)),
                ManagedHookPack.File(name: handlerFileName, data: handler(port: port)),
            ]
        )
    }

    /// Frontmatter manifest the Gateway reads for the hook's name, events
    /// and platform. The H1 carries the ownership marker.
    static func manifest(port: Int) -> Data {
        let eventList = events.map { "\"\($0)\"" }.joined(separator: ", ")
        return Data(
            """
            ---
            name: \(hookName)
            description: "Dev Island managed local hook: forwards categorical session lifecycle to a loopback listener"
            metadata:
              { "openclaw": { "emoji": "🏝", "events": [\(eventList)], "os": ["darwin"] } }
            ---
            # \(managedMarker)
            Managed by Dev Island; do not edit. Forwards only the session key, transcript id, agent id, workspace dir, channel id, event name and delivery outcome to http://127.0.0.1:\(port)/hooks/openclaw. No message content is sent.

            """.utf8
        )
    }

    /// Plain ESM handler using only Node built-ins and the global `fetch`.
    static func handler(port: Int) -> Data {
        Data(
            """
            // \(managedMarker) v1
            // OpenClaw \(pinnedVersion) (\(pinnedCommit)) internal hook handler. Managed by Dev Island; do not edit.
            import { open } from "node:fs/promises"
            import { constants } from "node:fs"
            import { homedir } from "node:os"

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

            // Conversations a person is having: agent:<id>:<conversation>. Cron,
            // hook, subagent and explicitly named heartbeat runs are dropped here so they
            // never leave the Gateway process.
            const isConversationKey = (key) => {
              if (typeof key !== "string" || key.length === 0 || Buffer.byteLength(key, "utf8") > \(LocalAgentEvent.maximumSessionIDBytes)) return false
              const lower = key.toLowerCase()
              const match = /^agent:[^:]+:(.+)$/.exec(lower)
              if (!match) return false
              const rest = match[1]
              if (rest.startsWith("cron:") || rest.startsWith("hook:") || rest.startsWith("subagent:")) return false
              return !lower.includes(":subagent:") && !lower.includes(":heartbeat")
            }

            const emit = async (event, sessionKey, fields) => {
              if (!isConversationKey(sessionKey)) return
              const requestHeaders = await headers()
              if (!requestHeaders) return
              const body = { schema_version: \(schemaVersion), event, session_key: sessionKey }
              const label = (name, value) => {
                if (typeof value === "string" && value.length > 0 && value.length <= 256) body[name] = value
              }
              label("session_id", fields.sessionId)
              label("agent_id", fields.agentId)
              label("channel_id", fields.channelId)
              if (typeof fields.cwd === "string" && fields.cwd.startsWith("/") && Buffer.byteLength(fields.cwd, "utf8") <= \(LocalAgentEvent.maximumCWDBytes)) body.cwd = fields.cwd
              if (typeof fields.success === "boolean") body.success = fields.success

              const controller = new AbortController()
              const timeout = setTimeout(() => controller.abort(), 1000)
              return fetch(endpoint, {
                method: "POST",
                redirect: "error",
                headers: requestHeaders,
                body: JSON.stringify(body),
                signal: controller.signal,
              }).finally(() => clearTimeout(timeout))
            }

            // Preserve source order within each session even when credential
            // reads or HTTP requests finish out of order. Bound retained work;
            // the Gateway's hook call itself never waits for the queue.
            const deliveries = new Map()
            let pendingDeliveries = 0
            const enqueue = (event, sessionKey, fields) => {
              if (!isConversationKey(sessionKey) || pendingDeliveries >= 64) return
              const previous = deliveries.get(sessionKey) || Promise.resolve()
              pendingDeliveries += 1
              const next = previous.then(() => emit(event, sessionKey, fields))
                .catch(() => {})
                .finally(() => {
                  pendingDeliveries -= 1
                  if (deliveries.get(sessionKey) === next) deliveries.delete(sessionKey)
                })
              deliveries.set(sessionKey, next)
            }

            const sessionIdOf = (entry) =>
              entry && typeof entry === "object" && typeof entry.sessionId === "string" ? entry.sessionId : undefined

            // Never awaited and never throwing: agent:bootstrap and command:* are
            // awaited on the turn path, and the reply array is never pushed to.
            export default async function handler(event) {
              try {
                if (!event || typeof event !== "object") return
                const context = event.context && typeof event.context === "object" ? event.context : {}
                const name = String(event.type) + ":" + String(event.action)
                switch (name) {
                  case "agent:bootstrap":
                    enqueue(name, event.sessionKey, { sessionId: context.sessionId, agentId: context.agentId, cwd: context.workspaceDir })
                    break
                  case "message:received":
                    enqueue(name, event.sessionKey, { channelId: context.channelId })
                    break
                  case "message:sent":
                    enqueue(name, event.sessionKey, { channelId: context.channelId, success: context.success })
                    break
                  case "command:new":
                  case "command:reset":
                    enqueue(name, event.sessionKey, { sessionId: sessionIdOf(context.sessionEntry), cwd: context.workspaceDir })
                    break
                  case "command:stop":
                    enqueue(name, event.sessionKey, { sessionId: typeof context.sessionId === "string" ? context.sessionId : sessionIdOf(context.sessionEntry) })
                    break
                }
              } catch {}
            }

            """.utf8
        )
    }
}
