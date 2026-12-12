import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import MercadoCore

// The web and the iPhone exchange these JSON fields. Decode the wire format
// independently of the app models so a renamed field breaks the test.
private struct WebItem: Codable, Equatable {
    var id: String
    var name: String
    var note: String?
    var category: String
    var quantity: Int
    var isBought: Bool
}

private struct WebList: Codable, Equatable {
    var revision: Int
    var items: [WebItem]
}

private struct WebEdit: Decodable {
    let before: WebItem?
    let after: WebItem?
}

private actor ShoppingListServer: HTTPTransport {
    private(set) var list = WebList(revision: 0, items: [])
    private var loseWriteResponse = false

    func markBoughtOnWeb(_ id: String) throws {
        let index = try XCTUnwrap(list.items.firstIndex { $0.id == id })
        list.items[index].isBought = true
        list.revision += 1
    }

    func loseNextWriteResponse() { loseWriteResponse = true }

    func data(for request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(request.url)
        var status = 200
        var data: Data
        switch (request.httpMethod, url.path) {
        case ("GET", "/api/catalog"):
            data = try JSONEncoder().encode(Catalog.demo())
        case ("GET", "/api/list"):
            data = try JSONEncoder().encode(list)
        case ("PATCH", "/api/list"):
            let edit = try JSONDecoder().decode(WebEdit.self, from: XCTUnwrap(request.httpBody))
            let id = try XCTUnwrap((edit.before ?? edit.after)?.id)
            let current = list.items.first { $0.id == id }
            if current == edit.before {
                list.items.removeAll { $0.id == id }
                if let after = edit.after { list.items.append(after) }
                list.revision += 1
            } else if let old = edit.before, let new = edit.after, var item = current,
                      old.quantity == item.quantity, new.quantity != old.quantity {
                item.quantity = new.quantity
                list.items = list.items.map { $0.id == id ? item : $0 }
                list.revision += 1
            } else {
                status = 409
            }
            if loseWriteResponse {
                loseWriteResponse = false
                throw URLError(.networkConnectionLost)
            }
            data = try JSONEncoder().encode(list)
        case ("PUT", "/api/list"):
            let input = try JSONDecoder().decode(WebList.self, from: XCTUnwrap(request.httpBody))
            if input.revision == list.revision {
                list = WebList(revision: input.revision + 1, items: input.items)
                if loseWriteResponse {
                    loseWriteResponse = false
                    throw URLError(.networkConnectionLost)
                }
            } else {
                status = 409
            }
            data = status == 200 ? try JSONEncoder().encode(list) : Data("{\"error\":\"Conflicto\"}".utf8)
        default:
            throw URLError(.unsupportedURL)
        }
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status,
            httpVersion: nil, headerFields: ["Content-Type": "application/json"]))
        return (data, response)
    }
}

private struct ReconnectingCatalog: CatalogAPI, MarketEventSource {
    let source: LiveCatalogAPI
    let attempts: Counter
    @MainActor final class Counter { var count = 0 }

    @MainActor func listen(_ receive: (MarketEvent) -> Void) async throws {
        attempts.count += 1
        if attempts.count == 1 { throw URLError(.networkConnectionLost) }
        receive(.ready)
        try await Task.sleep(for: .seconds(30))
    }

    func fetchCatalog() async throws -> Catalog { try await source.fetchCatalog() }
    func createProduct(name: String, category: String) async throws { throw URLError(.unsupportedURL) }
    func hideProduct(id: String) async throws { throw URLError(.unsupportedURL) }
    func restoreProduct(id: String) async throws { throw URLError(.unsupportedURL) }
}

@MainActor final class SharedShoppingListTests: XCTestCase {
    private let product = Product(id: "limon", name: "Limón", note: "Por unidad")
    private let category = "Frutas y verduras"

    private func store(_ server: ShoppingListServer, previous: [ShoppingEntry] = []) -> MercadoStore {
        let api = LiveCatalogAPI(baseURL: URL(string: "https://local.invalid")!, transport: server)
        return MercadoStore(api: api, storage: MemoryListStorage(entries: previous), sharedList: api)
    }

    private func finishWrite(_ store: MercadoStore) async {
        // The UI entry points run writes asynchronously. The transport uses only memory.
        let deadline = ContinuousClock.now + .seconds(3)
        while store.isMutating && ContinuousClock.now < deadline { await Task.yield() }
        XCTAssertFalse(store.isMutating)
    }

    func testScanMarksExactlyOnceAndImportsLocalBrandWithoutSharingIt() async throws {
        let server = ShoppingListServer()
        let phone = store(server)
        await phone.refresh()
        let code = try XCTUnwrap(RetailBarcode("4006381333931"))
        let reference = try XCTUnwrap(ProductReference(barcode: code, product: product, brand: "Marca privada"))
        let missing = await phone.markScanned(reference)
        XCTAssertFalse(missing)
        let empty = await server.list
        XCTAssertEqual(empty.revision, 0)
        phone.toggleProduct(product, category: category)
        await finishWrite(phone)
        phone.setQuantity(id: product.id, quantity: 3)
        await finishWrite(phone)
        let first = await phone.markScanned(reference)
        let again = await phone.markScanned(reference)
        XCTAssertTrue(first && again)
        let web = await server.list
        XCTAssertEqual(web.revision, 3)
        XCTAssertEqual(web.items.count, 1)
        XCTAssertEqual(web.items.first?.quantity, 3)
        XCTAssertEqual(web.items.first?.isBought, true)
        XCTAssertEqual(web.items.first?.note, product.note)
        let body = try JSONEncoder().encode(phone.entries)
        XCTAssertFalse(String(decoding: body, as: UTF8.self).contains(reference.brand))
        XCTAssertFalse(String(decoding: body, as: UTF8.self).contains(code.value))

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let purchases = PurchaseStore(storage: FilePurchaseLedgerStorage(url: url))
        XCTAssertTrue(purchases.saveReference(reference))
        XCTAssertTrue(purchases.importSelection(PurchaseSelection(phone.entries), store: "Carulla", scans: phone.listReferences))
        XCTAssertTrue(purchases.finish())
        XCTAssertEqual(purchases.ledger.history.first?.lines.first?.references, [reference])
        let after = await server.list
        XCTAssertEqual(after, web)
        phone.toggleBought(id: product.id)
        await finishWrite(phone)
        XCTAssertNil(phone.listReferences[product.id])
    }

    func testImportOldBoughtListPrivatelyAndExplicitlyConfirmScanOutsideSharedList() async throws {
        let server = ShoppingListServer()
        let old = ShoppingEntry(product: product, category: category, quantity: 4, isBought: true)
        let phone = store(server, previous: [old])
        await phone.refresh()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let purchases = PurchaseStore(storage: FilePurchaseLedgerStorage(url: url))
        XCTAssertTrue(purchases.importSelection(PurchaseSelection(phone.previousEntries), store: "Éxito"))
        XCTAssertTrue(purchases.finish())
        XCTAssertEqual(purchases.ledger.history.first?.lines.first?.quantity, 4)
        XCTAssertEqual(phone.previousEntries, [old])
        let initial = await server.list
        XCTAssertEqual(initial.revision, 0)
        let code = try XCTUnwrap(RetailBarcode("96385074"))
        let reference = try XCTUnwrap(ProductReference(barcode: code, product: product))
        let added = await phone.markScanned(reference, allowAdd: true)
        XCTAssertTrue(added)
        let updated = await server.list
        XCTAssertEqual(updated.items.first?.id, product.id)
        XCTAssertEqual(updated.items.first?.isBought, true)
        XCTAssertEqual(updated.revision, 1)
    }

    func testWebAndIPhoneShareSelectionBoughtQuantityAndRemoval() async throws {
        let server = ShoppingListServer()
        let phone = store(server)
        await phone.refresh()
        phone.toggleProduct(product, category: category)
        await finishWrite(phone)
        phone.setQuantity(id: product.id, quantity: 3)
        await finishWrite(phone)
        let webItems = await server.list.items
        XCTAssertEqual(webItems, [WebItem(id: product.id, name: product.name, note: product.note,
            category: category, quantity: 3, isBought: false)])

        try await server.markBoughtOnWeb(product.id)
        await phone.refreshList()
        XCTAssertEqual(phone.boughtCount, 1)
        XCTAssertEqual(phone.entries.first?.quantity, 3)
        phone.toggleBought(id: product.id)
        await finishWrite(phone)
        let markedPending = await server.list.items.first
        XCTAssertEqual(markedPending?.isBought, false)
        XCTAssertEqual(markedPending?.quantity, 3)
        phone.removeFromList(id: product.id)
        await finishWrite(phone)
        let afterRemoval = await server.list.items
        XCTAssertEqual(afterRemoval, [])
        XCTAssertNil(phone.errorMessage)
    }

    func testConcurrentQuantityAndPurchaseMergeWithoutUndoingTheOtherChange() async throws {
        let server = ShoppingListServer()
        let phone = store(server)
        await phone.refresh()
        phone.toggleProduct(product, category: category)
        await finishWrite(phone)
        try await server.markBoughtOnWeb(product.id)
        phone.setQuantity(id: product.id, quantity: 9)
        await finishWrite(phone)

        let persisted = await server.list
        XCTAssertEqual(persisted.revision, 3)
        XCTAssertTrue(try XCTUnwrap(persisted.items.first).isBought)
        XCTAssertEqual(phone.entries.first?.quantity, 9)
        XCTAssertEqual(phone.boughtCount, 1)
        XCTAssertNil(phone.errorMessage)
        XCTAssertFalse(phone.canUndo)
    }

    func testUndoCannotRevertAnotherClientsEdit() async throws {
        let server = ShoppingListServer()
        let phone = store(server)
        await phone.refresh()
        phone.toggleProduct(product, category: category)
        await finishWrite(phone)
        try await server.markBoughtOnWeb(product.id)
        await phone.undo()
        await finishWrite(phone)
        let persisted = await server.list
        XCTAssertEqual(persisted.revision, 2)
        XCTAssertTrue(try XCTUnwrap(persisted.items.first).isBought)
        XCTAssertEqual(phone.boughtCount, 1)
    }

    func testPreviousPrivateItemsAreOnlyPublishedOnExplicitImportAndDoNotReplaceSharedItems() async throws {
        let server = ShoppingListServer()
        let other = store(server)
        await other.refresh()
        other.toggleProduct(product, category: category)
        await finishWrite(other)
        let olderCopy = ShoppingEntry(product: product, category: category, quantity: 7, isBought: true)
        let privateItem = ShoppingEntry(product: Product(id: "te", name: "Té"), category: "Despensa", quantity: 2)
        let phone = store(server, previous: [olderCopy, privateItem])
        await phone.refresh()
        let before = await server.list
        XCTAssertTrue(phone.hasPreviousList)
        XCTAssertEqual(before.revision, 1)
        XCTAssertEqual(before.items.map(\.id), [product.id])

        await phone.importPreviousList()
        let after = await server.list
        XCTAssertEqual(after.revision, 2)
        let original = try XCTUnwrap(after.items.first { $0.id == product.id })
        XCTAssertFalse(original.isBought)
        XCTAssertEqual(original.quantity, 1)
        XCTAssertEqual(after.items.first { $0.id == privateItem.id }?.quantity, 2)
        XCTAssertFalse(phone.hasPreviousList)
    }

    func testLostWriteResponseReconcilesWithoutSubmittingTheListTwice() async {
        let server = ShoppingListServer()
        let phone = store(server)
        await phone.refresh()
        await server.loseNextWriteResponse()
        phone.toggleProduct(product, category: category)
        await finishWrite(phone)
        let persisted = await server.list
        XCTAssertEqual(persisted.revision, 1)
        XCTAssertEqual(phone.entries.map(\.id), [product.id])
    }

    func testIncomingEventsApplyImmediatelyAndOldSnapshotsCannotRewindTheList() async throws {
        let server = ShoppingListServer()
        let phone = store(server)
        await phone.refresh()
        phone.toggleProduct(product, category: category)
        await finishWrite(phone)
        XCTAssertTrue(phone.canUndo)
        let item = try XCTUnwrap(phone.entries.first)
        let json = #"{"type":"list","list":{"revision":3,"items":[{"id":"limon","name":"Limón","category":"Frutas y verduras","quantity":2,"note":"Verdes","isBought":true}]}}"#
        phone.receive(try MarketEvent(data: Data(json.utf8)))
        phone.receive(.list(SharedShoppingList(revision: 2, items: [])))
        await phone.refreshList()
        XCTAssertEqual(phone.boughtCount, 1)
        XCTAssertEqual(phone.entries.first?.note, "Verdes")
        XCTAssertFalse(phone.canUndo)
        phone.setNote(for: item, note: "Cambio atrasado")
        XCTAssertNotNil(phone.errorMessage)
        XCTAssertEqual(phone.entries.first?.note, "Verdes")
        XCTAssertThrowsError(try MarketEvent(data: Data(#"{"type":"list","list":{"revision":4}}"#.utf8)))
    }

    func testNoteAppliesOnlyToThisPurchase() async throws {
        let server = ShoppingListServer()
        let phone = store(server)
        await phone.refresh()
        phone.toggleProduct(product, category: category)
        await finishWrite(phone)
        phone.setNote(for: try XCTUnwrap(phone.entries.first), note: "  Sin semillas  ")
        await finishWrite(phone)
        let saved = await server.list
        XCTAssertEqual(saved.items.first?.note, "Sin semillas")
        XCTAssertEqual(product.note, "Por unidad")
        phone.setNote(for: try XCTUnwrap(phone.entries.first), note: " ")
        await finishWrite(phone)
        XCTAssertNil(phone.entries.first?.note)
    }

    func testSocketUsesTheSameOriginAsTheCatalogAndList() async {
        XCTAssertEqual(LiveCatalogAPI().liveURL?.absoluteString, "wss://camiloymariana.co/api/live")
        let local = LiveCatalogAPI(baseURL: URL(string: "http://localhost:8765")!)
        XCTAssertEqual(local.liveURL?.absoluteString, "ws://localhost:8765/api/live")
    }

    func testReconnectReadsPurchasesMadeWhileDisconnectedAndCancelsWithTheScene() async throws {
        let server = ShoppingListServer()
        let api = LiveCatalogAPI(baseURL: URL(string: "https://local.invalid")!, transport: server)
        let attempts = ReconnectingCatalog.Counter()
        let phone = MercadoStore(api: ReconnectingCatalog(source: api, attempts: attempts),
                                 storage: MemoryListStorage(), sharedList: api)
        await phone.refresh()
        let subscription = Task { await phone.followMarket() }
        defer { subscription.cancel() }
        let item = ShoppingEntry(product: product, category: category, quantity: 2, isBought: true)
        _ = try await api.saveList(SharedShoppingList(revision: 0, items: [item]))
        let deadline = ContinuousClock.now + .seconds(4)
        while (!phone.isLive || phone.entries.isEmpty) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(attempts.count, 2)
        XCTAssertTrue(phone.isLive)
        XCTAssertEqual(phone.entries, [item])
        subscription.cancel()
        await subscription.value
        XCTAssertFalse(phone.isLive)
    }
}

final class ShoppingSectionTests: XCTestCase {
    func testMarkingKeepsItemsInPlaceAndHiddenProductsStayVisible() throws {
        var catalog = try Catalog.demo()
        let lime = ShoppingEntry(product: Product(id: "limon", name: "Limón"), category: "Frutas y verduras")
        let berries = ShoppingEntry(product: Product(id: "arandanos", name: "Arándanos"), category: lime.category)
        let milk = ShoppingEntry(product: Product(id: "leche", name: "Leche"), category: "Lácteos y huevos")
        let older = ShoppingEntry(product: Product(id: "antiguo", name: "Otro"), category: "Categoría anterior")
        var entries = [older, milk, lime, berries]
        let before = catalog.shoppingSections(entries)
        XCTAssertEqual(before.map(\.key), ["0:0", "0:2", ""])
        XCTAssertEqual(before.flatMap(\.items).map(\.id), ["limon", "arandanos", "leche", "antiguo"])
        catalog.remove(productID: lime.id)
        entries[2].isBought = true
        let after = catalog.shoppingSections(entries)
        XCTAssertEqual(before.flatMap(\.items).map(\.id), after.flatMap(\.items).map(\.id))
        XCTAssertEqual(after.first?.items.first?.isBought, true)
    }

    func testFilterCombinesNameCategoryNotesAndPurchasedState() throws {
        let catalog = try Catalog.demo()
        let lime = ShoppingEntry(product: Product(id: "limon", name: "Limón", note: "Verdes"),
                                 category: "Frutas y verduras", isBought: true)
        let milk = ShoppingEntry(product: Product(id: "leche", name: "Leche"), category: "Lácteos y huevos")
        let result = catalog.shoppingSections([lime, milk], query: " VERDES limon  Frutas ", bought: true)
        XCTAssertEqual(result.flatMap(\.items), [lime])
        XCTAssertTrue(catalog.shoppingSections([lime, milk], query: "limon", bought: false).isEmpty)
        XCTAssertEqual(catalog.shoppingSections([lime, milk], bought: false).flatMap(\.items), [milk])
    }
}
