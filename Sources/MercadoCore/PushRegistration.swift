import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The installation secret authorizes token rotation and removal only. Never
/// send the APNs token in the URL or share any credentials with the browser.
public struct PushRegistration: Sendable {
    private static let endpoint = LiveCatalogAPI.productionURL.appendingPathComponent("api/avisos/registro")
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 18
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    private static func hex(_ bytes: Data) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    public static func installationKey() -> String {
        hex(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }))
    }

    static func request(key: String, token: Data?) throws -> URLRequest {
        guard key.count == 64, key.allSatisfy({ "0123456789abcdef".contains($0) }) else {
            throw CatalogError.invalidResponse
        }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body = ["key": key]
        if let token {
            guard (16...128).contains(token.count) else { throw CatalogError.invalidResponse }
            body["token"] = hex(token)
            request.httpMethod = "POST"
        } else {
            request.httpMethod = "DELETE"
        }
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    public static func update(key: String, token: Data?) async throws {
        let request = try request(key: key, token: token)
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == endpoint, http.statusCode == 204 else {
            throw CatalogError.invalidResponse
        }
    }
}

/// Serialize writes so a slow registration cannot arrive after an opt-out.
@MainActor public final class RegistrationQueue {
    public typealias Send = @Sendable (String, Data?) async throws -> Void
    private let send: Send
    private var previous: Task<Bool, Never>?

    public init(send: @escaping Send = { try await PushRegistration.update(key: $0, token: $1) }) {
        self.send = send
    }

    public func update(key: String, token: Data?) async -> Bool {
        let task = Task { [previous, send] in
            _ = await previous?.value
            do { try await send(key, token); return true }
            catch { return false }
        }
        previous = task
        return await task.value
    }
}
