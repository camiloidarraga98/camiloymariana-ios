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
    var demoInventory: HouseholdInventory?
    public var draft: PurchaseDraft?
    public var history: [CompletedPurchase]
    public var references: [ProductReference]
    public init(draft: PurchaseDraft? = nil, history: [CompletedPurchase] = [], references: [ProductReference] = []) {
        self.draft = draft; self.history = history
        self.references = references
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        demoInventory = try values.decodeIfPresent(HouseholdInventory.self, forKey: .demoInventory)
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
        try ledger.validate()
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
extension PurchaseLedger {
    func validate() throws {
        let ledger = self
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
    }
}
@MainActor @Observable public final class PurchaseStore {
    public static let suggestedStores = ["PriceSmart", "Carulla", "Éxito", "Costco"]
    public private(set) var inventory = HouseholdInventory()
    public private(set) var needsPairing = false
    public private(set) var isReporting = false
    public var homeReady: Bool { storageAvailable && syncMessage == nil && !needsPairing }
    private let demo: Bool
    public private(set) var ledger = PurchaseLedger()
    public private(set) var storageAvailable = false
    public var error: String?
    @ObservationIgnored private let storage: any PurchaseLedgerStorage

    @ObservationIgnored private let remote: (any PurchaseSyncAPI)?
    @ObservationIgnored private var confirmed: PurchaseSnapshot?
    @ObservationIgnored private var reading = false
    @ObservationIgnored private var refreshRequested = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    public private(set) var isSaving = false
    public private(set) var syncMessage: String?
    public private(set) var previous = PurchaseLedger()
    public var usesServer: Bool { remote != nil }
    public var hasPrevious: Bool {
        let ids = Set(ledger.history.map(\.id))
        return previous.history.contains { !ids.contains($0.id) } ||
            (previous.draft.map { !ids.contains($0.id) && ledger.draft?.id != $0.id } ?? false) ||
            previous.references.contains { reference(for: $0.barcode) == nil }
    }

    public init(storage: any PurchaseLedgerStorage, remote: (any PurchaseSyncAPI)? = nil, demo: Bool = false) {
        self.demo = demo && remote == nil
        self.storage = storage
        self.remote = remote
        if remote != nil {
            do { previous = try storage.load() }
            catch { self.error = "No pudimos leer las compras anteriores de este iPhone. El archivo se ha conservado." }
        } else { reload() }
    }

    public func reload() {
        if usesServer { Task { await refresh() }; return }
        do {
            ledger = try storage.load()
            if demo { inventory = ledger.demoInventory ?? HouseholdInventory() }
            storageAvailable = true
            error = nil
        }
        catch { storageAvailable = false; self.error = "No pudimos abrir tus compras guardadas. El historial no se modificó." }
    }

    // An older private file is never used as a server cache or uploaded automatically.
    public func importPrevious() {
        guard !(remote is any HouseholdAPI) else { return }
        guard usesServer, storageAvailable, !isSaving else { return }
        var next = ledger
        let ids = Set(next.history.map(\.id))
        if let old = previous.draft, !ids.contains(old.id), next.draft?.id != old.id {
            guard next.draft == nil else {
                error = "Finaliza la compra compartida antes de incorporar el carrito anterior."
                return
            }
            next.draft = old
        }
        let draftID = next.draft?.id
        next.history += previous.history.filter { !ids.contains($0.id) && $0.id != draftID }
        next.history.sort { $0.finishedAt > $1.finishedAt }
        next.references += previous.references.filter { reference(for: $0.barcode) == nil }
        if next != ledger { _ = commit(next) }
    }

    public func refresh() async {
        guard let remote else { return }
        if reading || isSaving || isReporting { refreshRequested = true; return }
        reading = true
        defer { reading = false; refreshIfNeeded() }
        do {
            let state = try await remote.fetchPurchases()
            if isSaving || isReporting { refreshRequested = true; return }
            guard state.revision >= (confirmed?.revision ?? 0) else { return }
            accept(state)
        } catch {
            if !lockIfRevoked(error), !Task.isCancelled { syncMessage = "Sin conexión con el hogar. No se guardarán cambios." }
        }
    }

    private func lockIfRevoked(_ failure: Error) -> Bool {
        guard remote is any HouseholdAPI, let code = failure as? CatalogError,
              code == .http(401) || code == .http(403) else { return false }
        needsPairing = true
        storageAvailable = false
        confirmed = nil
        inventory = HouseholdInventory()
        ledger = PurchaseLedger()
        syncMessage = "Vincula este iPhone al hogar."
        return true
    }

    private func accept(_ snapshot: PurchaseSnapshot) {
        guard snapshot.revision >= (confirmed?.revision ?? 0) else { return }
        confirmed = snapshot
        needsPairing = false
        if let latest = snapshot.inventory, latest != inventory { inventory = latest }
        if ledger != snapshot.ledger { ledger = snapshot.ledger }
        storageAvailable = true
        syncMessage = nil
    }

    private func refreshIfNeeded() {
        guard refreshRequested, !isSaving, !reading, !isReporting else { return }
        refreshRequested = false
        Task { await refresh() }
    }

    public func waitForSync() async { await saveTask?.value }

    public func followHousehold() async {
        guard let service = remote as? any HouseholdAPI else { return }
        if !needsPairing { await refresh() }
        while !Task.isCancelled {
            if needsPairing || isSaving || isReporting || reading {
                try? await Task.sleep(for: .milliseconds(needsPairing ? 500 : 100))
                continue
            }
            guard let base = confirmed, syncMessage == nil else {
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { await refresh() }
                continue
            }
            // Never hold the manual refresh lock while waiting for a remote
            // change. A write on this device can wake its own subscription.
            do {
                let state = try await service.waitForHousehold(after: base.revision)
                try Task.checkCancellation()
                if !isSaving && !isReporting && !needsPairing && syncMessage == nil,
                   state.revision > (confirmed?.revision ?? 0) {
                    accept(state)
                }
                // Avoid a busy loop when using a server that ignores Prefer.
                if state.revision == base.revision { try await Task.sleep(for: .milliseconds(200)) }
            } catch {
                if Task.isCancelled { return }
                if !lockIfRevoked(error) && !isSaving && !isReporting { await refresh() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    public func reportEmpty(productID: String, now: Date = .now) async {
        guard homeReady, !isSaving, !isReporting, let purchaseID = inventory.stock[productID] else { return }
        let event = DepletionReport(id: UUID(), productID: productID, purchaseID: purchaseID, reportedAt: now)
        if demo {
            var next = ledger
            var state = inventory
            state.reports.append(event)
            state.stock.removeValue(forKey: productID)
            if next.draft?.lines.contains(where: { $0.id == productID }) == false,
               let source = ledger.history.first(where: { $0.id == purchaseID })?.lines.first(where: { $0.id == productID }) {
                let item = ShoppingEntry(product: Product(id: productID, name: source.name), category: source.category)
                next.draft?.lines.append(PurchaseLine(item))
            }
            next.demoInventory = state
            _ = commit(next)
        } else {
            await sendReport(event, undo: false)
        }
    }

    public func canUndo(_ report: DepletionReport) -> Bool {
        inventory.canUndo(report) && ledger.draft?.lines.contains {
            $0.id == report.productID && ($0.checked || $0.quantity != 1 || !$0.references.isEmpty)
        } != true
    }

    public func undoEmpty(id: UUID, now: Date = .now) async {
        guard homeReady, !isSaving, !isReporting, let index = inventory.reports.firstIndex(where: { $0.id == id })
        else { return }
        let report = inventory.reports[index]
        guard canUndo(report) else { return }
        if demo {
            var next = ledger
            var state = inventory
            state.reports[index].undoneAt = now
            state.stock[report.productID] = report.purchaseID
            next.draft?.lines.removeAll { $0.id == report.productID }
            next.demoInventory = state
            _ = commit(next)
        } else {
            await sendReport(report, undo: true)
        }
    }

    private func sendReport(_ report: DepletionReport, undo: Bool) async {
        guard let service = remote as? any HouseholdAPI, let base = confirmed else { return }
        isReporting = true
        defer { isReporting = false; refreshIfNeeded() }
        do {
            if undo { accept(try await service.undoEmpty(id: report.id, revision: base.revision)) }
            else { accept(try await service.reportEmpty(report, revision: base.revision)) }
        } catch {
            if lockIfRevoked(error) { return }
            // A missing response is not a reason to issue another event.
            do {
                let current = try await service.fetchPurchases()
                accept(current)
                if current.inventory?.reports.contains(where: { $0.id == report.id && ($0.undoneAt != nil) == undo }) == true {
                    return
                }
            } catch {
                if lockIfRevoked(error) { return }
                syncMessage = "No se pudo actualizar el hogar."
            }
            self.error = "No se confirmó el cambio. Revisa el estado del producto."
        }
    }

    private func sendChanges(to remote: any PurchaseSyncAPI) async {
        defer {
            isSaving = false
            saveTask = nil
            refreshIfNeeded()
        }
        var retries = 0
        while let base = confirmed, ledger != base.ledger {
            let submitted = ledger
            do {
                let saved = try await remote.savePurchases(submitted, replacing: base)
                if ledger == submitted { accept(saved) }
                else if let pending = ledger.rebased(from: submitted, onto: saved.ledger) {
                    accept(saved)
                    ledger = pending
                } else {
                    accept(saved)
                    error = "La compra cambió en otro dispositivo. Revisa el último cambio."
                    return
                }
            } catch {
                // A response may be lost after a commit. Retry only definite
                // conflicts between independent records, never an uncertain write.
                if lockIfRevoked(error) { return }
                let conflict = (error as? CatalogError) == .http(409)
                let actual: PurchaseSnapshot
                do { actual = try await remote.fetchPurchases() }
                catch {
                    if lockIfRevoked(error) { return }
                    ledger = base.ledger
                    syncMessage = "No se pudo confirmar la compra. Revisa la conexión y actualiza."
                    self.error = syncMessage
                    return
                }
                let pending = ledger.rebased(from: base.ledger, onto: actual.ledger)
                accept(actual)
                if pending == actual.ledger { return }
                if conflict, retries < 2, let pending {
                    retries += 1
                    ledger = pending
                    continue
                }
                self.error = conflict ? "Otro dispositivo cambió la compra. Revisa la versión actual e inténtalo de nuevo."
                    : "No se confirmó el cambio. Revisa la compra compartida antes de repetirlo."
                return
            }
        }
    }

    @discardableResult public func start(store name: String, entries: [ShoppingEntry], now: Date = .now) -> Bool {
        guard ledger.draft == nil, !entries.contains(where: { inventory.has($0.id) }) else { return false }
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
        guard !inventory.has(entry.id) else { error = "Este producto ya está en casa."; return false }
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
        guard !inventory.has(product.id) else { return }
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
        if remote is any HouseholdAPI, isSaving || confirmed?.ledger.draft != draft { return false }
        let lines = draft.lines.filter(\.checked)
        guard !lines.isEmpty else { return false }
        var next = ledger
        let index = next.history.firstIndex { $0.finishedAt <= now } ?? next.history.count
        next.history.insert(CompletedPurchase(id: draft.id, store: draft.store, finishedAt: now, lines: lines, receipt: receipt), at: index)
        next.draft = nil
        if demo {
            var state = inventory
            for line in lines { state.stock[line.id] = draft.id }
            state.started = true
            next.demoInventory = state
        }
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
        guard storageAvailable, !isReporting else { return false }
        if let remote {
            guard confirmed != nil, syncMessage == nil else {
                error = "Actualiza las compras compartidas antes de hacer cambios."
                return false
            }
            ledger = next
            if !isSaving {
                isSaving = true
                saveTask = Task { await sendChanges(to: remote) }
            }
            return true
        }
        do {
            try storage.save(next)
            ledger = next
            if demo { inventory = next.demoInventory ?? HouseholdInventory() }
            return true
        }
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
