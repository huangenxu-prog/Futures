import XCTest

final class PilotUITests: XCTestCase {
    func testNativeChartLiveFeedAndViewport() {
        let app = XCUIApplication()
        app.launch()
        let count = app.staticTexts["pilot.count"]
        XCTAssertTrue(count.waitForExistence(timeout: 15))
        XCTAssertTrue(count.label.contains("count=200"))
        let probe = app.buttons["pilot.probe"]
        let viewport = app.staticTexts["pilot.viewport"]
        func readViewport() -> String {
            probe.tap()
            return viewport.label
        }
        app.buttons["pilot.anchor"].tap()
        let initial = readViewport()
        XCTAssertTrue(initial.contains(":"))
        app.buttons["pilot.tail"].tap()
        XCTAssertEqual(count.label, "count=200 last=3227", "Actual feed probe: \(count.label)")
        XCTAssertEqual(readViewport(), initial)
        app.buttons["pilot.rollover"].tap()
        XCTAssertTrue(count.label.contains("count=201"))
        XCTAssertEqual(readViewport(), initial)
        app.buttons["pilot.history"].tap()
        XCTAssertTrue(count.label.contains("count=251"))
        XCTAssertEqual(readViewport(), initial)
        app.buttons["pilot.zoomOut"].tap()
        let zoomed = readViewport()
        XCTAssertNotEqual(zoomed, initial)
    }
}
