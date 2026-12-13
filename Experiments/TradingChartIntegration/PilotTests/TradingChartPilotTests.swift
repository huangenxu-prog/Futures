import XCTest

final class TradingChartPilotTests: XCTestCase {
    func testSessionAxisAndPriceDomain() {
        let app = XCUIApplication()
        app.launch()
        let count = app.staticTexts["tc.count"]
        XCTAssertTrue(count.waitForExistence(timeout: 20))
        XCTAssertEqual(count.label, "count=240")
        @discardableResult
        func check(_ stage: String) -> String {
            Thread.sleep(forTimeInterval: 2)
            app.buttons["tc.probe"].tap()
            let value = app.staticTexts["tc.report"].label
            XCTAssertTrue(value.contains("slots=true reversible=true covered=true"), "\(stage): \(value)")
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "\(stage)-\(value)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            return value
        }
        check("initial")
        app.buttons["tc.zoom"].tap()
        check("zoomed")
        app.buttons["tc.older"].tap()
        let older = check("older")
        app.buttons["tc.resize"].tap()
        let narrow = check("resized-narrow")
        XCTAssertEqual(older.components(separatedBy: "anchor=").last, narrow.components(separatedBy: "anchor=").last, "Historical anchor drifted on width change")
        app.buttons["tc.resize"].tap()
        let wide = check("resized-wide")
        XCTAssertEqual(older.components(separatedBy: "anchor=").last, wide.components(separatedBy: "anchor=").last, "Historical anchor drifted after restoring width")
        app.buttons["tc.prepend"].tap()
        XCTAssertEqual(count.label, "count=300")
        check("prepended")
        app.buttons["tc.latest"].tap()
        check("latest")
        app.buttons["tc.studies"].tap()
        let studies = app.staticTexts["tc.report"].label
        XCTAssertTrue(studies.contains("studies=5 exact=true calculated=true preserved=true filtered=true"), studies)
    }
}
