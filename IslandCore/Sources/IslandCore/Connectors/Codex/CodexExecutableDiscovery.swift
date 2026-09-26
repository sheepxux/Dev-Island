import Darwin
import Foundation
import Security

/// Only fixed layouts inside the official application are candidates. A
/// trusted enclosing application never substitutes for checking the CLI's
/// own signature, and no candidate may traverse a symbolic link.
enum CodexExecutableDiscovery {
    private static let applicationIdentifier = "com.openai.codex"
    private static let cliBundleIdentifier = "com.openai.codex.cli"
    private static let cliSigningIdentifier = "codex"
    private static let openAITeamIdentifier = "2DC432GLL2"

    static func verifiedExecutable() -> URL? {
        verifiedExecutable(applicationRoots: [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Applications", isDirectory: true),
        ])
    }

    /// Internal injection exercises discovery with inert filesystem fixtures;
    /// production always uses the fixed roots and real signature verification.
    static func verifiedExecutable(
        applicationRoots: [URL],
        signatureVerifier: (URL, String) -> Bool = hasExpectedSignature
    ) -> URL? {
        for root in applicationRoots where root.isFileURL {
            for name in ["ChatGPT.app", "Codex.app"] {
                let application = root.appendingPathComponent(name, isDirectory: true)
                guard bundleMetadata(at: application)?["CFBundleIdentifier"] as? String
                        == applicationIdentifier else { continue }

                let legacy = application.appendingPathComponent("Contents/Resources/codex")
                let cliBundle = application.appendingPathComponent(
                    "Contents/Resources/codex-cli/CodexCLI.app", isDirectory: true
                )
                let nested = cliBundle.appendingPathComponent("Contents/MacOS/codex")
                let hasLegacy = isRegularExecutable(legacy)
                let hasNested = isRegularExecutable(nested)
                guard hasLegacy || hasNested,
                      signatureVerifier(application, applicationIdentifier) else { continue }

                if hasLegacy, signatureVerifier(legacy, cliSigningIdentifier) {
                    return legacy
                }
                if hasNested,
                   let metadata = bundleMetadata(at: cliBundle),
                   metadata["CFBundleIdentifier"] as? String == cliBundleIdentifier,
                   metadata["CFBundleExecutable"] as? String == "codex",
                   signatureVerifier(cliBundle, cliSigningIdentifier),
                   signatureVerifier(nested, cliSigningIdentifier) {
                    return nested
                }
            }
        }
        return nil
    }

    private static func bundleMetadata(at bundle: URL) -> [String: Any]? {
        let info = bundle.appendingPathComponent("Contents/Info.plist")
        guard hasNoSymbolicLinks(info), fileType(at: info) == S_IFREG,
              let data = try? Data(contentsOf: info),
              let metadata = try? PropertyListSerialization.propertyList(
                  from: data, options: [], format: nil
              ) as? [String: Any] else { return nil }
        return metadata
    }

    private static func isRegularExecutable(_ executable: URL) -> Bool {
        hasNoSymbolicLinks(executable)
            && fileType(at: executable) == S_IFREG
            && FileManager.default.isExecutableFile(atPath: executable.path)
    }

    private static func hasNoSymbolicLinks(_ url: URL) -> Bool {
        guard url.isFileURL, url.path.hasPrefix("/") else { return false }
        var componentURL = URL(fileURLWithPath: "/", isDirectory: true)
        for component in url.pathComponents.dropFirst() {
            componentURL.appendPathComponent(component)
            guard let type = fileType(at: componentURL), type != S_IFLNK else { return false }
        }
        return true
    }

    private static func fileType(at url: URL) -> mode_t? {
        var attributes = stat()
        let result = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return Int32(-1) }
            return lstat(path, &attributes)
        }
        return result == 0 ? attributes.st_mode & S_IFMT : nil
    }

    private static func hasExpectedSignature(_ url: URL, identifier: String) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
              let code else { return false }

        let requirementText = #"anchor apple generic and identifier "\#(identifier)" and certificate leaf[subject.OU] = "\#(openAITeamIdentifier)""#
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(
            requirementText as CFString, [], &requirement
        ) == errSecSuccess,
        let requirement else { return false }

        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }
}
