import XCTest
@testable import MercadoCore
import Foundation
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private struct Reply: Sendable {
    var data: Data = Data()
    var status: Int = 204
    var mime: String = "application/json"
}
private actor RecordingTransport: HTTPTransport {
    var requests: [URLRequest] = []
    var replies: [Reply]
    init(_ replies: [Reply]) { self.replies = replies }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard !replies.isEmpty else { throw URLError(.notConnectedToInternet) }
        let reply = replies.removeFirst()
        return (reply.data, HTTPURLResponse(url: request.url!, statusCode: reply.status,
            httpVersion: nil, headerFields: ["Content-Type": reply.mime])!)
    }
    func captured() -> [URLRequest] { requests }
}

private actor ControlledAPI: CatalogAPI {
    var catalog: Catalog
    var fetchFails = false
    var mutationFails = false
    var failFetchAfterMutation = false
    var fetchCount = 0
    var createCount = 0
    var hideCount = 0
    var restoreCount = 0
    var hidden: Product?
    init(_ catalog: Catalog) { self.catalog = catalog }
    func configure(mutationFails: Bool = false, failFetchAfterMutation: Bool = false) {
        self.mutationFails = mutationFails; self.failFetchAfterMutation = failFetchAfterMutation
    }
    func fetchCatalog() throws -> Catalog {
        fetchCount += 1
        if fetchFails { throw URLError(.notConnectedToInternet) }
        return catalog
    }
    func createProduct(name: String, category: String) async throws {
        createCount += 1
        // Give simultaneous submissions an opportunity to contend for the mutation gate.
        await Task.yield()
        if mutationFails { throw URLError(.networkConnectionLost) }
        catalog.aisles[0].categories[0].items.append(Product(id: "new", name: name))
        if failFetchAfterMutation { fetchFails = true }
    }
    func hideProduct(id: String) throws {
        hideCount += 1
        if mutationFails { throw URLError(.networkConnectionLost) }
        hidden = catalog.products.first { $0.id == id }
        catalog.remove(productID: id)
    }
    func restoreProduct(id: String) throws {
        restoreCount += 1
        if mutationFails { throw URLError(.networkConnectionLost) }
        if let product = hidden { catalog.aisles[0].categories[0].items.append(product); hidden = nil }
    }
    func counts() -> [Int] { [fetchCount, createCount, hideCount, restoreCount] }
}

@MainActor private final class FailingStorage: ListStorage {
    func load() -> [ShoppingEntry] { [] }
    func save(_ entries: [ShoppingEntry]) throws { throw CocoaError(.fileWriteOutOfSpace) }
}

final class CatalogModelTests: XCTestCase {
    func testDecodesSharedTupleContractAndRoundTrips() throws {
        let json = #"{"aisles":[{"label":"Alimentos","categories":[{"key":"0:0","label":"Frutas","items":[["limon","Limón"],[42,"Yogurt","Sin azúcar"],["p","Pera",null]]}]}]}"#
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(json.utf8)).validated()
        XCTAssertEqual(catalog.products.map(\.id), ["limon", "42", "p"])
        XCTAssertNil(catalog.products[0].note)
        XCTAssertEqual(catalog.products[1].note, "Sin azúcar")
        XCTAssertEqual(try JSONDecoder().decode(Catalog.self, from: JSONEncoder().encode(catalog)), catalog)
    }
    func testRejectsMalformedTuples() {
        for tuple in [#"["id"]"#, #"["id","Name","Note","Extra"]"#, #"[null,"Name"]"#] {
            XCTAssertThrowsError(try JSONDecoder().decode(Product.self, from: Data(tuple.utf8)))
        }
    }
    func testRejectsDuplicateIDsAndCategoryKeys() throws {
        var catalog = try Catalog.demo()
        catalog.aisles[0].categories[0].items.append(catalog.products[0])
        XCTAssertThrowsError(try catalog.validated())
        catalog = try Catalog.demo()
        catalog.aisles[0].categories.append(catalog.categories[0])
        XCTAssertThrowsError(try catalog.validated())
    }
    func testSearchIgnoresCaseAndAccentsAndFindsNotesAndCategory() throws {
        let catalog = try Catalog.demo()
        XCTAssertEqual(catalog.filtered(query: " LIMON ").products.map(\.id), ["limon"])
        XCTAssertEqual(catalog.filtered(query: "sin azucar").products.map(\.id), ["yogurt-griego"])
        XCTAssertEqual(catalog.filtered(query: "lacteos").products.count, 3)
        XCTAssertTrue(catalog.filtered(query: "limon", aisle: "Hogar y cuidado").products.isEmpty)
        XCTAssertEqual(catalog.filtered(query: "", aisle: "Hogar y cuidado").aisles.map(\.label), ["Hogar y cuidado"])
    }
    func testEmptyCategoryRemainsVisibleForAdding() {
        let catalog = Catalog(aisles: [Aisle(label: "Hogar", categories: [Category(key: "1:0", label: "Limpieza", items: [])])])
        XCTAssertEqual(catalog.filtered(query: "").categories.count, 1)
    }
}

final class CatalogAPITests: XCTestCase {
    func testReadUsesSameDomainAndTupleContract() async throws {
        let catalog = try Catalog.demo()
        let transport = RecordingTransport([Reply(data: try JSONEncoder().encode(catalog), status: 200)])
        let result = try await LiveCatalogAPI(transport: transport).fetchCatalog()
        let requests = await transport.captured()
        XCTAssertEqual(result, catalog)
        XCTAssertEqual(requests[0].httpMethod, "GET")
        XCTAssertEqual(requests[0].url?.absoluteString, "https://camiloymariana.co/api/catalog")
        XCTAssertEqual(requests[0].value(forHTTPHeaderField: "Accept"), "application/json")
    }
    func testMutationVerbsPathsAndJSONBody() async throws {
        let transport = RecordingTransport([Reply(status: 201), Reply(), Reply()])
        let api = LiveCatalogAPI(transport: transport)
        try await api.createProduct(name: "  Café  ", category: "0:5")
        try await api.hideProduct(id: "cafe/2 ?")
        try await api.restoreProduct(id: "cafe/2 ?")
        let requests = await transport.captured()
        XCTAssertEqual(requests.map(\.httpMethod), ["POST", "DELETE", "POST"])
        XCTAssertEqual(requests[1].url?.absoluteString, "https://camiloymariana.co/api/catalog/products/cafe%2F2%20%3F")
        XCTAssertEqual(requests[2].url?.absoluteString, "https://camiloymariana.co/api/catalog/products/cafe%2F2%20%3F/restore")
        XCTAssertEqual(requests[0].value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = try JSONSerialization.jsonObject(with: requests[0].httpBody!) as? [String: String]
        XCTAssertEqual(body, ["name": "Café", "category": "0:5"])
        XCTAssertNil(requests[1].httpBody)
    }
    func testHTMLFallbackIsNotMistakenForWorkingAPI() async throws {
        let transport = RecordingTransport([Reply(data: Data("<html>Site</html>".utf8), status: 200, mime: "text/html")])
        do { _ = try await LiveCatalogAPI(transport: transport).fetchCatalog(); XCTFail("Expected notJSON") }
        catch { XCTAssertEqual(error as? CatalogError, .notJSON) }
    }
    func testHTMLMutationResponseDoesNotPretendSuccess() async throws {
        let transport = RecordingTransport([Reply(data: Data("<html>Site</html>".utf8), status: 200, mime: "text/html")])
        do { try await LiveCatalogAPI(transport: transport).createProduct(name: "Pera", category: "0:0"); XCTFail("Expected notJSON") }
        catch { XCTAssertEqual(error as? CatalogError, .notJSON) }
    }
    func testHTTPFailureIsReportedAndMutationIsNotRetried() async throws {
        let transport = RecordingTransport([Reply(status: 503)])
        do { try await LiveCatalogAPI(transport: transport).hideProduct(id: "x"); XCTFail("Expected error") }
        catch { XCTAssertEqual(error as? CatalogError, .http(503)) }
        let requests = await transport.captured()
        XCTAssertEqual(requests.count, 1)
    }
    func testInvalidNameNeverSendsRequest() async throws {
        let transport = RecordingTransport([])
        for name in [" \n", String(repeating: "a", count: 81)] {
            do { try await LiveCatalogAPI(transport: transport).createProduct(name: name, category: "0:0"); XCTFail("Invalid name") }
            catch { XCTAssertEqual(error as? CatalogError, .invalidName) }
        }
        let requests = await transport.captured()
        XCTAssertTrue(requests.isEmpty)
    }
    func testOfflineErrorPropagatesWithoutRetry() async throws {
        let transport = RecordingTransport([])
        do { try await LiveCatalogAPI(transport: transport).restoreProduct(id: "x"); XCTFail("Expected offline") }
        catch { XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet) }
        let requests = await transport.captured()
        XCTAssertEqual(requests.count, 1)
    }
}

@MainActor final class MercadoStoreTests: XCTestCase {
    func testObservationNotifiesTheUIWhenListChanges() async throws {
        let product = try Catalog.demo().products[0]
        let store = MercadoStore(api: ControlledAPI(.empty), storage: MemoryListStorage())
        let changed = expectation(description: "Observed list change")
        withObservationTracking { _ = store.entries } onChange: { changed.fulfill() }
        store.toggleProduct(product, category: "Frutas")
        await fulfillment(of: [changed], timeout: 1)
    }
    func testCreateRefetchesAuthoritativeCatalog() async throws {
        let api = ControlledAPI(try Catalog.demo())
        let store = MercadoStore(api: api, storage: MemoryListStorage())
        await store.refresh()
        let created = await store.createProduct(name: "  Pera  ", category: "0:0")
        XCTAssertTrue(created)
        XCTAssertEqual(store.catalog.products.last(where: { $0.id == "new" })?.name, "Pera")
        let counts = await api.counts()
        XCTAssertEqual(counts, [2, 1, 0, 0])
    }
    func testHideAndUndoUseAPIWhileShoppingSnapshotSurvives() async throws {
        let catalog = try Catalog.demo()
        let api = ControlledAPI(catalog)
        let store = MercadoStore(api: api, storage: MemoryListStorage())
        await store.refresh()
        store.toggleProduct(catalog.products[0], category: "Frutas")
        await store.hideProduct(catalog.products[0])
        XCTAssertFalse(store.catalog.products.contains(catalog.products[0]))
        XCTAssertEqual(store.entries.count, 1)
        XCTAssertTrue(store.canUndo)
        await store.undo()
        XCTAssertTrue(store.catalog.products.contains(catalog.products[0]))
        XCTAssertFalse(store.canUndo)
        let counts = await api.counts()
        XCTAssertEqual(counts, [3, 0, 1, 1])
    }
    func testFailedMutationReconcilesOnceAndDoesNotPretendSuccess() async throws {
        let catalog = try Catalog.demo()
        let api = ControlledAPI(catalog)
        let store = MercadoStore(api: api, storage: MemoryListStorage())
        await store.refresh()
        await api.configure(mutationFails: true)
        await store.hideProduct(catalog.products[0])
        XCTAssertEqual(store.catalog, catalog)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertFalse(store.canUndo)
        let counts = await api.counts()
        XCTAssertEqual(counts, [2, 0, 1, 0])
    }
    func testSuccessfulWriteWithFailedRefreshDoesNotResubmit() async throws {
        let api = ControlledAPI(try Catalog.demo())
        let store = MercadoStore(api: api, storage: MemoryListStorage())
        await store.refresh()
        await api.configure(failFetchAfterMutation: true)
        let created = await store.createProduct(name: "Pera", category: "0:0")
        XCTAssertTrue(created)
        XCTAssertTrue(store.errorMessage?.contains("El cambio se guardó") == true)
        let counts = await api.counts()
        XCTAssertEqual(counts, [2, 1, 0, 0])
    }
    func testConcurrentAddIsSerialized() async throws {
        let api = ControlledAPI(try Catalog.demo())
        let store = MercadoStore(api: api, storage: MemoryListStorage())
        await store.refresh()
        async let first = store.createProduct(name: "Pera", category: "0:0")
        async let second = store.createProduct(name: "Pera", category: "0:0")
        let results = await [first, second]
        XCTAssertEqual(results.filter { $0 }.count, 1)
        let counts = await api.counts()
        XCTAssertEqual(counts[1], 1)
    }
    func testInvalidCategoryDoesNotWrite() async throws {
        let api = ControlledAPI(try Catalog.demo())
        let store = MercadoStore(api: api, storage: MemoryListStorage())
        await store.refresh()
        let created = await store.createProduct(name: "Pera", category: "missing")
        XCTAssertFalse(created)
        let counts = await api.counts()
        XCTAssertEqual(counts[1], 0)
    }
    func testLocalListPersistsQuantityBoughtRemovalAndUndoWithoutNetwork() async throws {
        let catalog = try Catalog.demo()
        let api = ControlledAPI(catalog)
        let storage = MemoryListStorage()
        let store = MercadoStore(api: api, storage: storage)
        store.toggleProduct(catalog.products[0], category: "Frutas")
        store.setQuantity(id: catalog.products[0].id, quantity: 3)
        store.toggleBought(id: catalog.products[0].id)
        let reopened = MercadoStore(api: api, storage: storage)
        XCTAssertEqual(reopened.entries.first?.quantity, 3)
        XCTAssertEqual(reopened.boughtCount, 1)
        store.clearBought()
        XCTAssertTrue(store.entries.isEmpty)
        await store.undo()
        XCTAssertEqual(store.entries.first?.quantity, 3)
        XCTAssertEqual(store.boughtCount, 1)
        let counts = await api.counts()
        XCTAssertEqual(counts, [0, 0, 0, 0])
    }
    func testStorageFailureDoesNotChangeVisibleList() async throws {
        let store = MercadoStore(api: ControlledAPI(try Catalog.demo()), storage: FailingStorage())
        store.toggleProduct(try Catalog.demo().products[0], category: "Frutas")
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertFalse(store.canUndo)
    }
    func testQuantityBoundsAndToggleRemoval() async throws {
        let product = try Catalog.demo().products[0]
        let store = MercadoStore(api: ControlledAPI(.empty), storage: MemoryListStorage())
        store.toggleProduct(product, category: "Frutas")
        store.setQuantity(id: product.id, quantity: 0)
        store.setQuantity(id: product.id, quantity: 100)
        XCTAssertEqual(store.entries[0].quantity, 1)
        store.toggleProduct(product, category: "Frutas")
        XCTAssertTrue(store.entries.isEmpty)
    }
    func testFileStorageRoundTripAndCorruptionDoesNotOverwriteData() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("list.json")
        let storage = FileListStorage(url: url)
        XCTAssertEqual(try storage.load(), [])
        let entry = ShoppingEntry(product: Product(id: "x", name: "Café"), category: "Despensa", quantity: 2)
        try storage.save([entry])
        XCTAssertEqual(try storage.load(), [entry])
        let invalid = Data("corrupt".utf8)
        try invalid.write(to: url)
        XCTAssertThrowsError(try storage.load())
        XCTAssertEqual(try Data(contentsOf: url), invalid)
    }
    func testDemoMutationsAreIsolatedBetweenInstances() async throws {
        let catalog = try Catalog.demo()
        let one = DemoCatalogAPI(catalog: catalog), two = DemoCatalogAPI(catalog: catalog)
        await one.hideProduct(id: catalog.products[0].id)
        let untouched = await two.fetchCatalog()
        XCTAssertEqual(untouched, catalog)
        await one.restoreProduct(id: catalog.products[0].id)
        let restored = await one.fetchCatalog()
        XCTAssertEqual(Set(restored.products), Set(catalog.products))
    }
}
