import Foundation

public struct ShoppingEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let note: String?
    public let category: String
    public var quantity: Int
    public var isBought: Bool
    public init(product: Product, category: String, quantity: Int = 1, isBought: Bool = false) {
        id = product.id; name = product.name; note = product.note; self.category = category
        self.quantity = min(99, max(1, quantity)); self.isBought = isBought
    }
}

@MainActor public protocol ListStorage {
    func load() throws -> [ShoppingEntry]
    func save(_ entries: [ShoppingEntry]) throws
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
