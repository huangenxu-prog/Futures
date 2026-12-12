import XCTest

final class AdaptiveLayoutUITests: XCTestCase {
    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testPortraitLandscapeAndReturn() {
        let device = XCUIDevice.shared
        device.orientation = .portrait
        defer { device.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive"]
        app.launch()
        let scope = app.buttons["切换行情列表"]
        XCTAssertTrue(scope.waitForExistence(timeout: 8))
        scope.tap()
        app.buttons["全部商品"].tap()
        let row = element("immersive.home.CZCE.SR", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 8) && row.isHittable)
        capture(app, "Home portrait")
        row.tap()
        let title = app.buttons["detail.contract.CZCE.SR"]
        let chart = element("vela.chart.surface", in: app)
        let viewport = app.staticTexts["vela.viewport"]
        let toggle = app.buttons["detail.action.toggle"]
        XCTAssertTrue(title.waitForExistence(timeout: 10) && title.isHittable)
        XCTAssertTrue(chart.waitForExistence(timeout: 15))
        let ready = NSPredicate { _, _ in
            guard viewport.exists else { return false }
            let parts = viewport.label.split(separator: ",").compactMap { Double($0) }
            return parts.count == 2 && parts[1] > parts[0]
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 15), .completed)
        XCTAssertTrue(toggle.isHittable)
        capture(app, "Chart portrait before rotation")
        for orientation in [UIDeviceOrientation.landscapeLeft, .landscapeRight, .portrait] {
            device.orientation = orientation
            let landscape = orientation != .portrait
            let correct = NSPredicate { _, _ in
                let f = app.frame
                return (f.width > f.height) == landscape && title.exists && title.isHittable && toggle.exists && toggle.isHittable
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: correct, object: nil)], timeout: 12), .completed)
            XCTAssertTrue(chart.exists)
            XCTAssertTrue(app.frame.insetBy(dx: -1, dy: -1).contains(title.frame))
            XCTAssertTrue(app.frame.insetBy(dx: -1, dy: -1).contains(toggle.frame))
            if landscape {
                XCTAssertLessThanOrEqual(toggle.frame.maxY, chart.frame.minY + 4, "Landscape action must stay outside the chart")
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 10), .completed)
            capture(app, "Chart " + String(describing: orientation))
        }
    }

    func testTradeLoginRequiresManualAction() {
        let app = XCUIApplication()
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive"]
        app.launch()
        let more = app.buttons["更多"]
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        more.tap()
        let trade = app.buttons["交易"]
        XCTAssertTrue(trade.waitForExistence(timeout: 5))
        trade.tap()
        let login = app.buttons["重新连接"]
        XCTAssertTrue(login.waitForExistence(timeout: 8))
        XCTAssertTrue(login.isHittable)
        XCTAssertTrue(app.staticTexts["交易账户未连接"].exists)
        capture(app, "Manual login")
    }
}
