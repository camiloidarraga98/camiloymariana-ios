import Foundation

public struct ShoppingEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public var note: String?
    public let category: String
    public var quantity: Int
    public var isBought: Bool
    public init(product: Product, category: String, quantity: Int = 1, isBought: Bool = false) {
        id = product.id; name = product.name; note = product.note; self.category = category
        self.quantity = min(99, max(1, quantity)); self.isBought = isBought
    }
}

/// A presentation of the list. Checking an item never changes its position.
public struct ShoppingSection: Identifiable, Sendable {
    public let category: String
    public let key: String
    public let items: [ShoppingEntry]
    public var id: String { category }
}

extension Catalog {
    public func shoppingSections(_ entries: [ShoppingEntry], query: String = "", bought: Bool? = nil) -> [ShoppingSection] {
        let terms = query.searchKey.split(whereSeparator: { $0.isWhitespace })
        let matches = entries.filter { entry in
            if let bought, entry.isBought != bought { return false }
            let text = [entry.name, entry.category, entry.note ?? ""].joined(separator: " ").searchKey
            return terms.allSatisfy { text.contains($0) }
        }
        var groups = Dictionary(grouping: matches, by: \.category)
        var sections: [ShoppingSection] = []
        for category in categories {
            guard let items = groups.removeValue(forKey: category.label) else { continue }
            sections.append(ShoppingSection(category: category.label, key: category.key, items: items))
        }
        // A saved product can outlive its original catalog entry or category.
        for entry in matches {
            guard let items = groups.removeValue(forKey: entry.category) else { continue }
            sections.append(ShoppingSection(category: entry.category, key: "", items: items))
        }
        return sections
    }
}

public struct SharedShoppingList: Codable, Equatable, Sendable {
    public let revision: Int
    public let items: [ShoppingEntry]

    public init(revision: Int, items: [ShoppingEntry]) {
        self.revision = revision
        self.items = items
    }

    func validated() throws -> Self {
        guard revision >= 0, Set(items.map(\.id)).count == items.count,
              items.allSatisfy({ !$0.id.trimmed.isEmpty && !$0.name.trimmed.isEmpty
                  && !$0.category.trimmed.isEmpty && (1...99).contains($0.quantity) })
        else { throw CatalogError.invalidResponse }
        return self
    }
}

public protocol ShoppingListAPI: Sendable {
    func fetchList() async throws -> SharedShoppingList
    func saveList(_ list: SharedShoppingList) async throws -> SharedShoppingList
}

struct ItemEdit: Encodable, Sendable {
    let before: ShoppingEntry?
    let after: ShoppingEntry?
}

protocol ItemEditing: ShoppingListAPI {
    func editItem(_ edit: ItemEdit) async throws -> SharedShoppingList
}

@MainActor public protocol ListStorage {
    func load() throws -> [ShoppingEntry]
    func save(_ entries: [ShoppingEntry]) throws
    func archiveImportedList() throws
}

extension ListStorage {
    public func archiveImportedList() throws { try save([]) }
}

@MainActor public final class FileListStorage: ListStorage {
    public let url: URL
    public init(url: URL) { self.url = url }
    public func load() throws -> [ShoppingEntry] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let entries = try JSONDecoder().decode([ShoppingEntry].self, from: Data(contentsOf: url))
        guard Set(entries.map(\.id)).count == entries.count,
              entries.allSatisfy({ (1...99).contains($0.quantity) }) else { throw CatalogError.invalidResponse }
        return entries
    }
    public func archiveImportedList() throws {
        let archived = url.deletingPathExtension().appendingPathExtension("importada-\(UUID().uuidString).json")
        try FileManager.default.moveItem(at: url, to: archived)
    }
    public func save(_ entries: [ShoppingEntry]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(entries).write(to: url, options: .atomic)
    }
}

@MainActor public final class MemoryListStorage: ListStorage {
    private var entries: [ShoppingEntry]
    public init(entries: [ShoppingEntry] = []) { self.entries = entries }
    public func load() -> [ShoppingEntry] { entries }
    public func save(_ entries: [ShoppingEntry]) { self.entries = entries }
}
