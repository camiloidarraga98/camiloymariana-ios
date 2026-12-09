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
    @ObservationIgnored private var undoAction: UndoAction?
    private enum UndoAction { case list([ShoppingEntry]), hidden(String) }
    public var canUndo: Bool { undoAction != nil }
    public var pendingCount: Int { entries.filter { !$0.isBought }.count }
    public var boughtCount: Int { entries.filter(\.isBought).count }

    public init(api: any CatalogAPI, storage: any ListStorage) {
        self.api = api; self.storage = storage
        do { entries = try storage.load() }
        catch { errorMessage = "No se pudo leer tu lista guardada. \(error.localizedDescription)" }
    }

    public func refresh() async {
        guard !isLoading, !isMutating else { return }
        isLoading = true
        defer { isLoading = false }
        do { catalog = try await api.fetchCatalog().validated(); hasLoaded = true }
        catch { errorMessage = error.localizedDescription }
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
        do {
            try storage.save(next)
            undoAction = .list(entries); entries = next; notice = message
        } catch { errorMessage = "No pudimos guardar tu lista. \(error.localizedDescription)" }
    }
    public func undo() async {
        guard !isMutating, !isLoading, let action = undoAction else { return }
        switch action {
        case .list(let previous):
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
