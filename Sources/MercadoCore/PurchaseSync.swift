import Foundation

public struct PurchaseSnapshot: Codable, Equatable, Sendable {
    public let revision: Int
    public let ledger: PurchaseLedger
    public var inventory: HouseholdInventory? = nil
}

public protocol PurchaseSyncAPI: Sendable {
    func fetchPurchases() async throws -> PurchaseSnapshot
    func savePurchases(_ next: PurchaseLedger, replacing base: PurchaseSnapshot) async throws -> PurchaseSnapshot
}

extension PurchaseLedger {
    // Reapply only independent edits. Never finish, discard or resurrect another
    // device's draft, overwrite a changed line or send an old copy of history.
    func rebased(from base: PurchaseLedger, onto remote: PurchaseLedger) -> PurchaseLedger? {
        var result = remote
        if draft != base.draft && draft != remote.draft {
            if base.draft == remote.draft {
                result.draft = draft
            } else {
                guard let old = base.draft, let local = draft, var current = remote.draft,
                      old.id == local.id, current.id == old.id else { return nil }
                if old.store != local.store {
                    guard current.store == old.store || current.store == local.store else { return nil }
                    current.store = local.store
                }
                guard let lines = Self.merge(old.lines, local.lines, current.lines) else { return nil }
                current.lines = lines
                result.draft = current
            }
        }
        guard let codes = Self.merge(base.references, references, remote.references) else { return nil }
        result.references = codes
        let prior = Set(base.history.map(\.id))
        for purchase in history where !prior.contains(purchase.id) {
            if let saved = remote.history.first(where: { $0.id == purchase.id }) {
                guard saved == purchase else { return nil }
            } else {
                guard base.draft?.id != purchase.id || base.draft == remote.draft else { return nil }
                result.history.append(purchase)
            }
        }
        result.history.sort { $0.finishedAt > $1.finishedAt }
        if let id = result.draft?.id, result.history.contains(where: { $0.id == id }) { return nil }
        return result
    }

    private static func merge<T: Identifiable & Equatable>(_ old: [T], _ local: [T], _ remote: [T]) -> [T]? {
        let before = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        let after = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) })
        var result = remote
        for id in old.map(\.id) + local.map(\.id).filter({ before[$0] == nil }) where before[id] != after[id] {
            let current = result.first { $0.id == id }
            if current == after[id] { continue }
            guard current == before[id] else { return nil }
            if let i = result.firstIndex(where: { $0.id == id }) {
                if let item = after[id] { result[i] = item }
                else { result.remove(at: i) }
            } else if let item = after[id] { result.append(item) }
        }
        return result
    }
}
