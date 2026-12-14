import XCTest

/// Orders open on To Do; Pick opens the order's lots in pick mode, and pick progress outlives the app:
/// a lot picked on one launch is still picked after relaunching. Runs against the offline demo
/// account (`-screenshotMode`; `-keepPickProgress` keeps the first launch's progress).
@MainActor
final class PickProgressUITests: XCTestCase {
    func testPickedLotSurvivesRelaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        launch(app)

        openPaidOrder(app)
        let pick = app.buttons["Pick"].firstMatch
        XCTAssertTrue(pick.waitForExistence(timeout: 30), "the order page's Pick button")
        press(pick)

        let lot = pickButton(app, 0)
        XCTAssertTrue(lot.waitForExistence(timeout: 30), "the order's lots in pick mode")
        XCTAssertEqual(lot.value as? String, "Not Picked")
        #if os(iOS)
        // iPad's table in the order's narrow column opens scrolled past its leading Picked column: pick from cards.
        let usesCards = !lot.isHittable
        if usesCards { setViewMode(app, "Cards") }
        #endif
        press(lot)
        XCTAssertTrue(waitForValue(lot, "Picked"), "the lot is picked")
        XCTAssertTrue(text(app, "1 of 7 lots picked").waitForExistence(timeout: 5), "the pick progress bar")
        attachScreenshot(app, "Order Picking")
        #if os(iOS)
        if usesCards { setViewMode(app, "Table") }
        #endif
        // Back to the order's page.
        press(app.buttons.matching(NSPredicate(format: "identifier == 'BackButton' OR label == 'Back'")).firstMatch)
        let orderLot = app.descendants(matching: .any)["orderLot.0"].firstMatch
        XCTAssertTrue(waitForValue(orderLot, "Picked"), "the order's page shows the lot picked")

        app.terminate()
        app.launchArguments = ["-screenshotMode", "-keepPickProgress"]
        launch(app)

        openPaidOrder(app)
        let relaunchedLot = app.descendants(matching: .any)["orderLot.0"].firstMatch
        XCTAssertTrue(relaunchedLot.waitForExistence(timeout: 30), "the order's lots after relaunch")
        XCTAssertTrue(waitForValue(relaunchedLot, "Picked"), "the lot is still picked after relaunch")
        XCTAssertEqual(app.descendants(matching: .any)["orderLot.1"].firstMatch.value as? String, "Not Picked")
    }

    private func launch(_ app: XCUIApplication) {
        app.launch()
        #if os(macOS)
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: 10) { app.typeKey("n", modifierFlags: .command) }
        #endif
    }

    /// Orders Received → To Do → the demo account's paid order (to pick).
    private func openPaidOrder(_ app: XCUIApplication) {
        let orders = text(app, "Orders Received")
        #if os(iOS)
        // iPhone opens on the featured inventory: back to the sidebar.
        if !orders.waitForExistence(timeout: 10) { app.navigationBars.buttons.element(boundBy: 0).tap() }
        #endif
        XCTAssertTrue(orders.waitForExistence(timeout: 30), "the Orders Received sidebar item")
        press(orders)
        let toDo = app.buttons["To Do"].firstMatch
        if toDo.waitForExistence(timeout: 10) { press(toDo) }
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'modular_mike' OR value CONTAINS 'modular_mike'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the paid order under To Pick")
        attachScreenshot(app, "To Do")
        #if os(macOS)
        row.doubleClick() // Opens, like the app's other lists; a click selects.
        #else
        row.tap()
        #endif
    }

    /// View > Table or Cards from the toolbar (the view mode is an app setting).
    private func setViewMode(_ app: XCUIApplication, _ mode: String) {
        press(app.buttons["View"].firstMatch)
        let item = app.buttons[mode].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "\(mode) in the View menu")
        press(item)
    }

    /// A lot's All Picked button. iPad's table also gives the cell around it the button's identifier.
    private func pickButton(_ app: XCUIApplication, _ index: Int) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == 'All Picked'", "pickLot.\(index)")).firstMatch
    }

    private func attachScreenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func waitForValue(_ element: XCUIElement, _ value: String) -> Bool {
        let predicate = NSPredicate(format: "value == %@", value)
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)], timeout: 10) == .completed
    }

    /// Text as SwiftUI exposes it: the label on iOS, the value on macOS.
    private func text(_ app: XCUIApplication, _ string: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@", string, string)).element(boundBy: 0)
    }

    private func press(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }
}
