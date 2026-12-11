import XCTest

final class FinancialCalendarUITests: XCTestCase {
    func testCalendarEdgeReturnOnAllTabs() {
        let app = XCUIApplication()
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive"]
        app.launch()
        let more = app.buttons["更多"]
        for tab in ["经济数据", "产业报告", "交易假期"] {
            XCTAssertTrue(more.waitForExistence(timeout: 8))
            more.tap()
            let entry = app.buttons["财经日历"]
            XCTAssertTrue(entry.waitForExistence(timeout: 5))
            entry.tap()
            let title = app.staticTexts["财经日历"]
            XCTAssertTrue(title.waitForExistence(timeout: 5))
            app.buttons[tab].tap()
            func drag(_ x: CGFloat, _ y: CGFloat, _ endX: CGFloat, _ endY: CGFloat) {
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: endX, dy: endY))
                start.press(forDuration: 0.02, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
            }
            drag(0.5, 0.75, 0.5, 0.45)
            XCTAssertTrue(title.exists, "Vertical scrolling must not return")
            drag(0.01, 0.5, 0.65, 0.5)
            XCTAssertTrue(more.waitForExistence(timeout: 8))
            XCTAssertTrue(more.isHittable)
            XCTAssertFalse(title.exists)
        }
    }
}
