import AppIntentsTesting
import XCTest

/// Siri and Apple Intelligence resolve "this inventory" / "this order" to the shown one: the inventory and
/// order pages annotate their entity. Runs against the throwaway demo library and account (`-screenshotMode`).
@MainActor
final class OnScreenEntityUITests: XCTestCase {
    private let app = XCUIApplication()
    private let definitions = IntentDefinitions(bundleIdentifier: "com.256arts.brickhub")

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-screenshotMode"]
        app.launch()
        #if os(macOS)
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: 10) { app.typeKey("n", modifierFlags: .command) }
        #endif
    }

    func testShownInventoryIsAnnotated() async throws {
        let inventory = text("Bulk Plates")
        #if os(iOS)
        // iPhone opens on the featured inventory: back to the sidebar.
        if !inventory.waitForExistence(timeout: 10) { app.navigationBars.buttons.element(boundBy: 0).tap() }
        #endif
        XCTAssertTrue(inventory.waitForExistence(timeout: 30), "the Bulk Plates sidebar item")
        press(inventory)
        XCTAssertTrue(app.descendants(matching: .any)["Lots"].waitForExistence(timeout: 30), "the lots")

        let annotations = try await viewAnnotations("InventoryEntity")
        let titles: [String] = try annotations.map { try $0.entity.title }
        XCTAssertEqual(titles, ["Bulk Plates"])
    }

    func testShownOrderIsAnnotated() async throws {
        let orders = text("Orders Received")
        #if os(iOS)
        // iPhone opens on the featured inventory: back to the sidebar.
        if !orders.waitForExistence(timeout: 10) { app.navigationBars.buttons.element(boundBy: 0).tap() }
        #endif
        XCTAssertTrue(orders.waitForExistence(timeout: 30))
        press(orders)
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'modular_mike' OR value CONTAINS 'modular_mike'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60))
        #if os(macOS)
        row.doubleClick()
        #else
        row.tap()
        #endif

        // The order page annotates its order once it shows.
        var annotations: [ViewAnnotation] = []
        for _ in 0 ..< 30 where annotations.isEmpty {
            annotations = try await viewAnnotations("OrderEntity")
            if annotations.isEmpty { try await Task.sleep(for: .seconds(1)) }
        }
        XCTAssertEqual(annotations.map(\.entity.identifier.instanceIdentifier), ["31800391"])
        let order = try XCTUnwrap(annotations.first)
        let buyer: String = try order.entity.otherParty
        XCTAssertEqual(buyer, "modular_mike")
    }

    /// The entity's on-screen annotations. Some OS builds (the iOS simulator) refuse to report them.
    private func viewAnnotations(_ entity: String) async throws -> [ViewAnnotation] {
        do {
            return try await definitions.entities[entity].viewAnnotations()
        } catch where "\(error)".contains("needsInternalBuild") {
            throw XCTSkip("This OS build doesn’t report view annotations: \(error)")
        }
    }

    private func press(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }

    /// Text as SwiftUI exposes it: the label on iOS, the value on macOS.
    private func text(_ string: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@ OR title == %@", string, string, string))
            .element(boundBy: 0)
    }
}
