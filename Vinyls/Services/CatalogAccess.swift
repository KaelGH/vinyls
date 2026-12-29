import CryptoKit
import DeviceCheck
import Foundation

/// Tokens of the catalogue server, which only answers the genuine app. App Attest proves it, with a key
/// of the Secure Enclave: no password ships in the app.
actor CatalogAccess {
    private struct Key: Codable {
        let id: String
        /// Given by the server once it has checked the key.
        var pass: String?
    }

    private struct Challenge: Decodable {
        let challenge: String
        var hash: Data { Data(SHA256.hash(data: Data(challenge.utf8))) }
    }

    private struct Grant: Decodable {
        let token: String
        let pass: String?
    }

    private struct Refused: Error {}

    private let baseURL: URL
    private let session: URLSession
    private let service = DCAppAttestService.shared
    private var renewal: Task<String, Error>?

    init(baseURL: URL, session: URLSession) {
        self.baseURL = baseURL
        self.session = session
    }

    /// Searches that need one at the same time share it, and a cancelled search doesn't interrupt it.
    func newToken() async throws -> String {
        if let renewal { return try await renewal.value }
        let task = Task { try await requestToken() }
        renewal = task
        defer { renewal = nil }
        return try await task.value
    }

    private func requestToken() async throws -> String {
        guard service.isSupported else { throw Refused() }
        if let key, let pass = key.pass {
            do {
                return try await renew(key.id, pass: pass)
            } catch is Refused {
                self.key = nil
            } catch is DCError {
                self.key = nil
            }
        }
        return try await attest()
    }

    private func renew(_ id: String, pass: String) async throws -> String {
        let challenge: Challenge = try await send("challenge")
        let assertion = try await service.generateAssertion(id, clientDataHash: challenge.hash)
        let grant: Grant = try await send("token", [
            "challenge": challenge.challenge, "pass": pass, "assertion": assertion.base64EncodedString(),
        ])
        return grant.token
    }

    private func attest() async throws -> String {
        let challenge: Challenge = try await send("challenge")
        let id = if let key { key.id } else { try await service.generateKey() }
        key = Key(id: id)
        do {
            let attestation = try await service.attestKey(id, clientDataHash: challenge.hash)
            let grant: Grant = try await send("attest", [
                "challenge": challenge.challenge, "key": id, "attestation": attestation.base64EncodedString(),
            ])
            key?.pass = grant.pass
            return grant.token
        } catch {
            // Apple asks to try again with the same key only when its own server is down.
            if (error as? DCError)?.code != .serverUnavailable { key = nil }
            throw error
        }
    }

    private func send<Answer: Decodable>(_ path: String, _ body: [String: String]? = nil) async throws -> Answer {
        var request = URLRequest(url: baseURL.appending(path: path))
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return try JSONDecoder().decode(Answer.self, from: data)
        case 403: throw Refused()
        default: throw URLError(.badServerResponse)
        }
    }

    /// Not a secret: the pass is worthless without the key, which stays in the Secure Enclave.
    /// Both go with the app when it is deleted.
    private var key: Key? {
        get { UserDefaults.standard.data(forKey: "catalog.key").flatMap { try? JSONDecoder().decode(Key.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "catalog.key") }
    }
}
