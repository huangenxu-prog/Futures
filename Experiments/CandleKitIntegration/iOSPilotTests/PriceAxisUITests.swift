import XCTest

final class PriceAxisUITests: XCTestCase {
    func testUnmodifiedCandleKitWithDirectCandles() {
        exercise(direct: true)
    }

    func testUnmodifiedCandleKitWithSDKAdapter() {
        exercise(direct: false)
    }

    private func exercise(direct: Bool) {
        let app = XCUIApplication()
        app.launchArguments = ["-price-axis-fixture"] + (direct ? ["-price-axis-direct"] : [])
        app.launch()
        let count = app.staticTexts["axis.count"]
        XCTAssertTrue(count.waitForExistence(timeout: 15))
        XCTAssertEqual(count.label, "count=360")
        let probe = app.buttons["axis.probe"]
        let report = app.staticTexts["axis.report"]

        func check(_ stage: String, automatic: Bool = true) {
            // Wait for a stable frame rather than sampling in the intentional scroll freeze.
            Thread.sleep(forTimeInterval: 2)
            probe.tap()
            let value = report.label
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "\(direct ? "direct" : "adapter")-\(stage)-\(value)"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTAssertTrue(value.contains(automatic ? "mode=auto" : "mode=manual"), value)
            if automatic {
                XCTAssertTrue(value.contains("covered=true padded=true"), "\(stage): \(value)")
            } else {
                XCTAssertTrue(value.contains("covered=false"), "Manual negative control: \(value)")
            }
        }
        check("initial")
        app.buttons["axis.zoom"].tap()
        check("zoomed")
        app.buttons["axis.older"].tap()
        check("older-high-regime")
        app.buttons["axis.latest"].tap()
        check("latest")
        app.buttons["axis.manual"].tap()
        check("manual-negative-control", automatic: false)
        app.buttons["axis.auto"].tap()
        check("reset-auto")
        let plot = app.descendants(matching: .any)["axis.plot"].firstMatch
        XCTAssertTrue(plot.exists)
        let start = plot.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
        let end = plot.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)
        check("after-native-pan")
    }
}
