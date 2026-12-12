import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public protocol CatalogAPI: Sendable {
    func fetchCatalog() async throws -> Catalog
    func createProduct(name: String, category: String) async throws
    func hideProduct(id: String) async throws
    func restoreProduct(id: String) async throws
}

public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()
    public init() {}
    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await Self.session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw CatalogError.invalidResponse }
        return (data, response)
    }
}

public struct LiveCatalogAPI: CatalogAPI, ItemEditing {
    public static let productionURL = URL(string: "https://camiloymariana.co")!
    let baseURL: URL
    private let transport: any HTTPTransport
    public init(baseURL: URL = productionURL, transport: any HTTPTransport = URLSessionTransport()) {
        self.baseURL = baseURL; self.transport = transport
    }

    public func fetchCatalog() async throws -> Catalog {
        let (data, response) = try await execute(path: ["api", "catalog"], method: "GET")
        let mime = response.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        guard mime.contains("application/json") || mime.contains("+json") else { throw CatalogError.notJSON }
        return try JSONDecoder().decode(Catalog.self, from: data).validated()
    }
    public func fetchList() async throws -> SharedShoppingList {
        try await requestList(method: "GET")
    }
    public func saveList(_ list: SharedShoppingList) async throws -> SharedShoppingList {
        let updated = try await requestList(method: "PUT", body: JSONEncoder().encode(list))
        guard updated.revision > list.revision else { throw CatalogError.invalidResponse }
        return updated
    }
    func editItem(_ edit: ItemEdit) async throws -> SharedShoppingList {
        try await requestList(method: "PATCH", body: JSONEncoder().encode(edit))
    }
    private func requestList(method: String, body: Data? = nil) async throws -> SharedShoppingList {
        let (data, response) = try await execute(path: ["api", "list"], method: method, body: body)
        let mime = response.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        guard mime.contains("application/json") || mime.contains("+json") else { throw CatalogError.invalidResponse }
        return try JSONDecoder().decode(SharedShoppingList.self, from: data).validated()
    }
    public func createProduct(name: String, category: String) async throws {
        struct Payload: Encodable { let name: String; let category: String }
        let cleanName = name.trimmed
        guard (1...80).contains(cleanName.count) else { throw CatalogError.invalidName }
        guard !category.trimmed.isEmpty else { throw CatalogError.invalidCategory }
        let data = try JSONEncoder().encode(Payload(name: cleanName, category: category))
        _ = try await execute(path: ["api", "catalog", "products"], method: "POST", body: data)
    }
    public func hideProduct(id: String) async throws {
        _ = try await execute(path: ["api", "catalog", "products", id], method: "DELETE")
    }
    public func restoreProduct(id: String) async throws {
        _ = try await execute(path: ["api", "catalog", "products", id, "restore"], method: "POST")
    }
    private func execute(path: [String], method: String, body: Data? = nil) async throws -> (Data, HTTPURLResponse) {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        components.percentEncodedPath = "/" + path.map { $0.addingPercentEncoding(withAllowedCharacters: safe)! }.joined(separator: "/")
        components.query = nil; components.fragment = nil
        guard let url = components.url else { throw CatalogError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = method; request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        // Mutations are never automatically retried: the API has no idempotency contract.
        let result = try await transport.data(for: request)
        guard (200...299).contains(result.1.statusCode) else { throw CatalogError.http(result.1.statusCode) }
        if result.1.value(forHTTPHeaderField: "Content-Type")?.lowercased().contains("text/html") == true {
            throw CatalogError.notJSON
        }
        return result
    }
}

/// In-memory, isolated from the public API. Used by the demo scheme and SwiftUI previews.
public actor DemoCatalogAPI: CatalogAPI {
    private var catalog: Catalog
    private var hidden: [String: (Product, String)] = [:]
    public init(catalog: Catalog) { self.catalog = catalog }
    public func fetchCatalog() -> Catalog { catalog }
    public func createProduct(name: String, category: String) throws {
        guard (1...80).contains(name.trimmed.count) else { throw CatalogError.invalidName }
        guard let a = catalog.aisles.firstIndex(where: { $0.categories.contains(where: { $0.key == category }) }),
              let c = catalog.aisles[a].categories.firstIndex(where: { $0.key == category }) else {
            throw CatalogError.invalidCategory
        }
        catalog.aisles[a].categories[c].items.append(Product(id: UUID().uuidString, name: name.trimmed))
    }
    public func hideProduct(id: String) {
        for category in catalog.categories {
            if let product = category.items.first(where: { $0.id == id }) { hidden[id] = (product, category.key) }
        }
        catalog.remove(productID: id)
    }
    public func restoreProduct(id: String) {
        guard let (product, category) = hidden.removeValue(forKey: id) else { return }
        for a in catalog.aisles.indices {
            if let c = catalog.aisles[a].categories.firstIndex(where: { $0.key == category }) {
                catalog.aisles[a].categories[c].items.append(product)
            }
        }
    }
}
