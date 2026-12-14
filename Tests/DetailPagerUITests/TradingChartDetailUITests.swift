import XCTest

final class TradingChartDetailUITests: XCTestCase {
    func testActualDetailUsesOfficialNativeViewport() {
        let app = XCUIApplication()
        app.launchArguments = ["-detail-pager-ui-test", "-qihui.chart.engine.v1", "tradingchart", "-tradingchart-formula-probe"]
        app.launch()
        app.buttons["全部品种"].tap()
        let cell = app.cells.element(boundBy: 0)
        XCTAssertTrue(cell.waitForExistence(timeout: 8))
        cell.coordinate(withNormalizedOffset: CGVector(dx: 0.19, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["detail.contract.DCE.m"].waitForExistence(timeout: 12))
        let probe = app.descendants(matching: .any).matching(identifier: "tradingchart.detail.viewport").firstMatch
        let ready = NSPredicate { _, _ in
            guard probe.exists else { return false }
            let parts = probe.label.split(separator: " ")
            guard parts.count == 2, parts[0].hasPrefix("count="),
                let count = Int(parts[0].dropFirst(6)), count > 1 else { return false }
            let dates = parts[1].split(separator: ":").compactMap { Int64($0) }
            return dates.count == 2 && dates[1] > dates[0]
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 15), .completed)
        let pine = app.staticTexts["tradingchart.detail.pine"]
        let published = NSPredicate { _, _ in pine.exists && pine.label == "pine=1" }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: published, object: nil)], timeout: 20), .completed, "Real PineTS result must enter the native indicator list")
        XCTAssertFalse(app.staticTexts["vela.viewport"].exists)
    }

    func testActualDetailDrawsBRT() throws {
        let app = XCUIApplication()
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "uptrick-brt", withExtension: "pine"))
        app.launchArguments = ["-detail-pager-ui-test", "-qihui.chart.engine.v1", "tradingchart", "-tradingchart-formula-probe"]
        app.launchEnvironment["QIHUI_TEST_PINE_SOURCE"] = try String(contentsOf: fixture, encoding: .utf8)
        app.launch()
        app.buttons["全部品种"].tap()
        let cell = app.cells.element(boundBy: 0)
        XCTAssertTrue(cell.waitForExistence(timeout: 8))
        cell.coordinate(withNormalizedOffset: CGVector(dx: 0.19, dy: 0.5)).tap()
        let visual = app.staticTexts["tradingchart.detail.visual"]
        let published = NSPredicate { _, _ in visual.exists && visual.label.hasPrefix("tables=1 gradients=2 candles=") && visual.label.hasSuffix("pending=") }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: published, object: nil)], timeout: 30)
        XCTAssertEqual(result, .completed, "BRT actual output: \(visual.exists ? visual.label : "missing")")
        XCTAssertFalse(visual.label.contains("candles=0 "), visual.label)
        XCTAssertFalse(visual.label.contains("labels=0 "), visual.label)
        XCTAssertFalse(visual.label.contains("markers=0 "), visual.label)
        let evidence = XCTAttachment(screenshot: app.screenshot())
        evidence.name = "TradingChart Actual App BRT"
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    func testNativeChartZoomPagingAndEdgeReturn() {
        let app = XCUIApplication()
        app.launchArguments = ["-detail-pager-ui-test", "-qihui.chart.engine.v1", "tradingchart", "-tradingchart-gesture-probe"]
        app.launch()
        app.buttons["全部品种"].tap()
        let cell = app.cells.element(boundBy: 0)
        XCTAssertTrue(cell.waitForExistence(timeout: 8))
        cell.coordinate(withNormalizedOffset: CGVector(dx: 0.19, dy: 0.5)).tap()

        let chart = app.descendants(matching: .any).matching(identifier: "tradingchart.detail.plot.interior").firstMatch
        let probe = app.staticTexts["tradingchart.detail.viewport"]
        let initial = app.buttons["detail.contract.DCE.m"]
        XCTAssertTrue(initial.waitForExistence(timeout: 12))
        XCTAssertTrue(chart.waitForExistence(timeout: 12))
        func interval() -> Int64? {
            guard probe.exists, let dates = probe.label.split(separator: " ").last else { return nil }
            let times = dates.split(separator: ":").compactMap { Int64($0) }
            guard times.count == 2, times[1] > times[0] else { return nil }
            return times[1] - times[0]
        }
        func drag(from: CGVector, to: CGVector) {
            app.coordinate(withNormalizedOffset: from).press(forDuration: 0.02,
                thenDragTo: app.coordinate(withNormalizedOffset: to), withVelocity: .fast, thenHoldForDuration: 0)
        }
        let ready = NSPredicate { _, _ in interval() != nil }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 12), .completed)
        guard let before = interval() else { return }
        chart.pinch(withScale: 2, velocity: 1)
        let zoomed = NSPredicate { _, _ in (interval() ?? before) < before }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: zoomed, object: nil)], timeout: 8),
            .completed, "Native plot pinch failed to reduce visible history")

        drag(from: .init(dx: 0.32, dy: 0.67), to: .init(dx: 0.62, dy: 0.45))
        XCTAssertTrue(initial.isHittable)
        drag(from: .init(dx: 0.50, dy: 0.79), to: .init(dx: 0.50, dy: 0.40))
        let next = app.buttons["detail.contract.CZCE.SR"]
        let nextReady = NSPredicate { _, _ in next.exists && next.isHittable }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: nextReady, object: nil)], timeout: 8), .completed)
        // The official OHLC bar sits above the plot. Start both directions
        // inside the rendered candle area, with >100pt vertical travel.
        drag(from: .init(dx: 0.50, dy: 0.43), to: .init(dx: 0.50, dy: 0.75))
        let initialReady = NSPredicate { _, _ in initial.exists && initial.isHittable }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: initialReady, object: nil)], timeout: 8), .completed)
        app.swipeFromLeftEdge(y: 0.45)
        XCTAssertTrue(app.cells.element(boundBy: 0).waitForExistence(timeout: 8))
    }

    func testDefaultDetailStillUsesVela() {
        let app = XCUIApplication()
        app.launchArguments = ["-detail-pager-ui-test"]
        app.launch()
        app.buttons["全部品种"].tap()
        let cell = app.cells.element(boundBy: 0)
        XCTAssertTrue(cell.waitForExistence(timeout: 8))
        cell.coordinate(withNormalizedOffset: CGVector(dx: 0.19, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["detail.contract.DCE.m"].waitForExistence(timeout: 12))
        let probe = app.staticTexts["vela.viewport"]
        let ready = NSPredicate { _, _ in
            guard probe.exists else { return false }
            let dates = probe.label.split(separator: ",").compactMap { Double($0) }
            return dates.count == 2 && dates[1] > dates[0]
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 15), .completed)
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "tradingchart.detail.viewport").firstMatch.exists)
    }
}
