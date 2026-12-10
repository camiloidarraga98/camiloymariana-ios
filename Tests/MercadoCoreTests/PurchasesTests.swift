import Foundation
import XCTest
@testable import MercadoCore

final class PurchasesTests: XCTestCase {
    private let apples = Product(id: "apples", name: "Manzanas")
    private let bread = Product(id: "bread", name: "Pan")
    private let eggs = Product(id: "eggs", name: "Huevos")

    @MainActor func testDraftSurvivesRestartAndOnlyCheckedLinesAreSaved() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("ledger.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let time = Date(timeIntervalSince1970: 123456)
        let initial = PurchaseStore(storage: FilePurchaseLedgerStorage(url: url))
        XCTAssertTrue(initial.start(store: " Costco ", entries: [
            ShoppingEntry(product: apples, category: "Frutas", quantity: 3),
            ShoppingEntry(product: bread, category: "Panadería"),
            ShoppingEntry(product: eggs, category: "Lácteos y huevos", isBought: true)
        ], now: time))
        XCTAssertFalse(initial.start(store: "Éxito", entries: []))
        initial.add(eggs, category: "Lácteos y huevos")
        initial.add(eggs, category: "Lácteos y huevos")
        initial.toggleChecked(id: eggs.id)
        initial.setQuantity(id: eggs.id, quantity: 2)

        let resumed = PurchaseStore(storage: FilePurchaseLedgerStorage(url: url))
        XCTAssertEqual(resumed.ledger.draft?.lines.map(\.id), [apples.id, bread.id, eggs.id])
        XCTAssertEqual(resumed.ledger.draft?.startedAt, time)
        XCTAssertTrue(resumed.finish(receipt: PurchaseReceipt("38.5", currency: .usd), now: time.addingTimeInterval(5)))
        XCTAssertFalse(resumed.finish())
        let reopened = PurchaseStore(storage: FilePurchaseLedgerStorage(url: url))
        XCTAssertNil(reopened.ledger.draft)
        XCTAssertEqual(reopened.ledger.history.first?.store, "Costco")
        XCTAssertEqual(reopened.ledger.history.first?.finishedAt, time.addingTimeInterval(5))
        XCTAssertEqual(reopened.ledger.history.first?.lines.map(\.id), [eggs.id])
        XCTAssertEqual(reopened.ledger.history.first?.lines.first?.quantity, 2)
    }

    @MainActor func testStatsVisitsVersusUnitsAndSeparateCurrencyAverages() async {
        let store = PurchaseStore(storage: MemoryLedger())
        func buy(_ shop: String, _ products: [(Product, Int)], _ receipt: PurchaseReceipt? = nil) {
            XCTAssertTrue(store.start(store: shop, entries: products.map { ShoppingEntry(product: $0.0, category: "Alimentos", quantity: $0.1) }))
            products.forEach { store.toggleChecked(id: $0.0.id) }
            XCTAssertTrue(store.finish(receipt: receipt))
        }
        buy("Carulla", [(apples, 1), (bread, 9)], PurchaseReceipt("10000", currency: .cop))
        buy(" carulla ", [(apples, 1)], PurchaseReceipt("20000", currency: .cop))
        buy("Éxito", [(eggs, 1)], PurchaseReceipt("14,50", currency: .usd))
        buy("Exito", [(apples, 1)])
        let all = PurchaseStatistics(history: store.ledger.history)
        XCTAssertEqual(all.visits, 4)
        XCTAssertEqual(all.averageUnits, 3.25)
        XCTAssertEqual(all.stores.count, 2)
        XCTAssertEqual(all.products.first?.id, apples.id)
        XCTAssertEqual(all.products.first?.visits, 3)
        XCTAssertEqual(all.products.first?.units, 3)
        XCTAssertEqual(all.spending.map(\.currency), [.cop, .usd])
        XCTAssertEqual(all.spending.map(\.average), [15000, 14.5])
        let exito = PurchaseStatistics(history: store.ledger.history, store: "exito")
        XCTAssertEqual(exito.visits, 2)
        XCTAssertEqual(exito.spending.count, 1)
        XCTAssertEqual(exito.spending.first?.recordedReceipts, 1)
        XCTAssertEqual(exito.spending.first?.average, 14.5)
    }

    @MainActor func testCustomStoreEmptyDraftAndFailedSaveRetainState() async {
        let storage = MemoryLedger()
        let store = PurchaseStore(storage: storage)
        XCTAssertFalse(store.start(store: "   ", entries: []))
        XCTAssertTrue(store.start(store: " Mercado   del barrio ", entries: []))
        XCTAssertEqual(store.ledger.draft?.store, "Mercado del barrio")
        XCTAssertFalse(store.finish())
        store.add(bread, category: "Panadería")
        store.toggleChecked(id: bread.id)
        storage.failOnSave = true
        XCTAssertFalse(store.finish())
        XCTAssertNotNil(store.ledger.draft)
        XCTAssertTrue(store.ledger.history.isEmpty)
        XCTAssertNotNil(store.error)
        storage.failOnSave = false
        store.discard()
        XCTAssertNil(store.ledger.draft)
    }

    @MainActor func testUnreadableHistoryIsNotOverwritten() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let broken = Data("not json".utf8)
        try broken.write(to: url)
        let purchases = PurchaseStore(storage: FilePurchaseLedgerStorage(url: url))
        XCTAssertFalse(purchases.storageAvailable)
        XCTAssertFalse(purchases.start(store: "Éxito", entries: []))
        XCTAssertEqual(try Data(contentsOf: url), broken)
    }

    func testAmountInputDoesNotSilentlyAcceptThousandsSeparatorOrNegative() {
        XCTAssertNil(PurchaseReceipt("11.090,50", currency: .cop))
        XCTAssertNil(PurchaseReceipt("11,090", currency: .cop))
        XCTAssertNil(PurchaseReceipt("-18", currency: .usd))
        XCTAssertNil(PurchaseReceipt("1e2", currency: .usd))
        XCTAssertEqual(PurchaseReceipt("100.50", currency: .usd)?.amount, 100.5)
        XCTAssertEqual(PurchaseReceipt(" 20,5 ", currency: .cop)?.amount, 20.5)
    }
}

@MainActor private final class MemoryLedger: PurchaseLedgerStorage {
    var ledger = PurchaseLedger()
    var failOnSave = false
    func load() throws -> PurchaseLedger { ledger }
    func save(_ ledger: PurchaseLedger) throws {
        if failOnSave { throw CocoaError(.fileWriteUnknown) }
        self.ledger = ledger
    }
}
