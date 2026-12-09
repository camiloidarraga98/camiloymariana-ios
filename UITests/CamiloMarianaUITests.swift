import XCTest

@MainActor final class CamiloMarianaUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--uitesting"]
        app.launch()
        XCTAssertTrue(app.staticTexts["demo-label"].waitForExistence(timeout: 10))
        return app
    }
    func testCatalogListBoughtAndUndo() async {
        let app = launch()
        app.buttons["product-arandanos"].tap()
        app.tabBars.buttons["Mi lista"].tap()
        let row = app.buttons["shopping-arandanos"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.staticTexts["1 comprados"].waitForExistence(timeout: 10))
        app.buttons["undo"].tap()
        XCTAssertTrue(app.staticTexts["1 pendientes"].waitForExistence(timeout: 10))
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
}
