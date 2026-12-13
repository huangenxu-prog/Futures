import XCTest

final class TradingChartPilotTests: XCTestCase {
    func testSessionAxisAndPriceDomain() {
        let app = XCUIApplication()
        app.launch()
        let count = app.staticTexts["tc.count"]
        XCTAssertTrue(count.waitForExistence(timeout: 20))
        XCTAssertEqual(count.label, "count=240")
        func check(_ stage: String) {
            Thread.sleep(forTimeInterval: 2)
            app.buttons["tc.probe"].tap()
            let value = app.staticTexts["tc.report"].label
            XCTAssertTrue(value.contains("slots=true reversible=true covered=true"), "\(stage): \(value)")
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "\(stage)-\(value)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
        }
        check("initial")
        app.buttons["tc.zoom"].tap()
        check("zoomed")
        app.buttons["tc.older"].tap()
        check("older")
        app.buttons["tc.prepend"].tap()
        XCTAssertEqual(count.label, "count=300")
        check("prepended")
        app.buttons["tc.latest"].tap()
        check("latest")
    }
}
