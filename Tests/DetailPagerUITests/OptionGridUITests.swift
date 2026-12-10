import XCTest

final class OptionGridUITests: XCTestCase {
    private let app = XCUIApplication()
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func item(_ id: String) -> XCUIElement {
        app.descendants(matching:.any).matching(identifier:id).firstMatch
    }

    private func strike(_ suffix: String) -> XCUIElement {
        app.descendants(matching:.any).matching(NSPredicate(format:"identifier BEGINSWITH %@ AND identifier ENDSWITH %@", "option.cell.", suffix)).firstMatch
    }

    func testNativeOptionGrid() {
        app.launchArguments = ["-detail-pager-ui-test","-test-immersive","-option-grid-ui-test"]
        app.launch()
        app.buttons["切换行情列表"].tap()
        app.buttons["全部商品"].tap()
        let row = item("immersive.home.CZCE.SR")
        XCTAssertTrue(row.waitForExistence(timeout:8))
        row.tap()
        let toggle = app.buttons["detail.action.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout:8) && toggle.isHittable)
        toggle.tap()
        let options = app.buttons["detail.action.option"]
        XCTAssertTrue(options.waitForExistence(timeout:8))
        XCTAssertTrue(options.isHittable)
        options.tap()
        let grid = app.collectionViews["option.grid"]
        XCTAssertTrue(grid.waitForExistence(timeout:10))
        let corner = item("option.header.0")
        XCTAssertTrue(corner.waitForExistence(timeout:8))
        let atm = strike("P3000.0")
        XCTAssertTrue(atm.waitForExistence(timeout:8))
        XCTAssertTrue(atm.isHittable)
        let cornerFrame = corner.frame
        let cornerRelativeY = cornerFrame.minY-grid.frame.minY
        let atmX = atm.frame.minX
        // 120 rows per direction, 18 columns, actual fixture prices updated
        // every second. A fixed strike and header must not move horizontally.
        for _ in 0..<6 {
            grid.coordinate(withNormalizedOffset:CGVector(dx:0.90,dy:0.50))
                .press(forDuration:0.03,thenDragTo:grid.coordinate(withNormalizedOffset:CGVector(dx:0.19,dy:0.50)),withVelocity:.fast,thenHoldForDuration:0)
        }
        let rho = item("option.header.18")
        XCTAssertTrue(rho.waitForExistence(timeout:8))
        XCTAssertTrue(rho.isHittable)
        XCTAssertEqual(corner.frame.minX,cornerFrame.minX,accuracy:2)
        XCTAssertEqual(corner.frame.minY-grid.frame.minY,cornerRelativeY,accuracy:2)
        XCTAssertEqual(atm.frame.minX,atmX,accuracy:2)
        let value = strike("P3000.18")
        XCTAssertTrue(value.waitForExistence(timeout:8))
        let filled = NSPredicate { _,_ in value.exists && value.label != "--" }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:filled,object:nil)],timeout:8),.completed)
        XCTAssertTrue(value.label.contains("0.0400"),"Actual fixture Rho did not reach native cell")
        let oldY = atm.frame.minY
        grid.coordinate(withNormalizedOffset:CGVector(dx:0.75,dy:0.73))
            .press(forDuration:0.03,thenDragTo:grid.coordinate(withNormalizedOffset:CGVector(dx:0.75,dy:0.36)),withVelocity:.slow,thenHoldForDuration:0)
        XCTAssertEqual(corner.frame.minY-grid.frame.minY,cornerRelativeY,accuracy:2)
        XCTAssertEqual(rho.frame.minY-grid.frame.minY,cornerRelativeY,accuracy:2)
        if atm.exists && atm.isHittable { XCTAssertLessThan(atm.frame.minY,oldY-20) }
        else { XCTAssertFalse(atm.exists && atm.isHittable) }
        // A direction change restores the original left-side viewport and
        // initial ATM anchor. Sorting and option selection use actual cells.
        app.buttons["购 CALL"].tap()
        let first = item("option.header.1")
        XCTAssertTrue(first.waitForExistence(timeout:8))
        XCTAssertTrue(first.isHittable)
        let call = strike("C3000.0")
        XCTAssertTrue(call.waitForExistence(timeout:8))
        XCTAssertTrue(call.isHittable)
        first.tap()
        XCTAssertTrue(first.label.hasSuffix("↓"))
        first.tap()
        XCTAssertTrue(first.label.hasSuffix("↑"))
        // Restore strike order before selecting the center row.
        corner.tap()
        let target = strike("C3000.0")
        XCTAssertTrue(target.waitForExistence(timeout:8))
        target.tap()
        XCTAssertTrue(app.staticTexts["期权最新"].waitForExistence(timeout:8))
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format:"identifier CONTAINS %@ OR label CONTAINS %@", "购", "购")).firstMatch.waitForExistence(timeout:8))
    }

    func testGreekSortedMonthReload() {
        app.launchArguments = ["-detail-pager-ui-test","-test-immersive","-option-grid-ui-test"]
        app.launch()
        app.buttons["切换行情列表"].tap()
        app.buttons["全部商品"].tap()
        let row = item("immersive.home.CZCE.SR")
        XCTAssertTrue(row.waitForExistence(timeout:8))
        row.tap()
        let toggle = app.buttons["detail.action.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout:8) && toggle.isHittable)
        toggle.tap()
        let options = app.buttons["detail.action.option"]
        XCTAssertTrue(options.waitForExistence(timeout:8))
        XCTAssertTrue(options.isHittable)
        options.tap()
        let grid = app.collectionViews["option.grid"]
        XCTAssertTrue(grid.waitForExistence(timeout:10))
        func revealRho() {
            for _ in 0..<6 {
                if item("option.header.18").isHittable { break }
                grid.coordinate(withNormalizedOffset:CGVector(dx:0.90,dy:0.50))
                    .press(forDuration:0.03,thenDragTo:grid.coordinate(withNormalizedOffset:CGVector(dx:0.19,dy:0.50)),withVelocity:.fast,thenHoldForDuration:0)
            }
        }
        revealRho()
        let rho = item("option.header.18")
        XCTAssertTrue(rho.isHittable)
        let initial = strike("P3000.18")
        let initialReady = NSPredicate { _,_ in initial.exists && initial.label.contains("0.0400") }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:initialReady,object:nil)],timeout:8),.completed)
        rho.tap()
        XCTAssertTrue(rho.label.hasSuffix("↓"))
        let monthMenu = app.buttons["option.month"]
        XCTAssertTrue(monthMenu.waitForExistence(timeout:8))
        monthMenu.tap()
        let target = app.buttons.matching(identifier:"2705").firstMatch
        XCTAssertTrue(target.waitForExistence(timeout:8))
        // SwiftUI native menus may expose their actions before layout.
        // Wait for the actual visible action, not a zero-size AX placeholder.
        let laidOut = NSPredicate { _,_ in
            guard target.exists else { return false }
            let frame = target.frame
            return !frame.isEmpty && frame.minX.isFinite && frame.minY.isFinite
                && self.app.frame.intersects(frame)
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:laidOut,object:nil)],timeout:8),.completed)
        target.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
        let newStrike = item("option.cell.CZCE.SR2705P3000.0")
        XCTAssertTrue(newStrike.waitForExistence(timeout:8))
        revealRho()
        let newRho = item("option.cell.CZCE.SR2705P3000.18")
        let fresh = NSPredicate { _,_ in newRho.exists && newRho.label.contains("0.0600") }
        // The old implementation could wait an entire 60-second interval
        // after the new option chain arrived, while sorting still requested Greeks.
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:fresh,object:nil)],timeout:8),.completed)
        XCTAssertTrue(rho.label.hasSuffix("↓"))
    }
}
