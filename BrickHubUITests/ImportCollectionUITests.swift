import XCTest

/// The sidebar's collection importer opens and dismisses without importing anything.
@MainActor
final class ImportCollectionUITests: XCTestCase {
    func testOpenAndCancelCollectionImport() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launch()

        let more: XCUIElement
        let importCollection: XCUIElement
        #if os(macOS)
        app.activate()
        if !app.windows.element(boundBy: 0).waitForExistence(timeout: 10) { app.typeKey("n", modifierFlags: .command) }
        if !app.outlines["Sidebar"].exists {
            app.menuBars.menuBarItems["View"].click()
            let showSidebar = app.menuBars.menuItems["Show Sidebar"]
            if showSidebar.exists { showSidebar.click() } else { app.typeKey(.escape, modifierFlags: []) }
        }
        more = app.toolbars.descendants(matching: .any).matching(identifier: "More").element(boundBy: 0)
        importCollection = app.menuItems.matching(NSPredicate(format: "title == %@", "Import Collection…")).element(boundBy: 0)
        #else
        let settings = app.buttons["Settings"]
        if !settings.isHittable {
            let back = app.buttons["BackButton"]
            if back.waitForExistence(timeout: 5) { back.tap() }
        }
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "the Settings button in the sidebar")
        more = app.buttons.matching(NSPredicate(format: "label == 'More' AND identifier != 'TopOverflowBarButtonItem'")).element(boundBy: 0)
        let overflow = app.buttons["TopOverflowBarButtonItem"]
        if !more.exists, overflow.exists { overflow.tap() }
        importCollection = app.buttons["Import Collection…"]
        #endif

        XCTAssertTrue(more.waitForExistence(timeout: 10), "the sidebar's More menu")
        press(more)
        XCTAssertTrue(importCollection.waitForExistence(timeout: 5), "Import Collection in the More menu")
        press(importCollection)

        let chooseFile = app.buttons["Choose File…"]
        XCTAssertTrue(chooseFile.waitForExistence(timeout: 5), "the Import Collection sheet opens")
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.isHittable, "the sheet can be cancelled")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Import Collection"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        press(cancel)
        XCTAssertTrue(chooseFile.waitForNonExistence(timeout: 5), "Cancel dismisses the sheet")
        XCTAssertEqual(app.state, .runningForeground)
    }

    private func press(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }
}
