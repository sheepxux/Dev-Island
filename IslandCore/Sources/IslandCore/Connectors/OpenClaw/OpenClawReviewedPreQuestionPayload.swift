import CryptoKit
import Foundation

/// Exact default-port 3.2.0 pack emitted before the reviewed 2026.9.8 upgrade.
/// Hashes only: permits the existing external installation to update in place.
enum OpenClawReviewedPreQuestionPayload {
    private static let files: [String: (bytes: Int, digest: String)] = [
        "HOOK.md": (574, "8e99a5b42fe54a8f69fbbaeab9dccd4a533807d70149b57eb5c2dc4641f73317"),
        "handler.js": (332, "8fb03c3140990d2036569a9a68cadc5be44d9620eafae1efcd82613ca202772c"),
        "openclaw.plugin.json": (334, "02b3523e17e0916f59577df6a4ed23337cbc01b0fe7d9776c9252dc2a0fe8088"),
        "index.js": (2097, "be6511810b92edcb375683da32df192f46274d0503189e5b6a2b43edf033d250"),
        "observer.mjs": (27994, "a95f416dca10f665e8c75947c8f108bedc0ce7e871ef3ac8c49ef4caf32cd33c"),
        "approvals-protocol.mjs": (8551, "62af4aa30aea5c7877a385e13ea0749100f56dc37712383746c89a9ed831f31e"),
        "approvals.mjs": (33462, "14251293dceb221bd3e9dbe64a3b500f036e96a750595d27910af578913375d8"),
    ]

    static func matches(_ candidate: [String: Data]) -> Bool {
        guard Set(candidate.keys) == Set(files.keys) else { return false }
        return files.allSatisfy { name, expected in
            guard let data = candidate[name], data.count == expected.bytes else { return false }
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == expected.digest
        }
    }
}
