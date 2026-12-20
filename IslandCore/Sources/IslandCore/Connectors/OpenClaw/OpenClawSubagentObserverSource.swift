import Foundation

/// Reviewed public SDK metadata only. This fragment shares the observer's
/// bounded queue and exact user-run registry; it reads no tool parameters,
/// task text, labels, error strings, model data or channel destinations.
enum OpenClawSubagentObserverSource {
    static let runtime = #"""
    const children = new Map()
    const stagedChildren = new Map()
    const MAX_CHILDREN = 128
    const prepareChildStaging = (parentSessionKey) => {
      if ([...runs.values()].some(parent => parent.active && parent.sessionKey === parentSessionKey)) return
      const obsolete = [...stagedChildren].filter(([, child]) => child.parentSessionKey === parentSessionKey)
      if (!obsolete.length) return
      // With no active root left, pending joins cannot acquire a new caller.
      // Guard old run retries before releasing this staging capacity.
      for (const parent of runs.values()) {
        if (parent.sessionKey === parentSessionKey) parent.childJoinGap = true
      }
      for (const [id] of obsolete) stagedChildren.delete(id)
    }
    const isSubagentKey = (value) => identifier(value) && /^agent:[^:]+:subagent:[^:]+$/i.test(value)
    const childRecord = (runID, sessionKey, parentSessionKey, receiptBuild) => {
      if (!identifier(runID) || !isSubagentKey(sessionKey) || !isConversationKey(parentSessionKey)) return
      let record = children.get(runID) || stagedChildren.get(runID)
      if (record) {
        if (record.sessionKey !== sessionKey || record.parentSessionKey !== parentSessionKey) {
          record.invalid = true
          retire(record, "subagent:unobserved", receiptBuild)
          return
        }
        return record.invalid ? undefined : record
      }
      // Background-only spawns have no candidate user owner and consume no
      // staging budget. This is just staging; exact run proof is still needed.
      if (![...runs.values()].some(parent => parent.active && !parent.reset && parent.sessionKey === parentSessionKey)) return
      if (stagedChildren.size >= MAX_CHILDREN) {
        const [oldID, old] = stagedChildren.entries().next().value
        stagedChildren.delete(oldID)
        // Eviction may lose an early terminal. Do not admit further joins
        // from any known affected parent turn, including an inactive turn
        // that may retry, or manufacture Running later.
        for (const parent of runs.values()) {
          if (parent.sessionKey === old.parentSessionKey) parent.childJoinGap = true
        }
      }
      record = { runID, sessionKey, parentSessionKey, active: false, retired: false, spawned: false }
      stagedChildren.set(runID, record)
      return record
    }
    const joinChild = (record, receiptBuild) => {
      if (!record || record.invalid || record.active || record.retired || !record.spawned || !record.parentRunID) return
      const parent = runs.get(record.parentRunID)
      if (!parent?.active || parent.reset || parent.sessionKey !== record.parentSessionKey
        || parent.childJoinGap || globallyGapped || gapSessions.has(parent.sessionKey)) return
      // Each accepted child reserves its terminal slot, just like a root.
      if (pending + reservedTerminals + 2 > 64 || children.size >= MAX_CHILDREN) { record.retired = true; return }
      stagedChildren.delete(record.runID)
      children.set(record.runID, record)
      record.active = true
      reservedTerminals += 1
      enqueue(envelope("subagent:start", record.sessionKey, record, receiptBuild))
      if (record.terminal) {
        retire(record, record.terminal, receiptBuild)
        record.retired = true
      }
    }
    const childSpawned = (event, context, receiptBuild) => {
      if (!event || !context || context.runId !== event.runId || context.childSessionKey !== event.childSessionKey) return
      const record = childRecord(event.runId, event.childSessionKey, context.requesterSessionKey, receiptBuild)
      if (!record) return
      record.spawned = true
      joinChild(record, receiptBuild)
    }
    const childToolResult = (event, context, receiptBuild) => {
      if (!event || !context || event.toolName !== "sessions_spawn" || context.toolName !== "sessions_spawn"
        || !identifier(context.runId) || event.runId !== context.runId) return
      const parent = runs.get(context.runId)
      if (!parent?.active || parent.reset || parent.childJoinGap || parent.sessionKey !== context.sessionKey) return
      const result = event.result
      const details = result && typeof result === "object" ? result.details : undefined
      if (!details || typeof details !== "object" || details.status !== "accepted" || details.runId === context.runId) return
      const record = childRecord(details.runId, details.childSessionKey, context.sessionKey, receiptBuild)
      if (!record) return
      if (record.parentRunID && record.parentRunID !== context.runId) {
        record.invalid = true
        retire(record, "subagent:unobserved", receiptBuild)
        return
      }
      record.parentRunID = context.runId
      joinChild(record, receiptBuild)
    }
    const childEnded = (event, context, receiptBuild) => {
      if (!event || !context || event.targetKind !== "subagent" || !identifier(event.runId)
        || context.runId !== event.runId || context.childSessionKey !== event.targetSessionKey) return
      const record = childRecord(event.runId, event.targetSessionKey, context.requesterSessionKey, receiptBuild)
      if (!record || record.retired || record.terminal) return
      const outcome = event.outcome
      record.terminal = outcome === "ok" ? "subagent:end"
        : (outcome === "error" || outcome === "timeout") ? "subagent:failed" : "subagent:unobserved"
      if (record.active) {
        retire(record, record.terminal, receiptBuild)
        record.retired = true
      }
    }
    const retireChildren = (parentSessionKey, reset = false, parentRunID, receiptBuild) => {
      for (const records of [children, stagedChildren]) {
        for (const [id, record] of records) {
          if ((parentSessionKey === undefined || record.parentSessionKey === parentSessionKey)
            && (parentRunID === undefined || record.parentRunID === parentRunID)) {
            retire(record, "subagent:unobserved", receiptBuild)
            record.retired = true
            // The root's run IDs are reset tombstones. Old tool results can no
            // longer join, so a new conversation may reuse this bounded space.
            if (reset) records.delete(id)
          }
        }
      }
    }
    """#
}
