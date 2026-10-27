import CryptoKit
import Foundation

/// Exact default-port 3.0.0 output reconstructed from the archived reviewed
/// renderer (SHA256 3b75340e5314bcb1efef198668120ba8b2622b42c32e604c016d719cba4b235a)
/// and its matching approval fragments. Accepted only as a local migration
/// source; migration archives it and installs the current guarded renderer.
enum OpenClawReviewedLocalStoragePayload {
    private static let files: [String: (bytes: Int, digest: String)] = [
        "HOOK.md": (485, "3f3b25021a2d44d0bcb1e6d0016815c57cd17244f837672d36c5f89a4c848df3"),
        "approvals-protocol.mjs": (8457, "ad1ff252035cd420430815baa0cecd746f2d8d249227a5191e46d564895dd89e"),
        "approvals.mjs": (21978, "e7dc627247e6b8fbcd66e911e5e9f23a1ce516f8d11ef038c84f26d3746f25dc"),
        "handler.js": (249, "15e32ac6b08102cabc3b5273379fe68a01eebc836a9ce14d9444db87f251952c"),
        "index.js": (1194, "a9f51225fbc9ff58b205199cd76784056f38508628b4437642997737edb4f15d"),
        "observer.mjs": (9937, "4ac5230d42bda2965ab15a9ca69ec748a44b2f023db8c460a8eb381660939e5e"),
        "openclaw.plugin.json": (261, "8c16c44026f2c0d6e94910603f2701d8ebeb8e2fb4da44b61122339cab74219f"),
    ]

    static func matches(_ candidate: [String: Data]) -> Bool {
        guard Set(candidate.keys) == Set(files.keys) else { return false }
        return files.allSatisfy { name, expected in
            guard let data = candidate[name], data.count == expected.bytes else { return false }
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == expected.digest
        }
    }
}
