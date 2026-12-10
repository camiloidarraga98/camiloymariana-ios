import Foundation
import Observation

@MainActor @Observable public final class MercadoStore {
    public private(set) var catalog = Catalog.empty
    public private(set) var entries: [ShoppingEntry] = []
    public private(set) var isLoading = false
    public private(set) var isMutating = false
    public private(set) var hasLoaded = false
    public private(set) var notice: String?
    public var errorMessage: String?
    @ObservationIgnored private let api: any CatalogAPI
    @ObservationIgnored private let storage: any ListStorage
    @ObservationIgnored private let sharedList: (any ShoppingListAPI)?
    @ObservationIgnored private var fetchingList = false
    private var listRevision: Int?
    private var previousEntries: [ShoppingEntry] = []
    public private(set) var listSyncMessage: String?
    public var usesSharedList: Bool { sharedList != nil }
    public var listIsReady: Bool { !usesSharedList || listRevision != nil }
    public var hasPreviousList: Bool { !previousEntries.isEmpty }
    @ObservationIgnored private var undoAction: UndoAction?
    private enum UndoAction { case list([ShoppingEntry]), hidden(String) }
    public var canUndo: Bool { undoAction != nil }
    public var pendingCount: Int { entries.filter { !$0.isBought }.count }
    public var boughtCount: Int { entries.filter(\.isBought).count }

    public init(api: any CatalogAPI, storage: any ListStorage, sharedList: (any ShoppingListAPI)? = nil) {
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
        isLoading = true
        defer { isLoading = false }
        do { catalog = try await api.fetchCatalog().validated(); hasLoaded = true }
        catch { errorMessage = error.localizedDescription }
        await refreshList()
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
        if list.revision != listRevision, case .list = undoAction { dismissNotice() }
        listRevision = list.revision
        entries = list.items
        listSyncMessage = nil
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
        do { catalog = try await api.fetchCatalog().validated(); hasLoaded = true }
        catch { errorMessage = "El cambio se guardó, pero no pudimos actualizar el catálogo. Desliza para actualizar. \(error.localizedDescription)" }
    }
    private func reconcileUnconfirmedMutation(_ error: Error) async {
        // A lost response can follow a successful write. Read once, never repeat the write.
        if let latest = try? await api.fetchCatalog().validated() { catalog = latest; hasLoaded = true }
        errorMessage = "No pudimos confirmar el cambio. Revisa el catálogo antes de repetirlo. \(error.localizedDescription)"
    }

    public func contains(_ id: String) -> Bool { entries.contains { $0.id == id } }
    public func toggleProduct(_ product: Product, category: String) {
        guard !isMutating else { return }
        if contains(product.id) { removeFromList(id: product.id) }
        else { commitList(entries + [ShoppingEntry(product: product, category: category)], message: "\(product.name) se añadió a tu lista") }
    }
    public func removeFromList(id: String) {
        guard !isMutating else { return }
        commitList(entries.filter { $0.id != id }, message: "Producto retirado de tu lista")
    }
    public func toggleBought(id: String) {
        guard !isMutating else { return }
        var next = entries
        guard let index = next.firstIndex(where: { $0.id == id }) else { return }
        next[index].isBought.toggle()
        commitList(next, message: next[index].isBought ? "Marcado como comprado" : "Marcado como pendiente")
    }
    public func setQuantity(id: String, quantity: Int) {
        guard !isMutating, (1...99).contains(quantity) else { return }
        var next = entries
        guard let index = next.firstIndex(where: { $0.id == id }), next[index].quantity != quantity else { return }
        next[index].quantity = quantity
        commitList(next, message: "Cantidad actualizada")
    }
    public func clearBought() {
        guard !isMutating, boughtCount > 0 else { return }
        commitList(entries.filter { !$0.isBought }, message: "Comprados retirados de tu lista")
    }
    private func commitList(_ next: [ShoppingEntry], message: String) {
        if let sharedList {
            guard let listRevision else { return }
            let previous = entries
            let change = SharedShoppingList(revision: listRevision, items: next)
            isMutating = true
            Task {
                defer { isMutating = false }
                guard await saveShared(change, using: sharedList) else { return }
                undoAction = .list(previous)
                notice = message
            }
            return
        }
        do {
            try storage.save(next)
            undoAction = .list(entries); entries = next; notice = message
        } catch { errorMessage = "No pudimos guardar tu lista. \(error.localizedDescription)" }
    }
    private func saveShared(_ change: SharedShoppingList, using sharedList: any ShoppingListAPI) async -> Bool {
        do {
            acceptList(try await sharedList.saveList(change))
            return true
        } catch {
            // A lost response may follow a committed write. Read the state without repeating the PUT.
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
