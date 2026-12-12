import XCTest
import UIKit

@MainActor final class CamiloMarianaUITests: XCTestCase {
    private func launch(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--uitesting"] + extra
        app.launch()
        XCTAssertTrue(app.staticTexts["demo-label"].waitForExistence(timeout: 10))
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

    func testEmptyListAndCartActionsHaveVisibleText() {
        let app = launch()
        tapTab("Mi lista", in: app)
        let browse = app.buttons["list-browse"]
        assertLegibleAction(browse, "Ir al catálogo")
        browse.tap()
        openCategory("0:0", in: app)
        app.buttons["product-arandanos"].tap()
        tapTab("Compras", in: app)
        app.buttons["purchase-new"].tap()
        app.buttons["purchase-start"].tap()
        XCTAssertTrue(app.buttons["purchase-finish"].waitForExistence(timeout: 10))
        assertLegibleAction(app.buttons["purchase-import"], "Importar de Mi lista")
        app.buttons["purchase-import"].tap()
        XCTAssertTrue(app.buttons["import-confirm"].waitForExistence(timeout: 10))
    }
    func testCardAndRowLayoutsShowTheSameSelection() {
        let app = launch()
        openCategory("0:0", in: app)
        app.buttons["product-arandanos"].tap()
        app.buttons["browse-categories"].tap()
        let fruit = app.buttons["category-0:0"]
        XCTAssertTrue(fruit.waitForExistence(timeout: 5))
        XCTAssertEqual(fruit.value as? String, "4 productos, 1 en la lista")
        app.buttons["catalog-layout"].tap()
        let berries = app.buttons["product-arandanos"]
        XCTAssertTrue(berries.waitForExistence(timeout: 5))
        XCTAssertTrue(berries.label.contains("retirar de mi lista"))
        app.buttons["catalog-basket"].tap()
        XCTAssertTrue(app.buttons["shopping-arandanos"].waitForExistence(timeout: 5))
    }
    func testCatalogListBoughtAndUndo() async {
        let app = launch()
        openCategory("0:0", in: app)
        app.buttons["product-arandanos"].tap()
        tapTab("Mi lista", in: app)
        let row = app.buttons["shopping-arandanos"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.staticTexts["1 comprado"].waitForExistence(timeout: 10))
        app.buttons["undo"].tap()
        XCTAssertTrue(app.staticTexts["1 pendiente"].waitForExistence(timeout: 10))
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
        tapTab("Mi lista", in: app)
        XCTAssertTrue(app.buttons["shopping-arandanos"].waitForExistence(timeout: 10))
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
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Pera de prueba, añadir")).firstMatch.waitForExistence(timeout: 10))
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

    func testImportOnlyBoughtItemsAndChoosePurchaseTime() {
        let app = launch()
        openCategory("0:0", in: app)
        app.buttons["product-arandanos"].tap()
        app.buttons["product-manzanas"].tap()
        tapTab("Mi lista", in: app)
        app.buttons["shopping-arandanos"].tap()
        app.buttons["list-import"].tap()
        let bought = app.buttons["import-item-arandanos"]
        XCTAssertTrue(bought.waitForExistence(timeout: 5))
        XCTAssertTrue(bought.isSelected)
        XCTAssertFalse(app.buttons["import-item-manzanas"].isSelected)
        app.buttons["import-store"].tap()
        app.buttons["Carulla"].tap()
        app.buttons["import-confirm"].tap()
        XCTAssertTrue(app.staticTexts["Carulla"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["purchase-check-arandanos"].value as? String, "Marcado")
        XCTAssertFalse(app.buttons["purchase-check-manzanas"].exists)
        app.buttons["purchase-finish"].tap()
        app.buttons["purchase-custom-date"].tap()
        XCTAssertTrue(app.staticTexts["purchase-date-summary"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.datePickers.firstMatch.exists ||
                      app.descendants(matching: .any).matching(identifier: "purchase-date").firstMatch.exists,
                      "No se mostró el selector de fecha. \(app.debugDescription)")
        savePurchase(in: app, store: "Carulla")
        tapTab("Mi lista", in: app)
        XCTAssertTrue(app.staticTexts["1 comprado"].exists)
        XCTAssertTrue(app.staticTexts["1 pendiente"].exists)
    }

    func testAssociateBarcodeThenRecognizeItInCart() {
        let app = launch()
        openCategory("0:2", in: app)
        app.buttons["product-leche"].tap()
        tapTab("Mi lista", in: app)
        app.buttons["list-scan"].tap()
        func enterCode() {
            let number = app.textFields["barcode-number"]
            XCTAssertTrue(number.waitForExistence(timeout: 5))
            number.tap()
            number.typeText("4006381333931")
            app.buttons["barcode-search"].tap()
        }
        enterCode()
        app.buttons["barcode-product-leche"].tap()
        app.textFields["barcode-brand"].tap()
        app.textFields["barcode-brand"].typeText("Marca A")
        app.buttons["barcode-associate"].tap()
        XCTAssertTrue(app.staticTexts["barcode-done"].waitForExistence(timeout: 5))
        app.buttons["barcode-close"].tap()
        XCTAssertTrue(app.staticTexts["1 comprado"].waitForExistence(timeout: 5))
        tapTab("Compras", in: app)
        app.buttons["purchase-new"].tap()
        app.buttons["purchase-start"].tap()
        app.buttons["purchase-scan"].tap()
        enterCode()
        XCTAssertTrue(app.staticTexts["barcode-done"].waitForExistence(timeout: 5))
        app.buttons["barcode-close"].tap()
        XCTAssertTrue(app.buttons["purchase-check-leche"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["purchase-check-leche"].value as? String, "Marcado")
        XCTAssertTrue(app.buttons["purchase-finish"].isEnabled)
    }

    func testPurchaseResumesThenSavesAndLeavesListUntouched() {
        let app = launch()
        openCategory("0:0", in: app)
        app.buttons["product-arandanos"].tap()
        tapTab("Compras", in: app)
        app.buttons["purchase-new"].tap()
        app.buttons["purchase-start"].tap()
        XCTAssertTrue(app.staticTexts["Costco"].waitForExistence(timeout: 10))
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
        app.buttons["purchase-stats"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["purchase-frequency-arandanos"].firstMatch.waitForExistence(timeout: 10))
        tapTab("Mi lista", in: app)
        XCTAssertTrue(app.staticTexts["1 pendiente"].waitForExistence(timeout: 10))
    }
    func testCarullaRemindersAreOptionalAndIndependent() {
        let app = launch()
        tapTab("Compras", in: app)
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
