import Foundation
import XCTest
@testable import MercadoCore

private actor PurchaseServer: PurchaseSyncAPI {
    private var state = PurchaseSnapshot(revision: 0, ledger: PurchaseLedger())
    private var loseReply = false
    private(set) var writes = 0
    func dropNextReply() { loseReply = true }
    func fetchPurchases() -> PurchaseSnapshot { state }
    func savePurchases(_ next: PurchaseLedger, replacing base: PurchaseSnapshot) throws -> PurchaseSnapshot {
        guard base.revision == state.revision else { throw CatalogError.http(409) }
        writes += 1
        state = PurchaseSnapshot(revision: state.revision + 1, ledger: next)
        if loseReply { loseReply = false; throw URLError(.timedOut) }
        return state
    }
}

@MainActor private final class PriorPurchases: PurchaseLedgerStorage {
    var saved = PurchaseLedger()
    func load() -> PurchaseLedger { saved }
    func save(_ ledger: PurchaseLedger) { saved = ledger }
}

final class PurchaseSyncTests: XCTestCase {
    private let milk = ShoppingEntry(product: Product(id: "milk", name: "Leche"), category: "Lácteos")
    private let rice = ShoppingEntry(product: Product(id: "rice", name: "Arroz"), category: "Despensa")

    @MainActor func testTwoDevicesMergeSeparateLinesAndSaveReceiptExactlyOnce() async throws {
        let server = PurchaseServer()
        let a = PurchaseStore(storage: PriorPurchases(), remote: server)
        let b = PurchaseStore(storage: PriorPurchases(), remote: server)
        await a.refresh()
        XCTAssertTrue(a.start(store: "Carulla", entries: [milk, rice]))
        await a.waitForSync()
        await b.refresh()
        a.toggleChecked(id: "milk")
        await a.waitForSync()
        b.toggleChecked(id: "rice")
        await b.waitForSync()
        XCTAssertTrue(b.ledger.draft?.lines.allSatisfy(\.checked) == true)
        await server.dropNextReply()
        let date = Date(timeIntervalSince1970: 1720000000)
        XCTAssertTrue(b.finish(receipt: PurchaseReceipt("521.50", currency: .usd), now: date))
        await b.waitForSync()
        XCTAssertNil(b.error)
        let writes = await server.writes
        XCTAssertEqual(writes, 4)
        await a.refresh()
        XCTAssertNil(a.ledger.draft)
        XCTAssertEqual(a.ledger.history.count, 1)
        XCTAssertEqual(a.ledger.history.first?.finishedAt, date)
        XCTAssertEqual(a.ledger.history.first?.receipt?.amount, Decimal(string: "521.50"))
        XCTAssertEqual(a.ledger, b.ledger)
    }

    @MainActor func testConflictsDoNotReopenOrOverwriteAnotherCart() async {
        let server = PurchaseServer()
        let a = PurchaseStore(storage: PriorPurchases(), remote: server)
        let b = PurchaseStore(storage: PriorPurchases(), remote: server)
        await a.refresh()
        XCTAssertTrue(a.start(store: "Costco", entries: [milk]))
        await a.waitForSync()
        await b.refresh()
        a.setQuantity(id: "milk", quantity: 3)
        await a.waitForSync()
        b.setQuantity(id: "milk", quantity: 9)
        await b.waitForSync()
        XCTAssertNotNil(b.error)
        XCTAssertEqual(b.ledger.draft?.lines.first?.quantity, 3)
        a.toggleChecked(id: "milk")
        XCTAssertTrue(a.finish())
        await a.waitForSync()
        b.setQuantity(id: "milk", quantity: 4)
        await b.waitForSync()
        XCTAssertNil(b.ledger.draft)
        XCTAssertEqual(b.ledger.history, a.ledger.history)
    }

    @MainActor func testOldPurchasesAndBarcodesAreOptInAndNeverDuplicated() async throws {
        let local = PriorPurchases()
        let old = PurchaseStore(storage: local)
        XCTAssertTrue(old.start(store: "Éxito", entries: [milk]))
        let code = try XCTUnwrap(RetailBarcode("4006381333931"))
        let ref = try XCTUnwrap(ProductReference(barcode: code, product: Product(id: "milk", name: "Leche"), brand: "A"))
        XCTAssertTrue(old.scan(ref, entry: milk))
        XCTAssertTrue(old.finish())
        let server = PurchaseServer()
        let a = PurchaseStore(storage: local, remote: server)
        await a.refresh()
        XCTAssertTrue(a.ledger.history.isEmpty)
        XCTAssertTrue(a.hasPrevious)
        let initialWrites = await server.writes
        XCTAssertEqual(initialWrites, 0)
        a.importPrevious()
        await a.waitForSync()
        let b = PurchaseStore(storage: local, remote: server)
        await b.refresh()
        XCTAssertFalse(b.hasPrevious)
        b.importPrevious()
        await b.waitForSync()
        XCTAssertEqual(b.ledger, local.saved)
        XCTAssertEqual(b.reference(for: code), ref)
        let writes = await server.writes
        XCTAssertEqual(writes, 1)
        guard case .purchases = try MarketEvent(data: Data(#"{"type":"purchases"}"#.utf8)) else { return XCTFail() }
    }
}
