import XCTest
@testable import MercadoCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One shared in-memory API, two independently constructed HTTP clients.
/// Exercises the production serializer, routes, store, and refresh behavior.
private actor SharedMockServer: HTTPTransport {
    var catalog: Catalog
    var hidden: [String: (Product, String, Int)] = [:]
    var nextID = 1
    init() throws { catalog = try Catalog.demo() }
    func data(for request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let path = request.url!.path, method = request.httpMethod!
        var status = 204
        var body = Data()
        if path == "/api/catalog", method == "GET" {
            status = 200; body = try JSONEncoder().encode(catalog)
        } else if path == "/api/catalog/products", method == "POST" {
            let input = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: String]
            let key = input["category"]!, name = input["name"]!
            guard let a = catalog.aisles.firstIndex(where: { $0.categories.contains { $0.key == key } }),
                  let c = catalog.aisles[a].categories.firstIndex(where: { $0.key == key }) else {
                throw CatalogError.invalidCategory
            }
            catalog.aisles[a].categories[c].items.append(Product(id: "local-\(nextID)", name: name))
            nextID += 1; status = 201
        } else {
            let parts = path.split(separator: "/").map(String.init)
            guard parts.count >= 4 else { throw CatalogError.http(404) }
            let id = parts[3]
            if method == "DELETE", parts.count == 4 {
                for category in catalog.categories {
                    if let index = category.items.firstIndex(where: { $0.id == id }) {
                        hidden[id] = (category.items[index], category.key, index)
                    }
                }
                catalog.remove(productID: id)
            } else if method == "POST", parts.last == "restore", let (product, key, index) = hidden.removeValue(forKey: id) {
                for a in catalog.aisles.indices {
                    if let c = catalog.aisles[a].categories.firstIndex(where: { $0.key == key }) {
                        catalog.aisles[a].categories[c].items.insert(product, at: min(index, catalog.aisles[a].categories[c].items.count))
                    }
                }
            } else { throw CatalogError.http(404) }
        }
        return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
            headerFields: ["Content-Type": "application/json"])!)
    }
}

@MainActor final class SharedCatalogAcceptanceTests: XCTestCase {
    // Equivalent of the web's fetch calls. Deliberately sends the public JSON contract
    // directly, instead of calling the iPhone's mutation helpers.
    private func webWrite(_ server: SharedMockServer, path: String, method: String, json: [String: String]? = nil) async throws {
        var request = URLRequest(url: URL(string: "https://local.invalid" + path)!)
        request.httpMethod = method
        if let json { request.httpBody = try JSONSerialization.data(withJSONObject: json) }
        let (_, response) = try await server.data(for: request)
        XCTAssertTrue((200...299).contains(response.statusCode))
    }
    func testIPhoneToWebAddInHogarHideFromMenuAndUndoPreservesIDAndCategory() async throws {
        let server = try SharedMockServer()
        let iphone = MercadoStore(api: LiveCatalogAPI(baseURL: URL(string: "https://local.invalid")!, transport: server), storage: MemoryListStorage())
        let webReader = LiveCatalogAPI(baseURL: URL(string: "https://local.invalid")!, transport: server)
        await iphone.refresh()
        let created = await iphone.createProduct(name: "Esponja de prueba local", category: "1:2")
        XCTAssertTrue(created)
        let firstWebRead = try await webReader.fetchCatalog()
        let category = try XCTUnwrap(firstWebRead.categories.first { $0.key == "1:2" })
        let product = try XCTUnwrap(category.items.first { $0.name == "Esponja de prueba local" })
        XCTAssertTrue(firstWebRead.aisles.first { $0.label == "Hogar y cuidado" }!.categories.contains { $0.key == category.key })
        // This is the exact store action used by the SwiftUI ··· menu.
        await iphone.hideProduct(product)
        let hiddenWebRead = try await webReader.fetchCatalog()
        XCTAssertFalse(hiddenWebRead.products.contains { $0.id == product.id })
        await iphone.undo()
        let restoredWebRead = try await webReader.fetchCatalog()
        XCTAssertEqual(restoredWebRead.categories.first { $0.key == "1:2" }?.items.first { $0.id == product.id }, product)
        XCTAssertEqual(iphone.catalog.categories.first { $0.key == "1:2" }?.items.first { $0.id == product.id }, product)
        XCTAssertNil(iphone.errorMessage)
    }
    func testWebToIPhoneAddHideAndRestorePreservesIDAndCategory() async throws {
        let server = try SharedMockServer()
        let iphone = MercadoStore(api: LiveCatalogAPI(baseURL: URL(string: "https://local.invalid")!, transport: server), storage: MemoryListStorage())
        await iphone.refresh()
        try await webWrite(server, path: "/api/catalog/products", method: "POST", json: ["name": "Bolsa de prueba local", "category": "1:2"])
        await iphone.refresh()
        let product = try XCTUnwrap(iphone.catalog.categories.first { $0.key == "1:2" }?.items.first { $0.name == "Bolsa de prueba local" })
        try await webWrite(server, path: "/api/catalog/products/\(product.id)", method: "DELETE")
        await iphone.refresh()
        XCTAssertFalse(iphone.catalog.products.contains { $0.id == product.id })
        try await webWrite(server, path: "/api/catalog/products/\(product.id)/restore", method: "POST")
        await iphone.refresh()
        XCTAssertEqual(iphone.catalog.categories.first { $0.key == "1:2" }?.items.first { $0.id == product.id }, product)
        XCTAssertNil(iphone.errorMessage)
    }
}
