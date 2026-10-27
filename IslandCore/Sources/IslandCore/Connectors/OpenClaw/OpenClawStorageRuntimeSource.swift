import Foundation

/// Source/binding fences only. Live Darwin volume ownership is independently
/// checked by the App before admitting activity or sending any decision.
enum OpenClawStorageRuntimeSource {
    static let source = #"""
    import * as _storageFS from "node:fs"
    import * as _storagePath from "node:path"
    import { fileURLToPath as _storageFileURL } from "node:url"
    import { createHash as _storageHash } from "node:crypto"
    import { homedir as _storageHome } from "node:os"
    const _storageNames = ["HOOK.md", "handler.js", "openclaw.plugin.json", "index.js", "observer.mjs", "approvals-protocol.mjs", "approvals.mjs"]
    const _storageRoot = _storagePath.dirname(_storageFileURL(import.meta.url))
    const _storageFail = () => { throw new Error("storage-unavailable") }
    const _storageDigest = bytes => _storageHash("sha256").update(bytes).digest("hex")
    const _storageIdentity = info => ({ device: String(info.dev), inode: String(info.ino) })
    const _storageSame = (info, expected) => expected && Number.isSafeInteger(expected.device) && Number.isSafeInteger(expected.inode)
      && String(info.dev) === String(expected.device) && String(info.ino) === String(expected.inode)
    const _storageVersion = info => [info.dev, info.ino, info.mode, info.uid, info.nlink, info.size, info.mtimeNs, info.ctimeNs].map(String).join(":")
    const _storageOwned = info => info.uid === BigInt(process.getuid()) && (info.mode & 0o022n) === 0n
    const _storageSystemAlias = name => {
      const link = _storageFS.lstatSync("/" + name, { bigint: true })
      if (!link.isSymbolicLink() || link.uid !== 0n || _storageFS.readlinkSync("/" + name) !== "private/" + name) _storageFail()
      const parent = _storageFS.lstatSync("/private", { bigint: true })
      const target = _storageFS.lstatSync("/private/" + name, { bigint: true })
      if (!parent.isDirectory() || parent.uid !== 0n || (parent.mode & 0o022n) !== 0n
        || !target.isDirectory() || target.uid !== 0n
        || (name === "tmp" ? (target.mode & 0o1000n) === 0n : (target.mode & 0o022n) !== 0n)) _storageFail()
    }
    const _storageLogical = value => {
      for (const name of ["var", "tmp"]) {
        const prefix = "/private/" + name
        if (value === prefix || value.startsWith(prefix + "/")) {
          _storageSystemAlias(name)
          return value.slice("/private".length)
        }
      }
      return value
    }
    const _storageDirectory = (directory, privateDirectory = true) => {
      let current = "/"
      const components = _storagePath.resolve(directory).split("/").filter(Boolean)
      for (let index = 0; index < components.length; index++) {
        current = _storagePath.join(current, components[index])
        const info = _storageFS.lstatSync(current, { bigint: true })
        if (info.isSymbolicLink() && index === 0 && ["var", "tmp"].includes(components[index])) {
          _storageSystemAlias(components[index]); continue
        }
        if (!info.isDirectory()) _storageFail()
      }
      const info = _storageFS.lstatSync(directory, { bigint: true })
      if (!info.isDirectory() || !_storageOwned(info) || (privateDirectory && (info.mode & 0o077n) !== 0n)) _storageFail()
      return info
    }
    const _storageFile = (file, limit = 524288) => {
      const descriptor = _storageFS.openSync(file, _storageFS.constants.O_RDONLY | _storageFS.constants.O_NOFOLLOW | _storageFS.constants.O_NONBLOCK)
      try {
        const before = _storageFS.fstatSync(descriptor, { bigint: true })
        if (!before.isFile() || !_storageOwned(before) || before.nlink !== 1n || before.size < 1n || before.size > BigInt(limit)) _storageFail()
        const bytes = Buffer.alloc(Number(before.size) + 1)
        const count = _storageFS.readSync(descriptor, bytes, 0, bytes.length, 0)
        const after = _storageFS.fstatSync(descriptor, { bigint: true })
        if (count !== Number(before.size) || _storageVersion(before) !== _storageVersion(after)) _storageFail()
        return { bytes: bytes.subarray(0, count), fingerprint: _storageVersion(after) + ":" + _storageDigest(bytes.subarray(0, count)) }
      } finally { _storageFS.closeSync(descriptor) }
    }
    // Reject duplicate JSON keys as well as malformed, deep or oversized records.
    const _storageJSON = bytes => {
      const text = new TextDecoder("utf-8", { fatal: true }).decode(bytes)
      let cursor = 0, nodes = 0
      const whitespace = () => { while (/\s/.test(text[cursor] || "x")) cursor++ }
      const string = () => {
        const start = cursor++
        while (cursor < text.length) {
          if (text[cursor] === "\\") { cursor += 2; continue }
          if (text[cursor++] === '"') return JSON.parse(text.slice(start, cursor))
        }
        _storageFail()
      }
      const value = depth => {
        whitespace(); if (++nodes > 8192 || depth > 32) _storageFail()
        if (text[cursor] === '"') return string()
        if (text[cursor] === "{") {
          cursor++; whitespace(); const result = Object.create(null)
          if (text[cursor] === "}") { cursor++; return result }
          while (cursor < text.length) {
            whitespace(); if (text[cursor] !== '"') _storageFail()
            const key = string(); if (Object.hasOwn(result, key)) _storageFail()
            whitespace(); if (text[cursor++] !== ":") _storageFail()
            result[key] = value(depth + 1); whitespace()
            const separator = text[cursor++]; if (separator === "}") return result
            if (separator !== ",") _storageFail()
          }
        } else if (text[cursor] === "[") {
          cursor++; whitespace(); const result = []
          if (text[cursor] === "]") { cursor++; return result }
          while (cursor < text.length) {
            result.push(value(depth + 1)); whitespace()
            const separator = text[cursor++]; if (separator === "]") return result
            if (separator !== ",") _storageFail()
          }
        } else {
          const start = cursor
          while (cursor < text.length && !/[\s,}\]]/.test(text[cursor])) cursor++
          if (cursor === start) _storageFail()
          return JSON.parse(text.slice(start, cursor))
        }
        _storageFail()
      }
      const result = value(0); whitespace(); if (cursor !== text.length) _storageFail()
      return result
    }
    const _storageCanonical = value => JSON.stringify(value, (_, child) => {
      if (!child || typeof child !== "object" || Array.isArray(child)) return child
      return Object.fromEntries(Object.keys(child).sort().map(key => [key, child[key]]))
    })
    const _storageCapture = () => {
      const profile = _storageFS.realpathSync.native(_storagePath.join(process.env.HOME || _storageHome(), ".openclaw"))
      const profilePath = _storageLogical(profile)
      const profileKey = _storageDigest(Buffer.from(profilePath)).slice(0, 24)
      const rootInfo = _storageDirectory(_storageRoot)
      const physicalRoot = _storageFS.realpathSync.native(_storageRoot)
      const localRoot = _storagePath.join(profile, "hooks", "dev-island")
      const directories = [_storageIdentity(rootInfo)]
      let generation = null, metadata = ""
      if (physicalRoot === localRoot) {
        directories.push(_storageIdentity(_storageDirectory(profile, false)), _storageIdentity(_storageDirectory(_storagePath.dirname(localRoot), false)))
      } else {
        const scanner = _storagePath.dirname(physicalRoot), base = _storagePath.dirname(scanner)
        const baseInfo = _storageDirectory(base), scannerInfo = _storageDirectory(scanner)
        const record = _storageFile(_storagePath.join(base, "location.json"), 65536)
        const control = _storageFile(_storagePath.join(base, "transaction.json"))
        const binding = _storageJSON(record.bytes), journal = _storageJSON(control.bytes)
        if (binding.schema !== 1 || binding.connector !== "openclaw" || binding.profileKey !== profileKey
          || binding.profile !== profilePath || binding.buildIdentifier !== pluginBuild
          || !_storageSame(rootInfo, binding.payload) || !_storageSame(baseInfo, binding.base) || !_storageSame(scannerInfo, binding.scanner)
          || _storagePath.basename(scanner) !== "hooks" || _storagePath.basename(physicalRoot) !== "dev-island"
          || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(binding.generation || "")
          || journal.schema !== 1 || journal.completed !== true || journal.removing !== false || journal.updating !== false
          || _storageCanonical(journal.binding) !== _storageCanonical(binding)) _storageFail()
        if (physicalRoot !== binding.paths?.nativePlugin || scanner !== binding.paths?.scannerParent) _storageFail()
        const internalScanner = _storagePath.join(profile, "hooks")
        const shell = _storagePath.join(internalScanner, "dev-island")
        const shellInfo = _storageDirectory(shell)
        const shellNames = _storageFS.readdirSync(shell)
        if (!_storageSame(shellInfo, journal.source) || shellNames.some(name => name !== "runtime")) _storageFail()
        if (shellNames.includes("runtime")) _storageDirectory(_storagePath.join(shell, "runtime"))
        directories.push(_storageIdentity(baseInfo), _storageIdentity(scannerInfo), _storageIdentity(shellInfo),
          _storageIdentity(_storageDirectory(profile, false)), _storageIdentity(_storageDirectory(internalScanner, false)))
        generation = binding.generation.toLowerCase(); metadata = record.fingerprint + ":" + control.fingerprint
      }
      const entries = _storageFS.readdirSync(physicalRoot)
      if (generation === null && entries.includes("runtime")) _storageDirectory(_storagePath.join(physicalRoot, "runtime"))
      const names = entries.filter(name => !(generation === null && name === "runtime")).sort()
      if (JSON.stringify(names) !== JSON.stringify([..._storageNames].sort())) _storageFail()
      const files = _storageNames.map(name => _storageFile(_storagePath.join(physicalRoot, name)).fingerprint)
      const identity = Object.freeze({ protocolVersion: 2, buildIdentifier: pluginBuild, profileKey, generation })
      return { identity, fingerprint: JSON.stringify([identity, physicalRoot, directories, metadata, files]) }
    }
    let _storageLoaded
    try { _storageLoaded = _storageCapture() } catch {}
    let _storageRetired = !_storageLoaded
    const _storageCheck = () => {
      if (_storageRetired) return false
      try {
        if (_storageCapture().fingerprint === _storageLoaded.fingerprint) return true
      } catch {}
      _storageRetired = true
      return false
    }
    const _storageLoadedIdentity = _storageLoaded?.identity
    const _storageLoadedKey = _storageLoaded?.fingerprint || "unavailable"
    export const loadedStorageKey = _storageLoaded?.fingerprint
    export const loadedStorage = _storageLoadedIdentity
    """#
}
