import XCTest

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
    func testCatalogListBoughtAndUndo() async {
        let app = launch()
        app.buttons["product-arandanos"].tap()
        tapTab("Mi lista", in: app)
        let row = app.buttons["shopping-arandanos"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.staticTexts["1 comprados"].waitForExistence(timeout: 10))
        app.buttons["undo"].tap()
        XCTAssertTrue(app.staticTexts["1 pendientes"].waitForExistence(timeout: 10))
    }
    func testDuoCatalogUsesTwoColumnsInRegularWidth() {
        let app = launch(extra: ["--catalog-regular"])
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
    func testPurchaseResumesThenSavesAndLeavesListUntouched() {
        let app = launch()
        app.buttons["product-arandanos"].tap()
        tapTab("Compras", in: app)
        app.buttons["purchase-new"].tap()
        app.buttons["purchase-start"].tap()
        XCTAssertTrue(app.staticTexts["Costco"].waitForExistence(timeout: 10))
        let row = app.buttons["purchase-check-arandanos"]
        XCTAssertTrue(row.exists)
        row.tap()
        app.terminate()
        // Resume the same demo files without the fresh-test reset flag.
        app.launchArguments = ["--demo"]
        app.launch()
        tapTab("Compras", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["purchase-finish"].isEnabled)
        app.buttons["purchase-finish"].tap()
        app.buttons["purchase-save"].tap()
        XCTAssertTrue(app.buttons["purchase-history-row"].waitForExistence(timeout: 10))
        app.buttons["purchase-stats"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["purchase-frequency-arandanos"].firstMatch.waitForExistence(timeout: 10))
        tapTab("Mi lista", in: app)
        XCTAssertTrue(app.staticTexts["1 pendientes"].waitForExistence(timeout: 10))
    }
    func testCarullaRemindersAreOptionalAndIndependent() {
        let app = launch()
        tapTab("Compras", in: app)
        app.buttons["carulla-reminders"].tap()
        let fruits = app.switches["carulla-toggle-tuesday"]
        let meats = app.switches["carulla-toggle-wednesday"]
        XCTAssertTrue(fruits.waitForExistence(timeout: 10))
        XCTAssertEqual(fruits.value as? String, "0")
        XCTAssertEqual(meats.value as? String, "0")
        let canTap = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fruits.isEnabled && fruits.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [canTap], timeout: 8), .completed, "El switch del martes no estaba listo.")
        // Tap the physical switch, not the middle of the settings row.
        fruits.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let isOn = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (fruits.value as? String) == "1"
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [isOn], timeout: 8), .completed, "Estado del martes: \(String(describing: fruits.value)).")
        XCTAssertEqual(meats.value as? String, "0")
        app.buttons["carulla-time-tuesday"].tap()
        XCTAssertTrue(app.buttons["carulla-time-save"].waitForExistence(timeout: 8))
        app.buttons["carulla-time-save"].tap()
    }
}
