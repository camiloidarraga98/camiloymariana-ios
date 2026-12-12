import Foundation
import XCTest
@testable import MercadoCore

@MainActor private final class HouseholdArchive: PurchaseLedgerStorage {
    var bytes: Data?
    func load() throws -> PurchaseLedger {
        guard let bytes else { return PurchaseLedger() }
        return try JSONDecoder().decode(PurchaseLedger.self, from: bytes)
    }
    func save(_ ledger: PurchaseLedger) throws { bytes = try JSONEncoder().encode(ledger) }
}

final class HouseholdTests: XCTestCase {
    private let milk = ShoppingEntry(product: Product(id: "leche", name: "Leche"), category: "Lácteos")
    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    private func receipt(_ days: Int) -> CompletedPurchase {
        CompletedPurchase(id: UUID(), store: "PriceSmart", finishedAt: start.addingTimeInterval(Double(days) * 86400),
                          lines: [PurchaseLine(milk, checked: true)], receipt: nil)
    }

    func testMarketPartitionsIDsAndPreservesSearchAndCategoryKeys() throws {
        let catalog = try Catalog.demo()
        var inventory = HouseholdInventory()
        inventory.stock = ["limon": UUID(), "LECHE": UUID(), "oculto": UUID()]
        let pending = inventory.filtered(catalog, atHome: false)
        let home = inventory.filtered(catalog, atHome: true)
        XCTAssertEqual(home.categories.map(\.key), ["0:0"])
        XCTAssertEqual(home.filtered(query: "LIMON").products.map(\.id), ["limon"])
        XCTAssertTrue(pending.filtered(query: "limón").products.isEmpty)
        XCTAssertEqual(pending.filtered(query: "leche").products.map(\.id), ["leche"])
        XCTAssertEqual(pending.filtered(query: "sin azucar").categories.map(\.key), ["0:2"])
        XCTAssertEqual(inventory.shoppingEntries(in: catalog).map(\.id), pending.products.map(\.id))
        XCTAssertEqual(pending.products.count + home.products.count, catalog.products.count)
        XCTAssertEqual(Set(pending.products + home.products), Set(catalog.products))
    }

    func testDatesAreSeparateAndLinkedToTheCorrectReceipt() throws {
        let first = receipt(0), second = receipt(10)
        var report = DepletionReport(id: UUID(), productID: milk.id, purchaseID: first.id,
                                      reportedAt: start.addingTimeInterval(2 * 86400))
        let history = [second, first]
        let both = ProductIntervals(productID: milk.id, history: history, reports: [report, report])
        XCTAssertEqual(both.betweenPurchases, [864_000])
        XCTAssertEqual(both.untilReportedEmpty, [172_800])
        report.undoneAt = start.addingTimeInterval(3 * 86400)
        let undo = ProductIntervals(productID: milk.id, history: history, reports: [report])
        XCTAssertEqual(undo.betweenPurchases, both.betweenPurchases)
        XCTAssertTrue(undo.untilReportedEmpty.isEmpty)
        XCTAssertTrue(ProductIntervals(productID: milk.id, history: [first], reports: []).betweenPurchases.isEmpty)
    }

    func testRejectStockOrReportWithoutAMatchingFinishedLine() throws {
        let source = receipt(0)
        var inventory = HouseholdInventory()
        inventory.stock["otro"] = source.id
        XCTAssertThrowsError(try inventory.validate(history: [source]))
        inventory.stock = [milk.id: source.id]
        try inventory.validate(history: [source])
        inventory.reports = [DepletionReport(id: UUID(), productID: milk.id, purchaseID: source.id,
                                             reportedAt: start.addingTimeInterval(100))]
        XCTAssertThrowsError(try inventory.validate(history: [source]))
        inventory.stock = [:]
        XCTAssertThrowsError(try inventory.validate(history: []))
        try inventory.validate(history: [source])
    }

    func testOnlyExactDedicatedCloudflareWorkerIsAllowed() {
        let origin = "https://camiloymariana-hogar.jacmusic.workers.dev"
        XCTAssertTrue(HouseholdClient.allowed(URL(string: origin)!))
        for url in ["https://camiloymariana-mercado-ensayo.jacmusic.workers.dev",
                    "https://preview-camiloymariana-hogar.jacmusic.workers.dev",
                    "https://camiloymariana-hogar.example.workers.dev",
                    "https://workers.dev", "http://camiloymariana-hogar.jacmusic.workers.dev",
                    origin + ":8443", origin + ".", origin + "/path", origin + "?code=invalid"] {
            XCTAssertFalse(HouseholdClient.allowed(URL(string: url)!), url)
        }
    }

    func testPrivateOriginExcludesPublicMarketAndInsecureURLs() {
        for address in ["https://camiloymariana.co", "https://WWW.CAMILOYMARIANA.CO./",
                        "https://demo.workers.dev", "https://demo.chatgpt.site", "http://private.invalid",
                        "https://user@private.invalid", "https://private.invalid/api",
                        "https://private.invalid?home=1", "https://private.invalid/#code"] {
            XCTAssertFalse(HouseholdClient.allowed(URL(string: address)!), address)
        }
        XCTAssertTrue(HouseholdClient.allowed(URL(string: "https://private.invalid")!))
        #if !DEBUG
        XCTAssertFalse(HouseholdClient.allowed(URL(string: "http://localhost:8789")!))
        #endif
    }

    @MainActor func testUnpairedDevicePreservesPrivateArchiveAndDoesNotInferStock() async throws {
        let old = receipt(0)
        let archive = HouseholdArchive()
        try archive.save(PurchaseLedger(history: [old]))
        let before = archive.bytes
        let store = PurchaseStore(storage: archive, remote: HouseholdClient(origin: nil))
        await store.refresh()
        store.importPrevious()
        XCTAssertTrue(store.needsPairing)
        XCTAssertFalse(store.homeReady)
        XCTAssertFalse(store.start(store: "Carulla", entries: [milk]))
        XCTAssertEqual(store.previous.history, [old])
        XCTAssertTrue(store.inventory.stock.isEmpty)
        XCTAssertTrue(store.ledger.history.isEmpty)
        XCTAssertEqual(archive.bytes, before)
    }

    @MainActor func testDemoRelaunchAndUndoDoNotRebuyAProduct() async throws {
        let catalog = try Catalog.demo()
        let archive = HouseholdArchive()
        let store = PurchaseStore(storage: archive, demo: true)
        XCTAssertTrue(store.start(store: "PriceSmart", entries: store.inventory.shoppingEntries(in: catalog), now: start))
        store.toggleChecked(id: milk.id)
        XCTAssertFalse(store.inventory.has(milk.id))
        XCTAssertTrue(store.finish(now: start))
        let reopened = PurchaseStore(storage: archive, demo: true)
        XCTAssertTrue(reopened.inventory.has(milk.id))
        XCTAssertTrue(reopened.start(store: "Carulla", entries: reopened.inventory.shoppingEntries(in: catalog)))
        XCTAssertFalse(try XCTUnwrap(reopened.ledger.draft).lines.contains { $0.id == milk.id })
        await reopened.reportEmpty(productID: milk.id)
        await reopened.reportEmpty(productID: milk.id)
        let report = try XCTUnwrap(reopened.inventory.reports.first)
        reopened.toggleChecked(id: milk.id)
        XCTAssertFalse(reopened.canUndo(report))
        await reopened.undoEmpty(id: report.id)
        XCTAssertFalse(reopened.inventory.has(milk.id))
        reopened.toggleChecked(id: milk.id)
        await reopened.undoEmpty(id: report.id)
        await reopened.undoEmpty(id: report.id)
        let final = PurchaseStore(storage: archive, demo: true)
        XCTAssertEqual(final.inventory.reports.count, 1)
        XCTAssertNotNil(final.inventory.reports.first?.undoneAt)
        XCTAssertTrue(final.inventory.has(milk.id))
        XCTAssertEqual(final.ledger.history, store.ledger.history)
        XCTAssertFalse(try XCTUnwrap(final.ledger.draft).lines.contains { $0.id == milk.id })
    }
}
