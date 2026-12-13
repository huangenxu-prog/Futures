import XCTest

final class TradingChartFeedUITests: XCTestCase {
    func testCurrentSDKFeedAndInternalGapRemapping() {
        let app = XCUIApplication()
        app.launchArguments = ["-tradingchart-feed"]
        app.launch()
        let report = app.staticTexts["tc.feed.report"]
        XCTAssertTrue(report.waitForExistence(timeout: 20))
        app.buttons["tc.feed.exercise"].tap()
        let value = report.label
        XCTAssertTrue(value.contains("initial=true tail=true prepend=true append=true moved=true drawing=true scroll=true actual=true detach=true"), value)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "feed-lifecycle-" + value
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
