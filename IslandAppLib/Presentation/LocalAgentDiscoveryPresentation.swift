import AppKit
import Foundation
import IslandCore

/// Discovery is only a display hint. It neither grants configuration access
/// nor supplies an executable to any mutation or vendor command.
enum LocalAgentDiscovery {
    @MainActor
    static func applicationSources(
        from descriptors: [LocalAgentDescriptor],
        isApplicationInstalled: @MainActor (String) -> Bool = { bundleIdentifier in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else { return false }
            return FileManager.default.fileExists(atPath: url.path)
        }
    ) -> Set<String> {
        Set(descriptors.filter { descriptor in
            // Claude Desktop can supply Code without a separate CLI install.
            // This discovery hint does not change the captured terminal jump target.
            let additionalApps = descriptor.source == "claude-code" ? ["com.anthropic.claudefordesktop"] : []
            return (descriptor.appCandidates + additionalApps).contains { isApplicationInstalled($0) }
        }.map(\.source))
    }

    /// Bounded file metadata checks, run off the main actor. No shell, version
    /// subprocess, config contents, directory scan or PATH search is involved.
    static func sources(
        from descriptors: [LocalAgentDescriptor],
        applicationSources: Set<String>,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        isExecutable: (String) -> Bool = { path in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
                && !isDirectory.boolValue && FileManager.default.isExecutableFile(atPath: path)
        }
    ) -> Set<String> {
        Set(descriptors.filter { descriptor in
            applicationSources.contains(descriptor.source)
                || executableCandidates(for: descriptor.source, homeDirectory: homeDirectory)
                    .contains(where: { isExecutable($0.path) })
        }.map(\.source))
    }

    private static func executableCandidates(for source: String, homeDirectory: URL) -> [URL] {
        let command: String
        switch source {
        case "claude-code": command = "claude"
        case "codex": command = "codex"
        case "cursor": command = "cursor-agent"
        case "gemini-cli": command = "gemini"
        case "qwen-code": command = "qwen"
        case "copilot-cli": command = "copilot"
        case "kimi-code": command = "kimi"
        case "opencode": command = "opencode"
        case "hermes": command = "hermes"
        case "openclaw": command = "openclaw"
        default: return []
        }
        var candidates = [
            homeDirectory.appendingPathComponent(".local/bin/" + command),
            homeDirectory.appendingPathComponent(".local/npm/bin/" + command),
            homeDirectory.appendingPathComponent(".npm-global/bin/" + command),
            URL(fileURLWithPath: "/opt/homebrew/bin/" + command),
            URL(fileURLWithPath: "/usr/local/bin/" + command)
        ]
        if source == "claude-code" {
            candidates.append(homeDirectory.appendingPathComponent(".claude/local/claude"))
        } else if source == "hermes" {
            candidates.append(homeDirectory.appendingPathComponent(".hermes/hermes-agent/venv/bin/hermes"))
        }
        return candidates
    }
}
