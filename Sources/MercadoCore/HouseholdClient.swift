import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// This client has no fallback to the public market and no access to browser cookies.
public actor HouseholdClient: HouseholdAPI {
    private let endpoint: URL?
    private let session: URLSession
    private var token: String?
    private var lastRead: PurchaseSnapshot?

    public static func allowed(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/" else { return false }
        #if DEBUG
        if url.scheme == "http" && ["localhost","127.0.0.1"].contains(host) { return true }
        #endif
        // Only the exact dedicated Worker may be selected in the signed app.
        // No arbitrary workers.dev host, preview URL, port or alias.
        if url.absoluteString == "https://camiloymariana-hogar.jacmusic.workers.dev" { return true }
        let domain = host.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return url.scheme == "https" && domain != "camiloymariana.co" && domain != "www.camiloymariana.co"
            && domain != "workers.dev" && !domain.hasSuffix(".workers.dev")
            && domain != "chatgpt.site" && !domain.hasSuffix(".chatgpt.site")
    }

    public init(origin: URL?, token: String? = nil) {
        self.endpoint = origin.flatMap { Self.allowed($0) ? $0.appendingPathComponent("v1/household") : nil }
        self.token = token
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 18
        session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }

    public func pair(with credential: String, persist: @Sendable () async throws -> Void = {}) async throws {
        let initial = try await send(nil, credential: credential)
        try await persist()
        token = credential
        lastRead = initial
    }

    public func fetchPurchases() async throws -> PurchaseSnapshot { try await send(nil) }

    public func waitForHousehold(after revision: Int) async throws -> PurchaseSnapshot {
        try await send(nil, waitingAfter: revision)
    }

    private struct Command: Encodable {
        let kind: String
        let revision: Int
        var draft: PurchaseDraft?
        var references: [ProductReference]?
        var discardID, eventID, purchaseID: UUID?
        var productID: String?
        var purchase: CompletedPurchase?
    }

    public func savePurchases(_ next: PurchaseLedger, replacing base: PurchaseSnapshot) async throws -> PurchaseSnapshot {
        let old = Set(base.ledger.history.map(\.id))
        let added = next.history.filter { !old.contains($0.id) }
        guard added.count <= 1 else { throw CatalogError.invalidResponse }
        if let purchase = added.first {
            guard next.draft == nil, base.ledger.draft?.id == purchase.id else { throw CatalogError.invalidResponse }
            return try await send(Command(kind: "finish", revision: base.revision, purchase: purchase))
        }
        return try await send(Command(kind: "cart", revision: base.revision, draft: next.draft,
            references: next.references, discardID: next.draft == nil ? base.ledger.draft?.id : nil))
    }

    public func reportEmpty(_ report: DepletionReport, revision: Int) async throws -> PurchaseSnapshot {
        try await send(Command(kind: "empty", revision: revision, eventID: report.id,
                               purchaseID: report.purchaseID, productID: report.productID))
    }
    public func undoEmpty(id: UUID, revision: Int) async throws -> PurchaseSnapshot {
        try await send(Command(kind: "undo", revision: revision, eventID: id))
    }

    private func send(_ command: Command?, credential candidate: String? = nil,
                      waitingAfter: Int? = nil) async throws -> PurchaseSnapshot {
        guard let endpoint, let credential = candidate ?? token,
              credential.utf8.count == 43, credential.range(of: "^[A-Za-z0-9_-]{43}$",options:.regularExpression) != nil
        else { throw CatalogError.http(401) }
        var req = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
        req.setValue("Bearer " + credential, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        // Never reuse a snapshot while pairing, even when two homes have
        // the same revision. Only an authenticated GET can return 304.
        let previous = command == nil && candidate == nil ? lastRead : nil
        if let previous {
            req.setValue("\"\(previous.revision)\"", forHTTPHeaderField: "If-None-Match")
            if waitingAfter == previous.revision {
                req.setValue("wait=8", forHTTPHeaderField: "Prefer")
            }
        }
        if let command {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            req.httpBody = try encoder.encode(command)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, http.url == endpoint else { throw CatalogError.invalidResponse }
        guard candidate != nil || credential == token else { throw CatalogError.invalidResponse }
        if http.statusCode == 304, let previous { return previous }
        if candidate == nil && (http.statusCode == 401 || http.statusCode == 403) { lastRead = nil }
        guard http.statusCode == 200 else { throw CatalogError.http(http.statusCode) }
        guard http.mimeType == "application/json" else { throw CatalogError.notJSON }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let snapshot = try decoder.decode(PurchaseSnapshot.self, from: data)
        guard let inventory = snapshot.inventory, snapshot.revision >= 0,
              snapshot.revision > (command?.revision ?? -1) else { throw CatalogError.invalidResponse }
        try snapshot.ledger.validate()
        try inventory.validate(history: snapshot.ledger.history)
        if candidate == nil, snapshot.revision >= (lastRead?.revision ?? 0) { lastRead = snapshot }
        return snapshot
    }
}
