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
            let bar = app.navigationBars["财经日历"]
            XCTAssertTrue(bar.exists && bar.buttons["BackButton"].isHittable)
            XCTAssertTrue(app.buttons["财经日历筛选与刷新"].isHittable)
            app.buttons[tab].tap()
            XCTAssertTrue(app.buttons[tab].isSelected)
            func drag(_ x: CGFloat, _ y: CGFloat, _ endX: CGFloat, _ endY: CGFloat) {
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: endX, dy: endY))
                start.press(forDuration: 0.02, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
            }
            drag(0.5, 0.75, 0.5, 0.45)
            XCTAssertTrue(title.exists, "Vertical scrolling must not return")
            app.swipeFromLeftEdge()
            let dismissed = title.waitForNonExistence(timeout: 8)
            print("CALENDAR_EDGE tab=\(tab) dismissed=\(dismissed) parent=\(more.isHittable)")
            XCTAssertTrue(dismissed, "Calendar edge return failed on \(tab)")
            XCTAssertTrue(more.waitForExistence(timeout: 8))
            XCTAssertTrue(more.isHittable)
            XCTAssertFalse(title.exists)
            // Keep the failure above. Start the next tab from home even
            // when the previous swipe left the calendar in front.
            if !dismissed || !more.isHittable { app.launch() }
        }
    }
}
