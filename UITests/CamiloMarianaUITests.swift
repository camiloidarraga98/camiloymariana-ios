import XCTest
import UIKit

@MainActor final class CamiloMarianaUITests: XCTestCase {
    private func launch(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--uitesting"] + extra
        app.launch()
        XCTAssertTrue(app.staticTexts["demo-label"].waitForExistence(timeout: 10))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"),
                                            object: app.buttons["market-purchase"])
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        return app
    }
    private func tapTab(_ title: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        // iPhone Duo may put the native tab controls on an edge or expose them as a sidebar.
        let legacy = app.tabBars.buttons[title]
        if legacy.exists && legacy.isHittable {
            legacy.tap()
            return
        }
        let adaptive = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ OR identifier == %@", title, title))
        if let target = adaptive.allElementsBoundByIndex.first(where: { $0.isHittable }) {
            target.tap()
            return
        }
        XCTFail("No se pudo encontrar la pestaña \(title). Árbol demo: \(app.debugDescription)", file: file, line: line)
    }
    private func openCategory(_ key: String, in app: XCUIApplication) {
        let button = app.buttons["category-\(key)"]
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        if !button.isHittable { app.swipeUp() }
        button.tap()
    }
    // An accessibility label can exist even when its ink matches the background.
    // Check the center of the rendered button, excluding the symbol and corners.
    private func assertLegibleAction(_ button: XCUIElement, _ title: String,
                                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(button.waitForExistence(timeout: 10), file: file, line: line)
        XCTAssertTrue(button.label.contains(title), file: file, line: line)
        XCTAssertTrue(button.isEnabled, file: file, line: line)
        guard let image = button.screenshot().image.cgImage,
              let context = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: 4 * image.width,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else {
            return XCTFail("No se pudo medir el botón", file: file, line: line)
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        var ink = 0, background = 0
        for y in (image.height / 4)..<(3 * image.height / 4) {
            for x in (2 * image.width / 5)..<(3 * image.width / 5) {
                let i = 4 * (y * image.width + x)
                if data[i] > 210 && data[i + 1] > 210 && data[i + 2] > 210 { ink += 1 }
                if data[i] < 80 && data[i + 1] < 90 && data[i + 2] < 110 { background += 1 }
            }
        }
        XCTAssertGreaterThan(ink, 10, "Falta el texto claro en \(title)", file: file, line: line)
        XCTAssertGreaterThan(background, ink, "Falta el fondo oscuro en \(title)", file: file, line: line)
    }

    private func selectStore(_ store: String, in app: XCUIApplication) {
        let start = app.buttons["purchase-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        XCTAssertFalse(start.isEnabled)
        app.buttons[store].tap()
        XCTAssertTrue(start.isEnabled)
        start.tap()
        XCTAssertTrue(app.buttons["purchase-finish"].waitForExistence(timeout: 8))
    }

    private func showStock(in app: XCUIApplication) {
        let sections = app.segmentedControls["market-sections"]
        XCTAssertTrue(sections.waitForExistence(timeout: 8))
        if !sections.isHittable { app.swipeDown() }
        sections.buttons.element(boundBy: 1).tap()
    }

    func testMarketAndCartActionsHaveVisibleText() {
        let app = launch()
        let start = app.buttons["market-purchase"]
        assertLegibleAction(start, "Nueva compra")
        start.tap()
        selectStore("PriceSmart", in: app)
        let row = app.buttons["purchase-check-arandanos"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        if !row.isHittable { app.swipeUp() }
        row.tap()
        assertLegibleAction(app.buttons["purchase-finish"], "Finalizar")
    }

    func testSelectedStaysPendingUntilCheckoutThenEmptyAndUndo() {
        let app = launch()
        openCategory("0:0", in: app)
        let product = app.buttons["product-arandanos"]
        product.tap()
        selectStore("PriceSmart", in: app)
        tapTab("Mercado", in: app)
        XCTAssertTrue(product.waitForExistence(timeout: 8))
        XCTAssertEqual(product.value as? String, "En el carrito")
        tapTab("Compras", in: app)
        app.buttons["purchase-finish"].tap()
        savePurchase(in: app, store: "PriceSmart")
        tapTab("Mercado", in: app)
        XCTAssertFalse(product.exists)
        showStock(in: app)
        openCategory("0:0", in: app)
        XCTAssertTrue(product.waitForExistence(timeout: 8))
        XCTAssertEqual(product.value as? String, "En casa. Se acabó")
        product.tap()
        let undo = app.buttons["undo-empty"]
        XCTAssertTrue(undo.waitForExistence(timeout: 8))
        if !undo.isHittable { app.swipeDown() }
        undo.tap()
        openCategory("0:0", in: app)
        XCTAssertTrue(product.waitForExistence(timeout: 8))
        XCTAssertEqual(product.value as? String, "En casa. Se acabó")
        XCTAssertFalse(undo.exists)
    }

    func testDuoCatalogUsesTwoColumnsInRegularWidth() {
        let app = launch(extra: ["--catalog-regular"])
        openCategory("0:0", in: app)
        let first = app.buttons["product-arandanos"]
        let second = app.buttons["product-manzanas"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(second.exists)
        XCTAssertGreaterThan(second.frame.minX, first.frame.minX + 40)
        XCTAssertEqual(first.frame.midY, second.frame.midY, accuracy: 4)
        first.tap()
        XCTAssertTrue(app.buttons["purchase-start"].waitForExistence(timeout: 8))
    }
    func testDuoCatalogRetainsRowsInCompactAndAccessibilityWidths() {
        for arguments in [["--catalog-compact"], ["--catalog-regular", "--catalog-accessibility-text"]] {
            let app = launch(extra: arguments)
            openCategory("0:0", in: app)
            let first = app.buttons["product-arandanos"]
            let second = app.buttons["product-manzanas"]
            XCTAssertTrue(first.waitForExistence(timeout: 10))
            if !second.isHittable { app.swipeUp() }
            XCTAssertTrue(second.exists)
            XCTAssertGreaterThan(second.frame.midY, first.frame.midY + 20)
            XCTAssertEqual(first.frame.minX, second.frame.minX, accuracy: 4)
            app.terminate()
        }
    }
    func testSearchAndAisles() async {
        let app = launch()
        let search = app.searchFields.firstMatch
        search.tap(); search.typeText("limon")
        XCTAssertTrue(app.buttons["product-limon"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["product-arandanos"].exists)
        search.buttons.firstMatch.tap()
        app.buttons["aisle-Hogar"].tap()
        openCategory("1:0", in: app)
        XCTAssertTrue(app.buttons["product-jabon-manos"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["product-limon"].exists)
    }
    func testAddProductAndHideWithUndoInDemo() async {
        let app = launch()
        app.buttons["Añadir producto al catálogo"].tap()
        let name = app.textFields["product-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap(); name.typeText("Pera de prueba")
        app.buttons["submit-product"].tap()
        let search = app.searchFields.firstMatch
        let ready = expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: search)
        await fulfillment(of: [ready], timeout: 10)
        search.tap(); search.typeText("Pera de prueba")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Pera de prueba")).firstMatch.waitForExistence(timeout: 10))
        search.buttons.firstMatch.tap()
        search.typeText("arandanos")
        app.buttons["menu-arandanos"].tap()
        app.buttons["Quitar del catálogo"].tap()
        XCTAssertTrue(app.buttons["undo"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["product-arandanos"].exists)
        app.buttons["undo"].tap()
        XCTAssertTrue(app.buttons["product-arandanos"].waitForExistence(timeout: 10))
    }
    private func savePurchase(in app: XCUIApplication, store: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        let save = app.buttons["purchase-save"]
        save.tap()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: save)
        guard XCTWaiter.wait(for: [closed], timeout: 10) == .completed else {
            return XCTFail("La compra no se guardó. \(app.debugDescription)", file: file, line: line)
        }
        // SwiftUI loads history rows lazily on compact displays.
        let record = app.descendants(matching: .any).matching(identifier: "purchase-history-row").firstMatch
        if !record.waitForExistence(timeout: 2) || !record.isHittable { app.swipeUp() }
        guard record.waitForExistence(timeout: 8) else {
            return XCTFail("No apareció el historial. \(app.debugDescription)", file: file, line: line)
        }
        XCTAssertTrue(record.label.contains(store) || record.staticTexts[store].exists,
                      "La compra guardada no muestra \(store). \(record.debugDescription)", file: file, line: line)
    }

    func testPartialPriceSmartThenCarullaAndChoosePurchaseTime() {
        let app = launch()
        openCategory("0:0", in: app)
        app.buttons["product-arandanos"].tap()
        selectStore("PriceSmart", in: app)
        app.buttons["purchase-finish"].tap()
        app.buttons["purchase-custom-date"].tap()
        XCTAssertTrue(app.staticTexts["purchase-date-summary"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.datePickers.firstMatch.exists ||
                      app.descendants(matching: .any).matching(identifier: "purchase-date").firstMatch.exists,
                      "No se mostró el selector de fecha. \(app.debugDescription)")
        savePurchase(in: app, store: "PriceSmart")
        tapTab("Mercado", in: app)
        let start = app.buttons["market-purchase"]
        if !start.isHittable { app.swipeDown() }
        start.tap()
        selectStore("Carulla", in: app)
        let apples = app.buttons["purchase-check-manzanas"]
        XCTAssertTrue(apples.waitForExistence(timeout: 8))
        XCTAssertEqual(apples.value as? String, "Sin marcar")
        XCTAssertFalse(app.buttons["purchase-check-arandanos"].exists)
        XCTAssertFalse(app.buttons["purchase-finish"].isEnabled)
    }

    func testAssociateBarcodeThenRecognizeItInCart() {
        let app = launch()
        app.buttons["market-purchase"].tap()
        selectStore("Carulla", in: app)
        app.buttons["purchase-scan"].tap()
        func enterCode() {
            let number = app.textFields["barcode-number"]
            XCTAssertTrue(number.waitForExistence(timeout: 5))
            number.tap()
            number.typeText("4006381333931")
            app.buttons["barcode-search"].tap()
        }
        enterCode()
        let search = app.textFields["barcode-product-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("leche")
        app.buttons["barcode-product-leche"].tap()
        app.textFields["barcode-brand"].tap()
        app.textFields["barcode-brand"].typeText("Marca A")
        app.buttons["barcode-associate"].tap()
        XCTAssertTrue(app.staticTexts["barcode-done"].waitForExistence(timeout: 5))
        app.buttons["barcode-close"].tap()
        XCTAssertTrue(app.buttons["purchase-finish"].isEnabled)
        app.buttons["purchase-scan"].tap()
        enterCode()
        XCTAssertTrue(app.staticTexts["barcode-done"].waitForExistence(timeout: 5))
        app.buttons["barcode-close"].tap()
        XCTAssertTrue(app.buttons["purchase-finish"].isEnabled)
        app.buttons["purchase-finish"].tap()
        savePurchase(in: app, store: "Carulla")
        tapTab("Mercado", in: app)
        showStock(in: app)
        openCategory("0:2", in: app)
        XCTAssertTrue(app.buttons["product-leche"].waitForExistence(timeout: 5))
    }

    func testPurchaseResumesThenSavesAndKeepsStock() {
        let app = launch()
        app.buttons["market-purchase"].tap()
        selectStore("Costco", in: app)
        let row = app.buttons["purchase-check-arandanos"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        if !row.isHittable || row.frame.maxY > app.buttons["purchase-finish"].frame.minY { app.swipeUp() }
        row.tap()
        let marked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Marcado"), object: row)
        guard XCTWaiter.wait(for: [marked], timeout: 8) == .completed else {
            return XCTFail("No se marcó el producto antes de cerrar. \(app.debugDescription)")
        }
        app.terminate()
        // Resume the same demo files without the fresh-test reset flag.
        app.launchArguments = ["--demo"]
        app.launch()
        tapTab("Compras", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertEqual(row.value as? String, "Marcado")
        XCTAssertTrue(app.buttons["purchase-finish"].isEnabled)
        app.buttons["purchase-finish"].tap()
        savePurchase(in: app, store: "Costco")
        app.terminate()
        app.launch()
        showStock(in: app)
        openCategory("0:0", in: app)
        XCTAssertTrue(app.buttons["product-arandanos"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["product-manzanas"].exists)
    }

    func testCarullaRemindersAreOptionalAndIndependent() {
        let app = launch()
        tapTab("Compras", in: app)
        app.buttons["market-settings"].tap()
        app.buttons["carulla-reminders"].tap()
        let fruits = app.buttons["carulla-toggle-tuesday"]
        let meats = app.buttons["carulla-toggle-wednesday"]
        XCTAssertTrue(fruits.waitForExistence(timeout: 10))
        XCTAssertEqual(fruits.value as? String, "Desactivado")
        XCTAssertEqual(meats.value as? String, "Desactivado")
        let canTap = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fruits.isEnabled && fruits.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [canTap], timeout: 8), .completed, "El botón del martes no estaba listo.")
        fruits.tap()
        let isOn = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (fruits.value as? String) == "Activado"
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [isOn], timeout: 8), .completed, "Estado del martes: \(String(describing: fruits.value)).")
        XCTAssertEqual(meats.value as? String, "Desactivado")
        app.buttons["carulla-time-tuesday"].tap()
        XCTAssertTrue(app.buttons["carulla-time-save"].waitForExistence(timeout: 8))
        app.buttons["carulla-time-save"].tap()
    }
}
