import XCTest

final class CandleKitDetailUITests: XCTestCase {
    func testActualDetailUsesOfficialNativeViewport() {
        let app = XCUIApplication()
        app.launchArguments = ["-detail-pager-ui-test", "-candlekit-detail-probe", "-candlekit-formula-probe"]
        app.launch()
        app.buttons["全部品种"].tap()
        let cell = app.cells.element(boundBy: 0)
        XCTAssertTrue(cell.waitForExistence(timeout: 8))
        cell.coordinate(withNormalizedOffset: CGVector(dx: 0.19, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["detail.contract.DCE.m"].waitForExistence(timeout: 12))
        let probe = app.descendants(matching: .any).matching(identifier: "candlekit.detail.viewport").firstMatch
        let ready = NSPredicate { _, _ in
            guard probe.exists else { return false }
            let parts = probe.label.split(separator: " ")
            guard parts.count == 2, parts[0].hasPrefix("count="),
                let count = Int(parts[0].dropFirst(6)), count > 1 else { return false }
            let dates = parts[1].split(separator: ":").compactMap { Int64($0) }
            return dates.count == 2 && dates[1] > dates[0]
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 15), .completed)
        let pine = app.staticTexts["candlekit.detail.pine"]
        let published = NSPredicate { _, _ in pine.exists && pine.label == "pine=1" }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: published, object: nil)], timeout: 20), .completed, "Real PineTS result must enter the native indicator list")
        XCTAssertFalse(app.staticTexts["vela.viewport"].exists)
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
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "candlekit.detail.viewport").firstMatch.exists)
    }
}
