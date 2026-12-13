import XCTest

final class TradingChartPineUITests: XCTestCase {
    func testRealPineRuntimeAndTradingChartOutput() {
        let app = XCUIApplication()
        app.launchArguments = ["-tradingchart-pine"]
        app.launch()
        let status = app.staticTexts["tc.pine.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 20))
        func evaluate(_ button: String) -> String {
            app.buttons[button].tap()
            let done = NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "done", "error")
            let expectation = XCTNSPredicateExpectation(predicate: done, object: status)
            XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 45), .completed)
            let result = status.label
            XCTAssertTrue(result.contains("done exact=true realTime=true missing=0"), result)
            XCTAssertFalse(result.contains("segments=0 "), result)
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = button + "-" + result
            screenshot.lifetime = .keepAlways
            add(screenshot)
            return result
        }
        let basic = evaluate("tc.pine.basic")
        XCTAssertTrue(basic.contains("histExact=true"), basic)
        // Relaunch to avoid passing the previous run's completed report.
        app.terminate()
        app.launch()
        XCTAssertTrue(status.waitForExistence(timeout: 20))
        let brt = evaluate("tc.pine.brt")
        XCTAssertFalse(brt.contains("colors=0 ") || brt.contains("colors=1 "), brt)
        XCTAssertFalse(brt.contains("signals=0 "), brt)
        XCTAssertTrue(brt.contains("tables=1 gradients=2 candles=1200 "), brt)
        XCTAssertFalse(brt.contains("labels=0 "), brt)
        XCTAssertFalse(brt.contains("markers=0 "), brt)
        XCTAssertTrue(brt.hasSuffix("pending="), brt)
    }
}
