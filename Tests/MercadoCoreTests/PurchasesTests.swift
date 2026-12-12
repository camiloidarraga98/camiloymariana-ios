import Foundation
import XCTest
@testable import MercadoCore

final class PurchasesTests: XCTestCase {
    private let milk = Product(id: "leche", name: "Leche", note: "Sin lactosa")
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

    func testBarcodeValidationAndRetailEquivalents() throws {
        let upc = try XCTUnwrap(RetailBarcode("042100005264"))
        XCTAssertEqual(upc, RetailBarcode("0 042100 005264"))
        XCTAssertEqual(upc, RetailBarcode("00042100005264"))
        XCTAssertEqual(upc, RetailBarcode("04252614", compressedUPC: true))
        XCTAssertNotNil(RetailBarcode("96385074"))
        XCTAssertNotNil(RetailBarcode("4006381333931"))
        XCTAssertNotNil(RetailBarcode("10012345000017"))
        for raw in ["", "00000000", "123", "4006381333937", "400638133393A", "９６３８５０７４"] {
            XCTAssertNil(RetailBarcode(raw))
        }
        XCTAssertNil(RetailBarcode("4006381333931", compressedUPC: true))
        XCTAssertNil(ProductReference(barcode: upc, product: milk, brand: String(repeating: "a", count: 61)))
    }

    @MainActor func testImportAllBoughtSubsetPendingAndExistingCart() async throws {
        let store = PurchaseStore(storage: MemoryLedger())
        let entries = [
            ShoppingEntry(product: milk, category: "Lácteos", quantity: 3, isBought: true),
            ShoppingEntry(product: eggs, category: "Lácteos", quantity: 2, isBought: true),
            ShoppingEntry(product: apples, category: "Frutas")
        ]
        var selection = PurchaseSelection(entries)
        XCTAssertEqual(selection.selected.map(\.id), [milk.id, eggs.id])
        selection.clear()
        XCTAssertFalse(store.importSelection(selection, store: "Carulla"))
        selection.select(bought: true)
        selection.toggle(eggs.id)
        let time = Date(timeIntervalSince1970: 1200)
        XCTAssertTrue(store.importSelection(selection, store: " carulla ", now: time))
        let first = try XCTUnwrap(store.ledger.draft)
        XCTAssertEqual(first.lines.map(\.id), [milk.id])
        XCTAssertEqual(first.lines.first?.quantity, 3)
        XCTAssertEqual(first.lines.first?.note, milk.note)
        XCTAssertEqual(first.lines.first?.checked, true)
        store.setQuantity(id: milk.id, quantity: 2)
        selection.select(bought: false)
        XCTAssertEqual(selection.selected.map(\.id), [apples.id])
        selection.select()
        XCTAssertFalse(store.importSelection(selection, store: "   "))
        XCTAssertTrue(store.importSelection(selection, store: "Mi  Tienda"))
        XCTAssertTrue(store.importSelection(selection, store: "Mi Tienda"))
        let merged = try XCTUnwrap(store.ledger.draft)
        XCTAssertEqual(first.id, merged.id)
        XCTAssertEqual(merged.startedAt, time)
        XCTAssertEqual(merged.lines.map(\.quantity), [2, 2, 1])
        XCTAssertEqual(merged.lines.map(\.checked), [true, true, false])
        XCTAssertTrue(store.finish(now: time.addingTimeInterval(-400)))
        let purchase = try XCTUnwrap(store.ledger.history.first)
        XCTAssertEqual(purchase.store, "Mi Tienda")
        XCTAssertEqual(purchase.finishedAt, time.addingTimeInterval(-400))
        XCTAssertEqual(purchase.lines.map(\.id), [milk.id, eggs.id])
        XCTAssertEqual(selection.items, entries)
    }

    @MainActor func testAlreadyCheckedOnListPromotesAnExistingDraftLineAndKeepsOriginalDateOrder() async throws {
        let store = PurchaseStore(storage: MemoryLedger())
        var entry = ShoppingEntry(product: milk, category: "Lácteos")
        XCTAssertTrue(store.start(store: "Carulla", entries: [entry]))
        entry.isBought = true
        XCTAssertTrue(store.importSelection(PurchaseSelection([entry]), store: "Carulla"))
        XCTAssertTrue(store.finish(now: Date(timeIntervalSince1970: 300)))
        XCTAssertTrue(store.importSelection(PurchaseSelection([entry]), store: "Éxito"))
        XCTAssertTrue(store.finish(now: Date(timeIntervalSince1970: 100)))
        XCTAssertEqual(store.ledger.history.map(\.store), ["Carulla", "Éxito"])
    }

    @MainActor func testMultipleBrandsSameMilkSurviveRestartAndReceiptKeepsOriginalReferences() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let ledger = FilePurchaseLedgerStorage(url: url)
        let store = PurchaseStore(storage: ledger)
        let entry = ShoppingEntry(product: milk, category: "Lácteos")
        let a = try XCTUnwrap(ProductReference(barcode: XCTUnwrap(RetailBarcode("4006381333931")),
                                             product: milk, brand: " Marca A ", presentation: "Entera 1 L"))
        let b = try XCTUnwrap(ProductReference(barcode: XCTUnwrap(RetailBarcode("96385074")),
                                             product: milk, brand: "Marca B", presentation: "Entera 900 ml"))
        XCTAssertTrue(store.start(store: "Carulla", entries: []))
        XCTAssertTrue(store.scan(a, entry: entry))
        XCTAssertTrue(store.scan(a, entry: entry))
        XCTAssertEqual(store.ledger.draft?.lines.first?.quantity, 1)
        XCTAssertTrue(store.scan(b, entry: entry))
        XCTAssertTrue(store.scan(b, entry: entry))
        let resumed = PurchaseStore(storage: ledger)
        XCTAssertEqual(resumed.reference(for: a.barcode)?.brand, "Marca A")
        XCTAssertEqual(resumed.reference(for: b.barcode)?.productID, milk.id)
        XCTAssertEqual(resumed.ledger.references.count, 2)
        XCTAssertEqual(resumed.ledger.draft?.lines.count, 1)
        XCTAssertEqual(resumed.ledger.draft?.lines.first?.references, [a, b])
        resumed.setQuantity(id: milk.id, quantity: 1)
        XCTAssertEqual(resumed.ledger.draft?.lines.first?.quantity, 2)
        XCTAssertTrue(resumed.finish())
        let changed = try XCTUnwrap(ProductReference(barcode: a.barcode, product: bread, brand: "Nueva marca"))
        XCTAssertFalse(resumed.saveReference(changed))
        XCTAssertTrue(resumed.saveReference(changed, replacing: a))
        resumed.forgetReference(b)
        let reopened = PurchaseStore(storage: ledger)
        XCTAssertNil(reopened.reference(for: b.barcode))
        XCTAssertEqual(reopened.reference(for: a.barcode)?.productID, bread.id)
        XCTAssertEqual(reopened.ledger.history.first?.lines.first?.references, [a, b])
        let stats = PurchaseStatistics(history: reopened.ledger.history)
        XCTAssertEqual(stats.products.first?.id, milk.id)
        XCTAssertEqual(stats.products.first?.visits, 1)
        XCTAssertEqual(stats.products.first?.units, 2)
    }

    @MainActor func testCorrectionInCartNeverChecksAnUncheckedLineOrLinksOneCodeTwice() async throws {
        let store = PurchaseStore(storage: MemoryLedger())
        let code = try XCTUnwrap(RetailBarcode("4006381333931"))
        let original = try XCTUnwrap(ProductReference(barcode: code, product: milk, brand: "Marca A"))
        let corrected = try XCTUnwrap(ProductReference(barcode: code, product: milk, brand: "Marca B"))
        let reassigned = try XCTUnwrap(ProductReference(barcode: code, product: bread))
        XCTAssertTrue(store.start(store: "Carulla", entries: []))
        XCTAssertTrue(store.scan(original, entry: ShoppingEntry(product: milk, category: "Lácteos")))
        store.toggleChecked(id: milk.id)
        XCTAssertTrue(store.saveReference(corrected, replacing: original))
        XCTAssertEqual(store.ledger.draft?.lines.first?.references, [corrected])
        XCTAssertEqual(store.ledger.draft?.lines.first?.checked, false)
        XCTAssertTrue(store.saveReference(reassigned, replacing: corrected))
        XCTAssertTrue(store.scan(reassigned, entry: ShoppingEntry(product: bread, category: "Panadería")))
        XCTAssertEqual(store.ledger.draft?.lines.flatMap(\.references), [reassigned])
        store.forgetReference(reassigned)
        XCTAssertEqual(store.ledger.draft?.lines.flatMap(\.references), [])
    }

    @MainActor func testFailedImportOrScanPreservesBothCartAndReferences() async throws {
        let storage = MemoryLedger()
        let store = PurchaseStore(storage: storage)
        let entry = ShoppingEntry(product: milk, category: "Lácteos", quantity: 6)
        let reference = try XCTUnwrap(ProductReference(barcode: XCTUnwrap(RetailBarcode("4006381333931")), product: milk))
        XCTAssertTrue(store.start(store: "Carulla", entries: [entry]))
        let original = store.ledger
        storage.failOnSave = true
        XCTAssertFalse(store.importSelection(PurchaseSelection([entry]), store: "Éxito"))
        XCTAssertFalse(store.scan(reference, entry: entry))
        XCTAssertEqual(store.ledger, original)
        storage.failOnSave = false
        XCTAssertTrue(store.scan(reference, entry: entry))
        XCTAssertEqual(store.ledger.draft?.lines.first?.quantity, 6)
        store.removeScan(id: milk.id, code: reference.barcode)
        XCTAssertEqual(store.ledger.draft?.lines.first?.references, [])
        XCTAssertEqual(store.reference(for: reference.barcode), reference)
    }

    @MainActor func testOlderHistoryAndDraftLoadWithoutBarcodeFields() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let old = """
        {"draft":{"id":"9778157C-27A7-4F63-A109-083A91DE65EA","store":"Carulla","startedAt":20,
          "lines":[{"id":"leche","name":"Leche","category":"Lácteos","checked":false,"quantity":2}]},
         "history":[{"id":"FA97C6FA-1B0F-44E2-8B3E-F5AD243C4C17","store":"Costco","finishedAt":10,
          "lines":[{"id":"pan","name":"Pan","category":"Panadería","checked":true,"quantity":1}]}]}
        """
        try Data(old.utf8).write(to: url)
        let ledger = FilePurchaseLedgerStorage(url: url)
        let before = try ledger.load()
        XCTAssertTrue(before.references.isEmpty)
        XCTAssertEqual(before.history.first?.lines.first?.name, "Pan")
        XCTAssertEqual(before.draft?.lines.first?.quantity, 2)
        try ledger.save(before)
        XCTAssertEqual(try ledger.load(), before)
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
