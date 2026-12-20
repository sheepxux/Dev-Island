// Dev Island managed local plugin: openclaw v2
// OpenClaw 2026.6.6 (8c802aa). Managed by Dev Island; do not edit.
import { open } from "node:fs/promises"
import { constants } from "node:fs"
import { homedir } from "node:os"
import { randomUUID } from "node:crypto"

const endpoint = "http://127.0.0.1:7824/hooks/openclaw"
const authorizationPath = (() => {
  try {
    const home = process.env.HOME || homedir()
    return typeof home === "string" && home.length > 0
      ? home + "/Library/Application Support/island-app/local-hook-authorization.header"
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
    if (!info.isFile() || info.size < 1 || info.size > 128) return undefined
    const buffer = Buffer.alloc(129)
    const { bytesRead } = await file.read(buffer, 0, buffer.length, 0)
    if (bytesRead < 1 || bytesRead > 128) return undefined
    let text = buffer.subarray(0, bytesRead).toString("utf8")
    if (text.endsWith("\n")) text = text.slice(0, -1)
    if (text.includes("\n") || text.includes("\r")) return undefined
    const prefix = "X-Dev-Island-Authorization: v1."
    if (!text.startsWith(prefix)) return undefined
    const value = text.slice("X-Dev-Island-Authorization: ".length)
    if (value.length !== 67) return undefined
    const suffix = value.slice("v1.".length)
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
    "X-Dev-Island-Hook": "v1",
    "X-Dev-Island-Authorization": credential,
  }
}

const identifier = (value) => typeof value === "string" && value.length > 0
  && value.trim() === value && Buffer.byteLength(value, "utf8") <= 256
  && !/[\u0000-\u001f\u007f]/.test(value)
const isConversationKey = (key) => {
  if (!identifier(key) || Buffer.byteLength(key, "utf8") > 256) return false
  const lower = key.toLowerCase()
  const match = /^agent:[^:]+:(.+)$/.exec(lower)
  if (!match) return false
  const rest = match[1]
  if (rest.startsWith("cron:") || rest.startsWith("hook:") || rest.startsWith("subagent:")) return false
  return !lower.includes(":subagent:") && !lower.includes(":heartbeat")
}
const workspace = (value) => typeof value === "string" && value.startsWith("/")
  && Buffer.byteLength(value, "utf8") <= 4096 ? value : undefined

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

  const send = async (body) => {
    const requestHeaders = await headers()
    if (!requestHeaders) return
    const controller = new AbortController()
    const timeout = setTimeout(() => controller.abort(), 1000)
    return fetch(endpoint, {
      method: "POST", redirect: "error", headers: requestHeaders,
      body: JSON.stringify(body), signal: controller.signal,
    }).finally(() => clearTimeout(timeout))
  }
  const envelope = (event, sessionKey, fields = {}) => {
    const body = {
      schema_version: 2, event, session_key: sessionKey,
      observer_id: observerID, event_sequence: ++sequence,
    }
    if (identifier(fields.runID)) body.run_id = fields.runID
    if (identifier(fields.sessionID)) body.session_id = fields.sessionID
    if (fields.cwd) body.cwd = fields.cwd
    return body
  }
  const enqueue = (body) => {
    // Copy only primitives before any await; vendor objects never enter the queue.
    const sessionKey = body.session_key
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
    for (const [key, body] of deferredResets) {
      if (pending + reservedTerminals >= 64) break
      deferredResets.delete(key)
      enqueue(body)
    }
  }
  const retire = (record, event) => {
    if (!record.active) return
    record.active = false
    reservedTerminals -= 1
    // Every accepted start reserves this queue slot, even when delivery is stalled.
    enqueue(envelope(event, record.sessionKey, record))
  }
  const makeRoom = () => {
    if (runs.size < MAX_RUNS) return true
    for (const [id, record] of runs) {
      if (!record.active && !record.reset) {
        runs.delete(id)
        return true
      }
    }
    // Never evict an active run or reset tombstone to accept new activity.
    return false
  }
  const markCoverageGap = (sessionKey) => {
    if (!gapSessions.has(sessionKey) && gapSessions.size >= MAX_GAPS) globallyGapped = true
    else gapSessions.add(sessionKey)
    // Losing a concurrent run means the remaining runs cannot prove session completion.
    for (const record of runs.values()) {
      if (globallyGapped || record.sessionKey === sessionKey) retire(record, "run:unobserved")
    }
  }
  return {
    start(context) {
      if (!context || typeof context !== "object" || !identifier(context.runId)) return
      const existing = runs.get(context.runId)
      if (existing?.reset) return
      if (context.trigger !== "user" || !isConversationKey(context.sessionKey)) {
        if (existing) retire(existing, "run:unobserved")
        return
      }
      const sessionID = identifier(context.sessionId) ? context.sessionId : undefined
      if (existing && (existing.sessionKey !== context.sessionKey || existing.sessionID !== sessionID)) return
      if (existing?.active) return
      if (globallyGapped || gapSessions.has(context.sessionKey)) return
      if (deferredResets.has(context.sessionKey) || pending + reservedTerminals + 2 > 64
        || (!existing && !makeRoom())) {
        markCoverageGap(context.sessionKey)
        return
      }
      const record = existing || {
        runID: context.runId, sessionKey: context.sessionKey, sessionID,
        cwd: workspace(context.workspaceDir), sourceSequence: 0, active: false, reset: false,
      }
      runs.set(record.runID, record)
      record.active = true
      reservedTerminals += 1
      enqueue(envelope("run:start", record.sessionKey, record))
    },
    lifecycle(event) {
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
        retire(record, "run:unobserved")
      } else if (data.phase === "end") {
        if (data.status === "cancelled" && data.aborted === true) {
          retire(record, "run:cancelled")
        } else if ((data.aborted === undefined || data.aborted === false)
          && (data.replayInvalid === undefined || data.replayInvalid === false)
          && data.status === undefined
          && (data.livenessState === undefined || data.livenessState === "working")
          && (data.stopReason === undefined || data.stopReason === "end_turn" || data.stopReason === "stop")) {
          retire(record, "run:end")
        } else {
          retire(record, "run:unobserved")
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
}

// OpenClaw may evaluate the entry with Jiti and the hook with native import().
// One process-local symbol keeps both loaders on the same queue and run registry.
const stateKey = Symbol.for("dev-island.openclaw.observer.v2:" + endpoint)
export const observer = globalThis[stateKey] || (globalThis[stateKey] = createObserver())
