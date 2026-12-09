import Foundation

public struct Product: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var note: String?

    public init(id: String, name: String, note: String? = nil) {
        self.id = id; self.name = name; self.note = note
    }

    // The shared API uses tuples, not JSON objects: [id, name, optionalNote].
    public init(from decoder: Decoder) throws {
        var tuple = try decoder.unkeyedContainer()
        if let stringID = try? tuple.decode(String.self) { id = stringID }
        else { id = String(try tuple.decode(Int.self)) }
        name = try tuple.decode(String.self)
        note = tuple.isAtEnd ? nil : try tuple.decodeIfPresent(String.self)
        guard tuple.isAtEnd else {
            throw DecodingError.dataCorruptedError(in: tuple, debugDescription: "Unexpected product fields")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var tuple = encoder.unkeyedContainer()
        try tuple.encode(id); try tuple.encode(name)
        if let note { try tuple.encode(note) }
    }
}

public struct Category: Codable, Hashable, Identifiable, Sendable {
    public let key: String
    public var label: String
    public var items: [Product]
    public var id: String { key }
    public init(key: String, label: String, items: [Product]) {
        self.key = key; self.label = label; self.items = items
    }
}

public struct Aisle: Codable, Hashable, Identifiable, Sendable {
    public let label: String
    public var categories: [Category]
    public var id: String { label }
    public init(label: String, categories: [Category]) {
        self.label = label; self.categories = categories
    }
}

public struct Catalog: Codable, Equatable, Sendable {
    public var aisles: [Aisle]
    public static let empty = Catalog(aisles: [])
    public init(aisles: [Aisle]) { self.aisles = aisles }
    public var categories: [Category] { aisles.flatMap(\.categories) }
    public var products: [Product] { categories.flatMap(\.items) }

    public func validated() throws -> Catalog {
        let keys = categories.map(\.key), ids = products.map(\.id)
        guard Set(aisles.map(\.label)).count == aisles.count,
              Set(keys).count == keys.count, Set(ids).count == ids.count,
              aisles.allSatisfy({ !$0.label.trimmed.isEmpty }),
              categories.allSatisfy({ !$0.key.trimmed.isEmpty && !$0.label.trimmed.isEmpty }),
              products.allSatisfy({ !$0.id.trimmed.isEmpty && !$0.name.trimmed.isEmpty }) else {
            throw CatalogError.invalidCatalog
        }
        return self
    }

    public func filtered(query: String, aisle: String? = nil) -> Catalog {
        let term = query.trimmed.searchKey
        return Catalog(aisles: aisles.compactMap { current in
            guard aisle == nil || aisle == current.label else { return nil }
            let categories = current.categories.compactMap { category -> Category? in
                let matchesCategory = category.label.searchKey.contains(term)
                let items = category.items.filter {
                    term.isEmpty || matchesCategory || $0.name.searchKey.contains(term)
                    || ($0.note?.searchKey.contains(term) ?? false)
                }
                guard !items.isEmpty || term.isEmpty else { return nil }
                return Category(key: category.key, label: category.label, items: items)
            }
            return categories.isEmpty ? nil : Aisle(label: current.label, categories: categories)
        })
    }

    public mutating func remove(productID: String) {
        for a in aisles.indices {
            for c in aisles[a].categories.indices {
                aisles[a].categories[c].items.removeAll { $0.id == productID }
            }
        }
    }

    public static func demo() throws -> Catalog {
        guard let url = Bundle.module.url(forResource: "demo-catalog", withExtension: "json") else {
            throw CatalogError.invalidCatalog
        }
        return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url)).validated()
    }
}

public enum CatalogError: Error, LocalizedError, Equatable {
    case invalidCatalog, invalidName, invalidCategory, invalidResponse, notJSON, http(Int)
    public var errorDescription: String? {
        switch self {
        case .invalidCatalog: return "El catálogo recibido no tiene un formato válido."
        case .invalidName: return "Escribe un nombre de 1 a 80 caracteres."
        case .invalidCategory: return "Esta categoría ya no está disponible. Actualiza el catálogo."
        case .invalidResponse: return "No se recibió una respuesta válida del servidor."
        case .notJSON: return "La API de catálogo todavía no entrega JSON. Puedes explorar el modo demo."
        case .http(let status): return "El servidor respondió con un error (\(status)). Inténtalo más tarde."
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var searchKey: String {
        folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es_CO"))
    }
}
