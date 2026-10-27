import Foundation

/// Only a requested handoff: installation and an accepted URL do not prove
/// that Hermes loaded the plugin or displayed the requested conversation.
enum HermesDesktopNavigationPolicy {
    static func deepLink(sessionID: String,
                         homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) async -> URL? {
        let config = homeDirectory.appendingPathComponent(".hermes/config.yaml")
        let probe = HermesDesktopRuntimeProbe(homeDirectory: homeDirectory)
        guard validIdentifier(sessionID), !Task.isCancelled,
              HermesDesktopNavigationInstaller.isInstalled(configURL: config),
              let before = probe.approvalRuntime(),
              HermesNativeApprovalCompatibility.supports(before.backend, home: homeDirectory) else { return nil }
        guard let metadata = await HermesDesktopNavigationTransport.metadata(sessionID: sessionID, backend: before.backend),
              !Task.isCancelled, let after = probe.approvalRuntime(),
              after.backend == before.backend, after.observerFingerprint == before.observerFingerprint,
              HermesNativeApprovalCompatibility.supports(after.backend, home: homeDirectory),
              HermesDesktopNavigationInstaller.isInstalled(configURL: config) else { return nil }
        return link(sessionID: sessionID, metadata: metadata)
    }

    static func validIdentifier(_ value: String) -> Bool {
        (1...256).contains(value.utf8.count) && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                || [45, 46, 58, 95].contains($0)
        }
    }

    static func link(sessionID: String, metadata: Data, now: Date = Date(), attempt: UUID = UUID()) -> URL? {
        struct Lineage: Decodable {
            let requested_session_id: String
            let session_id: String
            let path: [String]
            let changed: Bool
        }
        guard validIdentifier(sessionID), metadata.count <= HermesDesktopNavigationTransport.maximumBytes,
              let row = try? JSONDecoder().decode(Lineage.self, from: metadata),
              row.requested_session_id == sessionID, row.path.first == sessionID,
              row.path.last == row.session_id, (1...256).contains(row.path.count),
              row.path.allSatisfy(validIdentifier), Set(row.path).count == row.path.count,
              row.changed == (row.session_id != sessionID), now.timeIntervalSince1970.isFinite,
              (0...253_402_300_000).contains(now.timeIntervalSince1970) else { return nil }
        var link = URLComponents()
        link.scheme = "hermes"
        link.host = "open"
        link.path = HermesDesktopNavigationPlugin.route
        link.queryItems = [.init(name: "session", value: sessionID),
                          .init(name: "expires", value: String(Int64((now.timeIntervalSince1970 + 15) * 1000))),
                          .init(name: "attempt", value: attempt.uuidString.lowercased())]
        return link.url
    }
}

/// Reads only a conversation's lineage IDs from the verified default backend.
/// No message endpoint, session list, ownership RPC, retries or persistent token.
enum HermesDesktopNavigationTransport {
    static let maximumBytes = 262_144

    static func metadata(sessionID: String, backend: HermesDesktopRuntimeProbe.Backend) async -> Data? {
        guard HermesDesktopNavigationPolicy.validIdentifier(sessionID), (1...65_535).contains(backend.port) else { return nil }
        let session = URLSession(configuration: HermesDesktopRuntimeTransport.configuration(),
            delegate: HermesDesktopRuntimeTransport.NoRedirects(), delegateQueue: nil)
        let lifetime = HermesDesktopRuntimeTransport.Lifetime(session: session)
        let deadline = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            lifetime.cancel()
        }
        defer { deadline.cancel(); lifetime.cancel() }
        return try? await withTaskCancellationHandler {
            let root = URL(string: "http://127.0.0.1:\(backend.port)/")!
            let html = try await read(URLRequest(url: root), session: session)
            guard let token = HermesDesktopRuntimeTransport.token(from: html) else {
                throw URLError(.badServerResponse)
            }
            try Task.checkCancellation()
            var target = URLComponents(url: root, resolvingAgainstBaseURL: false)!
            target.path = "/api/sessions/" + sessionID + "/latest-descendant"
            target.queryItems = [.init(name: "profile", value: "default")]
            var request = URLRequest(url: target.url!)
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            return try await read(request, session: session)
        } onCancel: { lifetime.cancel() }
    }

    private static func read(_ request: URLRequest, session: URLSession) async throws -> Data {
        try Task.checkCancellation()
        let (stream, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == request.url,
              http.expectedContentLength <= maximumBytes else { throw URLError(.badServerResponse) }
        var result = Data()
        for try await byte in stream {
            guard result.count < maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
            result.append(byte)
        }
        try Task.checkCancellation()
        return result
    }
}
