import XCTest

/// In the demo account: Mark as Shipped sets a packed order's status through the account, then Leave Feedback rates
/// its buyer, starting from the default comment.
@MainActor
final class OrderStatusUITests: XCTestCase {
    func testShipThenLeaveFeedback() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launch()
        #if os(macOS)
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: 10) { app.typeKey("n", modifierFlags: .command) }
        #endif

        let orders = element(app, "Orders Received")
        #if os(iOS)
        if !orders.waitForExistence(timeout: 10) { app.navigationBars.buttons.element(boundBy: 0).tap() }
        #endif
        XCTAssertTrue(orders.waitForExistence(timeout: 30))
        press(orders)
        // The packed demo order.
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'lego_nl' OR value CONTAINS 'lego_nl'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60))
        #if os(macOS)
        row.doubleClick()
        #else
        row.tap()
        #endif

        let ship = app.buttons["Mark as Shipped"].firstMatch
        XCTAssertTrue(ship.waitForExistence(timeout: 15))
        press(ship)
        let leave = app.buttons["Leave Feedback…"].firstMatch
        XCTAssertTrue(leave.waitForExistence(timeout: 15), "shipped orders show their feedback")
        XCTAssertTrue(element(app, "Shipped").exists)

        press(leave)
        let send = app.buttons["Leave Feedback"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 10))
        press(send)
        XCTAssertTrue(element(app, "From You").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "Thank you for your order!").exists)
    }

    private func element(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@", text, text)).firstMatch
    }

    private func press(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }
}
