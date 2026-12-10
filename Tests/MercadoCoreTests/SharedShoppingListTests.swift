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

private struct WebList: Codable {
    var revision: Int
    var items: [WebItem]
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

    func testStaleQuantityEditPreservesWebPurchaseAndReloadsThePhone() async throws {
        let server = ShoppingListServer()
        let phone = store(server)
        await phone.refresh()
        phone.toggleProduct(product, category: category)
        await finishWrite(phone)
        try await server.markBoughtOnWeb(product.id)
        phone.setQuantity(id: product.id, quantity: 9)
        await finishWrite(phone)

        let persisted = await server.list
        XCTAssertEqual(persisted.revision, 2)
        XCTAssertTrue(try XCTUnwrap(persisted.items.first).isBought)
        XCTAssertEqual(phone.entries.first?.quantity, 1)
        XCTAssertEqual(phone.boughtCount, 1)
        XCTAssertNotNil(phone.errorMessage)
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
}
