import Foundation
import Observation

public enum PurchaseCurrency: String, Codable, CaseIterable, Identifiable, Sendable {
    case cop = "COP", usd = "USD"
    public var id: String { rawValue }
}
public struct PurchaseReceipt: Codable, Equatable, Sendable {
    public let amount: Decimal
    public let currency: PurchaseCurrency

    public init?(_ text: String, currency: PurchaseCurrency) {
        let normalized = text.trimmed.replacingOccurrences(of: ",", with: ".")
        guard normalized.range(of: #"^[0-9]{1,12}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let amount = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        self.amount = amount; self.currency = currency
    }
}
public struct PurchaseLine: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let category: String
    public var quantity: Int
    public var checked: Bool
    public let note: String?
    // Optional fields allow pre-scanner drafts and receipts to be decoded unchanged.
    private var scanned: [ProductReference]?
    public var references: [ProductReference] { scanned ?? [] }

    init(_ entry: ShoppingEntry, checked: Bool = false) {
        id = entry.id; name = entry.name; category = entry.category; quantity = entry.quantity
        note = entry.note
        self.checked = checked
    }

    mutating func record(_ reference: ProductReference) {
        guard reference.productID == id else { return }
        checked = true
        if let index = references.firstIndex(where: { $0.barcode == reference.barcode }) {
            scanned?[index] = reference
            return
        }
        scanned = references + [reference]
        // The same scan never increments quantity. Distinct presentations
        // account for at least one unit each, within the planned quantity.
        quantity = max(quantity, references.count)
    }

    mutating func removeReference(_ code: RetailBarcode) {
        scanned?.removeAll { $0.barcode == code }
    }
}
public struct PurchaseDraft: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var store: String
    public let startedAt: Date
    public var lines: [PurchaseLine]
}
public struct CompletedPurchase: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let store: String
    public let finishedAt: Date
    public let lines: [PurchaseLine]
    public let receipt: PurchaseReceipt?
}
public struct PurchaseLedger: Codable, Equatable, Sendable {
    public var draft: PurchaseDraft?
    public var history: [CompletedPurchase]
    public var references: [ProductReference]
    public init(draft: PurchaseDraft? = nil, history: [CompletedPurchase] = [], references: [ProductReference] = []) {
        self.draft = draft; self.history = history
        self.references = references
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        draft = try values.decodeIfPresent(PurchaseDraft.self, forKey: .draft)
        history = try values.decode([CompletedPurchase].self, forKey: .history)
        references = try values.decodeIfPresent([ProductReference].self, forKey: .references) ?? []
    }
}
@MainActor public protocol PurchaseLedgerStorage {
    func load() throws -> PurchaseLedger
    func save(_ ledger: PurchaseLedger) throws
}
private enum PurchaseLedgerError: Error { case malformed }
@MainActor public final class FilePurchaseLedgerStorage: PurchaseLedgerStorage {
    public let url: URL
    public init(url: URL) { self.url = url }
    public func load() throws -> PurchaseLedger {
        guard FileManager.default.fileExists(atPath: url.path) else { return PurchaseLedger() }
        let ledger = try JSONDecoder().decode(PurchaseLedger.self, from: Data(contentsOf: url))
        func validLines(_ lines: [PurchaseLine]) -> Bool {
            Set(lines.map(\.id)).count == lines.count &&
            lines.allSatisfy { line in
                !line.id.isEmpty && !line.name.trimmed.isEmpty && (1...99).contains(line.quantity)
                && line.references.count <= line.quantity
                && Set(line.references.map(\.id)).count == line.references.count
                && line.references.allSatisfy { $0.isValid && $0.productID == line.id }
            }
        }
        let ids = ledger.history.map(\.id) + (ledger.draft.map { [$0.id] } ?? [])
        guard Set(ledger.references.map(\.id)).count == ledger.references.count,
              ledger.references.allSatisfy(\.isValid),
              Set(ids).count == ids.count, ledger.draft.map({ !$0.store.trimmed.isEmpty && validLines($0.lines) }) ?? true,
              ledger.history.allSatisfy({ !$0.store.trimmed.isEmpty && !$0.lines.isEmpty &&
                  validLines($0.lines) && $0.lines.allSatisfy(\.checked) &&
                  ($0.receipt.map { !$0.amount.isNaN && $0.amount >= 0 } ?? true) }) else { throw PurchaseLedgerError.malformed }
        return ledger
    }
    public func save(_ ledger: PurchaseLedger) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        try JSONEncoder().encode(ledger).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try JSONEncoder().encode(ledger).write(to: url, options: .atomic)
        #endif
    }
}
@MainActor @Observable public final class PurchaseStore {
    public static let suggestedStores = ["Costco", "Carulla", "Éxito"]
    public private(set) var ledger = PurchaseLedger()
    public private(set) var storageAvailable = false
    public var error: String?
    @ObservationIgnored private let storage: any PurchaseLedgerStorage

    public init(storage: any PurchaseLedgerStorage) {
        self.storage = storage
        reload()
    }

    public func reload() {
        do { ledger = try storage.load(); storageAvailable = true; error = nil }
        catch { storageAvailable = false; self.error = "No pudimos abrir tus compras guardadas. El historial no se modificó." }
    }

    @discardableResult public func start(store name: String, entries: [ShoppingEntry], now: Date = .now) -> Bool {
        guard ledger.draft == nil else { return false }
        return merge(store: name, entries: entries.filter { !$0.isBought }, scans: [:], now: now)
    }

    /// Import exactly the reviewed selection, including purchases already marked on the list.
    @discardableResult public func importSelection(_ selection: PurchaseSelection, store name: String,
                                                   scans: [String: [ProductReference]] = [:], now: Date = .now) -> Bool {
        guard !selection.selectedIDs.isEmpty else { return false }
        return merge(store: name, entries: selection.selected, scans: scans, now: now)
    }

    private func merge(store name: String, entries: [ShoppingEntry],
                       scans: [String: [ProductReference]], now: Date) -> Bool {
        guard (1...60).contains(name.trimmed.count) else { return false }
        let cleaned = name.trimmed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let candidates = Self.suggestedStores + ledger.history.map(\.store)
        let store = candidates.first { $0.searchKey == cleaned.searchKey } ?? cleaned
        var next = ledger
        var draft = ledger.draft ?? PurchaseDraft(id: UUID(), store: store, startedAt: now, lines: [])
        draft.store = store
        for entry in entries {
            guard !entry.id.isEmpty, !entry.name.trimmed.isEmpty, (1...99).contains(entry.quantity) else { return false }
            let index = draft.lines.firstIndex { $0.id == entry.id } ?? draft.lines.count
            if index == draft.lines.count { draft.lines.append(PurchaseLine(entry)) }
            // A second import may promote a pending line, never reset a local edit.
            if entry.isBought {
                draft.lines[index].checked = true
                for reference in scans[entry.id] ?? [] where ledger.references.contains(reference) {
                    draft.lines[index].record(reference)
                }
                guard draft.lines[index].quantity <= 99 else { return tooManyReferences() }
            }
        }
        next.draft = draft
        return commit(next)
    }

    public func reference(for code: RetailBarcode) -> ProductReference? {
        ledger.references.first(where: { $0.barcode == code })
    }

    @discardableResult public func saveReference(_ reference: ProductReference, replacing prior: ProductReference? = nil) -> Bool {
        let current = self.reference(for: reference.barcode)
        guard current != reference else { return true }
        guard current == prior, reference.isValid else {
            error = "Ese código ya tiene otra asociación. Revísala en Códigos y marcas."
            return false
        }
        var next = ledger
        if var draft = next.draft, let prior,
           let index = draft.lines.firstIndex(where: { $0.id == prior.productID }),
           draft.lines[index].references.contains(prior) {
            if prior.productID == reference.productID {
                let checked = draft.lines[index].checked
                draft.lines[index].record(reference)
                draft.lines[index].checked = checked
            } else {
                draft.lines[index].removeReference(prior.barcode)
            }
            next.draft = draft
        }
        next.references.removeAll { $0.barcode == reference.barcode }
        next.references.append(reference)
        return commit(next)
    }

    public func forgetReference(_ reference: ProductReference) {
        var next = ledger
        next.references.removeAll { $0 == reference }
        if var draft = next.draft, let index = draft.lines.firstIndex(where: { $0.id == reference.productID }) {
            draft.lines[index].removeReference(reference.barcode)
            next.draft = draft
        }
        _ = commit(next)
    }

    /// Save a new association and mark its line in the same atomic ledger write.
    @discardableResult public func scan(_ reference: ProductReference, entry: ShoppingEntry) -> Bool {
        guard var draft = ledger.draft, entry.id == reference.productID, !entry.name.trimmed.isEmpty,
              reference.isValid, (1...99).contains(entry.quantity) else { return false }
        var next = ledger
        if let saved = self.reference(for: reference.barcode) {
            guard saved == reference else {
                error = "Este código ya está asociado a \(saved.productName)."
                return false
            }
        } else {
            next.references.append(reference)
        }
        let index = draft.lines.firstIndex { $0.id == entry.id } ?? draft.lines.count
        if index == draft.lines.count { draft.lines.append(PurchaseLine(entry)) }
        draft.lines[index].record(reference)
        guard draft.lines[index].quantity <= 99 else { return tooManyReferences() }
        next.draft = draft
        return next == ledger || commit(next)
    }

    private func tooManyReferences() -> Bool {
        error = "El límite es de 99 unidades por producto."
        return false
    }

    public func removeScan(id: String, code: RetailBarcode) {
        guard var draft = ledger.draft, let index = draft.lines.firstIndex(where: { $0.id == id }) else { return }
        draft.lines[index].removeReference(code)
        saveDraft(draft)
    }

    public func add(_ product: Product, category: String) {
        guard var draft = ledger.draft, !draft.lines.contains(where: { $0.id == product.id }) else { return }
        draft.lines.append(PurchaseLine(ShoppingEntry(product: product, category: category)))
        saveDraft(draft)
    }

    public func toggleChecked(id: String) {
        guard var draft = ledger.draft, let index = draft.lines.firstIndex(where: { $0.id == id }) else { return }
        draft.lines[index].checked.toggle()
        saveDraft(draft)
    }

    public func setQuantity(id: String, quantity: Int) {
        guard var draft = ledger.draft, let index = draft.lines.firstIndex(where: { $0.id == id }),
              quantity >= draft.lines[index].references.count,
              (1...99).contains(quantity), draft.lines[index].quantity != quantity else { return }
        draft.lines[index].quantity = quantity
        saveDraft(draft)
    }

    public func remove(id: String) {
        guard var draft = ledger.draft else { return }
        draft.lines.removeAll { $0.id == id }
        saveDraft(draft)
    }

    @discardableResult public func finish(receipt: PurchaseReceipt? = nil, now: Date = .now) -> Bool {
        guard let draft = ledger.draft else { return false }
        let lines = draft.lines.filter(\.checked)
        guard !lines.isEmpty else { return false }
        var next = ledger
        let index = next.history.firstIndex { $0.finishedAt <= now } ?? next.history.count
        next.history.insert(CompletedPurchase(id: draft.id, store: draft.store, finishedAt: now, lines: lines, receipt: receipt), at: index)
        next.draft = nil
        return commit(next)
    }

    public func discard() {
        guard ledger.draft != nil else { return }
        var next = ledger; next.draft = nil
        _ = commit(next)
    }
    private func saveDraft(_ draft: PurchaseDraft) {
        var next = ledger; next.draft = draft
        _ = commit(next)
    }
    private func commit(_ next: PurchaseLedger) -> Bool {
        guard storageAvailable else { return false }
        do { try storage.save(next); ledger = next; return true }
        catch { self.error = "No pudimos guardar el cambio. Tu compra anterior sigue intacta."; return false }
    }
}

public struct PurchaseStatistics: Sendable {
    public struct Frequency: Identifiable, Sendable {
        public let id: String
        public let label: String
        public var visits: Int
        public var units: Int
    }
    public struct Spending: Identifiable, Sendable {
        public var id: PurchaseCurrency { currency }
        public let currency: PurchaseCurrency
        public var recordedReceipts = 0
        public var total: Decimal = 0
        public var average: Decimal { recordedReceipts == 0 ? 0 : total / Decimal(recordedReceipts) }
    }
    public let visits: Int
    public let averageUnits: Double
    public let products: [Frequency]
    public let stores: [Frequency]
    public let spending: [Spending]

    public init(history: [CompletedPurchase], store: String? = nil) {
        let purchases = history.filter { store == nil || $0.store.searchKey == store?.searchKey }
        visits = purchases.count
        var products: [String: Frequency] = [:], stores: [String: Frequency] = [:], spending: [PurchaseCurrency: Spending] = [:]
        var units = 0
        for purchase in purchases {
            let storeKey = purchase.store.searchKey
            var place = stores[storeKey, default: Frequency(id: storeKey, label: purchase.store, visits: 0, units: 0)]
            place.visits += 1
            for line in purchase.lines {
                units += line.quantity; place.units += line.quantity
                var product = products[line.id, default: Frequency(id: line.id, label: line.name, visits: 0, units: 0)]
                product.visits += 1
                product.units += line.quantity
                products[line.id] = product
            }
            stores[storeKey] = place
            if let receipt = purchase.receipt {
                var tally = spending[receipt.currency, default: Spending(currency: receipt.currency)]
                tally.total += receipt.amount; tally.recordedReceipts += 1
                spending[receipt.currency] = tally
            }
        }
        averageUnits = purchases.isEmpty ? 0 : Double(units) / Double(purchases.count)
        func order(_ lhs: Frequency, _ rhs: Frequency) -> Bool {
            if lhs.visits != rhs.visits { return lhs.visits > rhs.visits }
            if lhs.units != rhs.units { return lhs.units > rhs.units }
            if lhs.label != rhs.label { return lhs.label < rhs.label }
            return lhs.id < rhs.id
        }
        self.products = products.values.sorted(by: order)
        self.stores = stores.values.sorted(by: order)
        self.spending = PurchaseCurrency.allCases.compactMap { spending[$0] }
    }
}
