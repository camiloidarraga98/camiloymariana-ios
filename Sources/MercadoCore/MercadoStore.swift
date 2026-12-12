import Foundation
import Observation

@MainActor @Observable public final class MercadoStore {
    public private(set) var catalog = Catalog.empty
    public private(set) var entries: [ShoppingEntry] = [] {
        didSet {
            // These private scans must never enter the public ShoppingEntry.
            let bought = Set(entries.lazy.filter(\.isBought).map(\.id))
            listReferences = listReferences.filter { bought.contains($0.key) }
        }
    }
    public private(set) var listReferences: [String: [ProductReference]] = [:]
    public private(set) var isLoading = false
    public private(set) var isMutating = false
    public private(set) var hasLoaded = false
    public private(set) var notice: String?
    public var errorMessage: String?
    @ObservationIgnored private let api: any CatalogAPI
    @ObservationIgnored private let storage: any ListStorage
    @ObservationIgnored private let sharedList: (any ShoppingListAPI)?
    @ObservationIgnored private let purchases: PurchaseStore?
    @ObservationIgnored private var fetchingList = false
    private var listRevision: Int?
    public private(set) var previousEntries: [ShoppingEntry] = []
    public private(set) var listSyncMessage: String?
    public private(set) var isLive = false
    @ObservationIgnored private var needsRefresh = false
    @ObservationIgnored private var refreshingInBackground = false
    @ObservationIgnored private var catalogReadVersion = 0
    @ObservationIgnored private var liveSession = UUID()
    public var usesSharedList: Bool { sharedList != nil }
    public var listIsReady: Bool { !usesSharedList || listRevision != nil }
    public var hasPreviousList: Bool { !previousEntries.isEmpty }
    @ObservationIgnored private var undoAction: UndoAction?
    private enum UndoAction { case list([ShoppingEntry]), hidden(String) }
    public var canUndo: Bool { undoAction != nil }
    public var pendingCount: Int { entries.filter { !$0.isBought }.count }
    public var boughtCount: Int { entries.filter(\.isBought).count }

    public init(api: any CatalogAPI, storage: any ListStorage, sharedList: (any ShoppingListAPI)? = nil,
                purchases: PurchaseStore? = nil) {
        self.purchases = purchases
        self.api = api; self.storage = storage; self.sharedList = sharedList
        do {
            let saved = try storage.load()
            if sharedList == nil { entries = saved }
            else { previousEntries = saved }
        }
        catch { errorMessage = "No se pudo leer tu lista guardada. \(error.localizedDescription)" }
    }

    public func refresh() async {
        guard !isLoading, !isMutating else { return }
        catalogReadVersion += 1
        isLoading = true
        defer { isLoading = false }
        do { catalog = try await api.fetchCatalog().validated(); hasLoaded = true }
        catch { errorMessage = error.localizedDescription }
        await refreshList()
    }

    // Refresh the generic catalog on its own schedule. No household actions,
    // IDs, device credentials or subscriptions enter the public list channel.
    public func followCatalogOnly(settings: MarketSettings? = nil) async {
        guard sharedList == nil else { return }
        await settings?.refresh()
        let recovery = Task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) }
                catch { return }
                await settings?.refresh()
                await refreshInBackground()
            }
        }
        defer { recovery.cancel() }
        guard let source = api as? any MarketEventSource else {
            await withTaskCancellationHandler {
                await recovery.value
            } onCancel: { recovery.cancel() }
            return
        }
        var delay = 1
        while !Task.isCancelled {
            do {
                try await source.listen { event in
                    switch event {
                    case .ready, .catalog:
                        delay = 1
                        Task {
                            await settings?.refresh()
                            await self.refreshInBackground()
                        }
                    default: break
                    }
                }
            } catch { if Task.isCancelled { return } }
            do { try await Task.sleep(for: .seconds(delay)) }
            catch { return }
            delay = min(delay * 2, 20)
        }
    }

    public func followMarket() async {
        guard usesSharedList else { return }
        purchases?.reload()
        let session = UUID()
        liveSession = session
        isLive = false
        let recovery = Task {
            var elapsed = 0
            while !Task.isCancelled, session == liveSession {
                try await Task.sleep(for: .seconds(2))
                elapsed += 2
                if needsRefresh || !isLive || listSyncMessage != nil || purchases?.syncMessage != nil || elapsed >= 30 {
                    purchases?.reload()
                    await refreshInBackground()
                    elapsed = 0
                }
            }
        }
        defer {
            recovery.cancel()
            if session == liveSession { isLive = false }
        }
        guard let source = api as? any MarketEventSource else {
            await withTaskCancellationHandler {
                _ = await recovery.result
            } onCancel: { recovery.cancel() }
            return
        }
        var delay = 1
        while !Task.isCancelled, session == liveSession {
            do {
                try await source.listen { event in
                    guard session == self.liveSession, !Task.isCancelled else { return }
                    if case .ready = event { delay = 1 }
                    self.receive(event)
                }
            } catch {
                // HTTP polling continues independently while the socket reconnects.
            }
            guard session == liveSession, !Task.isCancelled else { return }
            isLive = false
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            delay = min(30, delay * 2)
        }
    }

    func receive(_ event: MarketEvent) {
        switch event {
        case .list(let snapshot):
            acceptList(snapshot)
            return
        case .ready:
            isLive = true
            purchases?.reload()
        case .purchases:
            purchases?.reload()
            return
        case .catalog:
            break
        }
        // The first read after subscribing closes the gap during reconnection.
        needsRefresh = true
        Task { await refreshInBackground() }
    }

    private func refreshInBackground() async {
        guard !isMutating, !isLoading, !refreshingInBackground, !fetchingList else { return }
        refreshingInBackground = true
        let version = catalogReadVersion
        defer { refreshingInBackground = false }
        needsRefresh = false
        async let currentCatalog = api.fetchCatalog()
        await refreshList()
        do {
            let updated = try await currentCatalog.validated()
            guard version == catalogReadVersion, !needsRefresh, !isMutating, !isLoading, !Task.isCancelled else {
                needsRefresh = true
                return
            }
            if updated != catalog { catalog = updated }
            hasLoaded = true
        } catch {
            if !Task.isCancelled { needsRefresh = true }
        }
    }

    public func refreshList() async {
        guard let sharedList, !isMutating, !fetchingList else { return }
        fetchingList = true
        defer { fetchingList = false }
        do {
            let latest = try await sharedList.fetchList()
            if !isMutating { acceptList(latest) }
        } catch {
            if !isMutating && !Task.isCancelled {
                listSyncMessage = "No se pudo actualizar la lista compartida. Desliza para reintentar."
            }
        }
    }

    private func acceptList(_ list: SharedShoppingList) {
        guard list.revision >= (listRevision ?? 0) else { return }
        listSyncMessage = nil
        if list.revision == listRevision { return }
        if case .list = undoAction { dismissNotice() }
        listRevision = list.revision
        entries = list.items
    }

    public func importPreviousList() async {
        guard let sharedList, let listRevision, hasPreviousList, !isMutating else { return }
        isMutating = true
        defer { isMutating = false }
        let knownIDs = Set(entries.map(\.id))
        let missing = previousEntries.filter { !knownIDs.contains($0.id) }
        let next = SharedShoppingList(revision: listRevision, items: entries + missing)
        // Confirm the revision before archiving, including when every item is already present.
        guard await saveShared(next, using: sharedList) else { return }
        do {
            try storage.archiveImportedList()
            previousEntries = []
            notice = "Lista anterior incorporada"
            undoAction = nil
        } catch {
            errorMessage = "La lista compartida se guardó. No se pudo archivar la copia de este iPhone."
        }
    }

    @discardableResult public func createProduct(name: String, category: String) async -> Bool {
        guard !isMutating, !isLoading else { return false }
        guard (1...80).contains(name.trimmed.count) else { errorMessage = CatalogError.invalidName.localizedDescription; return false }
        guard catalog.categories.contains(where: { $0.key == category }) else {
            errorMessage = CatalogError.invalidCategory.localizedDescription; return false
        }
        isMutating = true
        defer { isMutating = false }
        do {
            try await api.createProduct(name: name.trimmed, category: category)
            undoAction = nil
            notice = "Producto añadido al catálogo"
        } catch {
            await reconcileUnconfirmedMutation(error)
            return false
        }
        await refreshAfterMutation()
        return true
    }

    public func hideProduct(_ product: Product) async {
        guard !isMutating, !isLoading else { return }
        isMutating = true
        defer { isMutating = false }
        do {
            try await api.hideProduct(id: product.id)
            catalog.remove(productID: product.id)
            undoAction = .hidden(product.id)
            notice = "\(product.name) se ocultó del catálogo"
        } catch {
            await reconcileUnconfirmedMutation(error)
            return
        }
        await refreshAfterMutation()
    }

    private func refreshAfterMutation() async {
        catalogReadVersion += 1
        do { catalog = try await api.fetchCatalog().validated(); hasLoaded = true }
        catch { errorMessage = "El cambio se guardó, pero no pudimos actualizar el catálogo. Desliza para actualizar. \(error.localizedDescription)" }
    }
    private func reconcileUnconfirmedMutation(_ error: Error) async {
        catalogReadVersion += 1
        // A lost response can follow a successful write. Read once, never repeat the write.
        if let latest = try? await api.fetchCatalog().validated() { catalog = latest; hasLoaded = true }
        errorMessage = "No pudimos confirmar el cambio. Revisa el catálogo antes de repetirlo. \(error.localizedDescription)"
    }

    public func contains(_ id: String) -> Bool { entries.contains { $0.id == id } }
    public func toggleProduct(_ product: Product, category: String) {
        guard !isMutating else { return }
        if contains(product.id) { removeFromList(id: product.id) }
        else { commitList(entries + [ShoppingEntry(product: product, category: category)], message: "\(product.name) se añadió a tu lista", id: product.id) }
    }
    public func removeFromList(id: String) {
        guard !isMutating, contains(id) else { return }
        commitList(entries.filter { $0.id != id }, message: "Producto retirado de tu lista", id: id)
    }
    public func toggleBought(id: String) {
        guard !isMutating else { return }
        var next = entries
        guard let index = next.firstIndex(where: { $0.id == id }) else { return }
        next[index].isBought.toggle()
        commitList(next, message: next[index].isBought ? "Marcado como comprado" : "Marcado como pendiente", id: id)
    }
    /// Scanning never unchecks an item. Adding a missing product requires
    /// a separate confirmation because the list can be public.
    public func markScanned(_ reference: ProductReference, allowAdd: Bool = false) async -> Bool {
        guard listIsReady, !isMutating else { return false }
        let id = reference.productID
        var next = entries
        if let index = next.firstIndex(where: { $0.id == id }) {
            next[index].isBought = true
        } else {
            guard allowAdd, let category = catalog.categories.first(where: { $0.items.contains { $0.id == id } }),
                  let product = category.items.first(where: { $0.id == id }) else { return false }
            next.append(ShoppingEntry(product: product, category: category.label, isBought: true))
        }
        if next != entries {
            let save = commitList(next, message: "\(reference.productName) en comprados", id: id)
            await save?.value
        }
        guard entries.contains(where: { $0.id == id && $0.isBought }) else { return false }
        var codes = listReferences[id] ?? []
        codes.removeAll { $0.barcode == reference.barcode }
        codes.append(reference)
        listReferences[id] = codes
        return true
    }

    public func setQuantity(id: String, quantity: Int) {
        guard !isMutating, (1...99).contains(quantity) else { return }
        var next = entries
        guard let index = next.firstIndex(where: { $0.id == id }), next[index].quantity != quantity else { return }
        next[index].quantity = quantity
        commitList(next, message: "Cantidad actualizada", id: id)
    }
    public func setNote(for original: ShoppingEntry, note: String) {
        let cleaned = note.trimmed
        guard !isMutating, cleaned != (original.note ?? "") else { return }
        guard cleaned.utf16.count <= 512 else {
            errorMessage = "Escribe una nota de hasta 512 caracteres."
            return
        }
        var next = entries
        guard let index = next.firstIndex(where: { $0.id == original.id }), next[index].note == original.note else {
            errorMessage = "La nota cambió en otro dispositivo. Revisa el producto."
            return
        }
        next[index].note = cleaned.isEmpty ? nil : cleaned
        commitList(next, message: "Nota actualizada", id: original.id)
    }
    public func clearBought() {
        guard !isMutating, boughtCount > 0 else { return }
        commitList(entries.filter { !$0.isBought }, message: "Comprados retirados de tu lista")
    }
    @discardableResult private func commitList(_ next: [ShoppingEntry], message: String, id: String? = nil) -> Task<Void, Never>? {
        if let sharedList {
            guard let listRevision else { return nil }
            let previous = entries
            let change = SharedShoppingList(revision: listRevision, items: next)
            let edit = id.map { key in
                ItemEdit(before: previous.first { $0.id == key }, after: next.first { $0.id == key })
            }
            isMutating = true
            return Task {
                defer { isMutating = false }
                guard await saveShared(change, using: sharedList, edit: edit) else { return }
                // An unrelated purchase may have landed before this edit. An undo
                // must never restore an older copy over that person's work.
                undoAction = self.listRevision == listRevision + 1 ? .list(previous) : nil
                notice = message
            }
        }
        do {
            try storage.save(next)
            undoAction = .list(entries); entries = next; notice = message
        } catch { errorMessage = "No pudimos guardar tu lista. \(error.localizedDescription)" }
        return nil
    }
    private func saveShared(_ change: SharedShoppingList, using sharedList: any ShoppingListAPI, edit: ItemEdit? = nil) async -> Bool {
        do {
            if let edit, let editor = sharedList as? any ItemEditing {
                acceptList(try await editor.editItem(edit))
            } else {
                acceptList(try await sharedList.saveList(change))
            }
            return true
        } catch {
            // A lost response may follow a committed write. Reconcile without resubmitting it.
            if let latest = try? await sharedList.fetchList() { acceptList(latest) }
            else { listSyncMessage = "No se pudo actualizar la lista compartida. Desliza para reintentar." }
            if (error as? CatalogError) == .http(409) {
                errorMessage = "La lista cambió en otro dispositivo. Revisa la lista antes de repetir la acción."
            } else {
                errorMessage = "No se pudo confirmar el cambio. Revisa la lista antes de repetir la acción."
            }
            return false
        }
    }
    public func undo() async {
        guard !isMutating, !isLoading, let action = undoAction else { return }
        switch action {
        case .list(let previous):
            if let sharedList, let listRevision {
                isMutating = true
                defer { isMutating = false }
                let change = SharedShoppingList(revision: listRevision, items: previous)
                if await saveShared(change, using: sharedList) { dismissNotice() }
                return
            }
            do {
                try storage.save(previous); entries = previous; dismissNotice()
            } catch { errorMessage = "No pudimos recuperar tu lista. \(error.localizedDescription)" }
        case .hidden(let id):
            isMutating = true
            defer { isMutating = false }
            do {
                try await api.restoreProduct(id: id)
                dismissNotice()
            } catch {
                await reconcileUnconfirmedMutation(error)
                return
            }
            await refreshAfterMutation()
        }
    }
    public func dismissNotice() { notice = nil; undoAction = nil }
}
