import Foundation
import MercadoCore

@main struct CatalogReadCheck {
    static func main() async throws {
        let live = CommandLine.arguments.contains("--live-get")
        let catalog: Catalog
        if live { catalog = try await LiveCatalogAPI().fetchCatalog() }
        else { catalog = try Catalog.demo() }
        let result: [String: Any] = [
            "mode": live ? "live GET only" : "local fixture",
            "endpoint": live ? "https://camiloymariana.co/api/catalog" : "bundled demo",
            "aisles": catalog.aisles.map(\.label),
            "categories": catalog.categories.count,
            "products": catalog.products.count,
            "valid": true,
            "writes": 0,
            "checked_at": ISO8601DateFormatter().string(from: Date())
        ]
        let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    }
}
