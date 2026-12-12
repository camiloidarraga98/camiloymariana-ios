import Foundation

public struct DepletionReport: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let productID: String
    public let purchaseID: UUID
    public let reportedAt: Date
    public var undoneAt: Date?
}

public struct HouseholdInventory: Equatable, Codable, Sendable {
    public var seedID: UUID?
    public var started = false
    // Each product points at the receipt that most recently put it in the home.
    public var stock: [String: UUID] = [:]
    public var reports: [DepletionReport] = []
    public init() {}

    public func has(_ id: String) -> Bool { stock[id] != nil }

    public func shoppingEntries(in catalog: Catalog) -> [ShoppingEntry] {
        catalog.categories.flatMap { category in
            category.items.filter { !has($0.id) }.map { ShoppingEntry(product: $0, category: category.label) }
        }
    }

    public func filtered(_ catalog: Catalog, atHome: Bool) -> Catalog {
        Catalog(aisles: catalog.aisles.compactMap { aisle in
            let groups = aisle.categories.compactMap { group -> Category? in
                let matches = group.items.filter { has($0.id) == atHome }
                return matches.isEmpty ? nil : Category(key: group.key, label: group.label, items: matches)
            }
            return groups.isEmpty ? nil : Aisle(label: aisle.label, categories: groups)
        })
    }

    public func canUndo(_ report: DepletionReport) -> Bool {
        !has(report.productID) && report.undoneAt == nil &&
            reports.last(where: { $0.productID == report.productID })?.id == report.id
    }

    func validate(history: [CompletedPurchase]) throws {
        guard Set(history.map(\.id)).count == history.count else { throw CatalogError.invalidResponse }
        let receipts = Dictionary(uniqueKeysWithValues: history.map { ($0.id, $0) })
        func contains(_ product: String, _ purchase: UUID) -> Bool {
            receipts[purchase]?.lines.contains(where: { $0.id == product && $0.checked }) == true
        }
        guard seedID.map({ receipts[$0] != nil }) ?? true,
              stock.allSatisfy({ contains($0.key, $0.value) }),
              Set(reports.map(\.id)).count == reports.count,
              reports.allSatisfy({ report in
                  contains(report.productID,report.purchaseID) &&
                  report.reportedAt >= (receipts[report.purchaseID]?.finishedAt ?? .distantFuture) &&
                  (report.undoneAt.map { $0 >= report.reportedAt } ?? true) &&
                  (report.undoneAt != nil || stock[report.productID] != report.purchaseID)
              }) else { throw CatalogError.invalidResponse }
    }
}

public struct ProductIntervals: Equatable, Sendable {
    public let betweenPurchases: [TimeInterval]
    public let untilReportedEmpty: [TimeInterval]

    public init(productID: String, history: [CompletedPurchase], reports: [DepletionReport]) {
        let dated = history.filter { receipt in
            receipt.lines.contains { $0.id == productID && $0.checked }
        }.sorted { $0.finishedAt < $1.finishedAt }
        betweenPurchases = zip(dated,dated.dropFirst()).map { earlier,later in
            later.finishedAt.timeIntervalSince(earlier.finishedAt)
        }
        var seen = Set<UUID>()
        untilReportedEmpty = reports.compactMap { report in
            guard report.productID == productID, report.undoneAt == nil,
                  let source = dated.first(where: { $0.id == report.purchaseID }),
                  report.reportedAt >= source.finishedAt, seen.insert(source.id).inserted else { return nil }
            return report.reportedAt.timeIntervalSince(source.finishedAt)
        }
    }
}

public protocol HouseholdAPI: PurchaseSyncAPI {
    func waitForHousehold(after revision: Int) async throws -> PurchaseSnapshot
    func reportEmpty(_ report: DepletionReport, revision: Int) async throws -> PurchaseSnapshot
    func undoEmpty(id: UUID, revision: Int) async throws -> PurchaseSnapshot
}
