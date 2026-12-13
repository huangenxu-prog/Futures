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
        XCTAssertFalse(app.navigationBars.firstMatch.exists && app.navigationBars.firstMatch.isHittable)
        print("DETAIL_GEOMETRY portrait title=\(title.frame) toggle=\(toggle.frame) chart=\(chart.frame)")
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
            XCTAssertFalse(app.navigationBars.firstMatch.exists && app.navigationBars.firstMatch.isHittable)
            print("DETAIL_GEOMETRY \(orientation.rawValue) title=\(title.frame) toggle=\(toggle.frame) chart=\(chart.frame)")
            capture(app, "Chart " + String(describing: orientation))
        }
    }

    // A separate native-only control distinguishes app navigation defects
    // from the simulator's physical edge injection. Neither failure is waived.
    func testNativeNavigationControl() {
        let device = XCUIDevice.shared
        device.orientation = .portrait
        defer { device.orientation = .portrait }
        let app = XCUIApplication()
        for hiddenRoot in [false, true] {
            app.launchArguments = ["-native-navigation-control"] + (hiddenRoot ? ["-native-control-hidden-root"] : [])
            app.launch()
            let entry = app.buttons["Native control: trade"]
            XCTAssertTrue(entry.waitForExistence(timeout: 8) && entry.isHittable)
            entry.tap()
            let settings = app.buttons["Native control: settings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 8) && settings.isHittable)
            settings.tap()
            let destination = app.navigationBars["Native settings"]
            XCTAssertTrue(destination.waitForExistence(timeout: 8) && destination.isHittable)
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            app.swipeFromLeftEdge()
            let returned = destination.waitForNonExistence(timeout: 10)
            print("NATIVE_CONTROL hiddenRoot=\(hiddenRoot) returned=\(returned) parent=\(settings.exists && settings.isHittable)")
            if !returned {
                capture(app, "Native navigation control failure")
            }
            XCTAssertTrue(returned, "Native control physical edge swipe must return")
            XCTAssertTrue(settings.waitForExistence(timeout: 5) && settings.isHittable)
            app.terminate()
        }
    }

    // Match the destination visibility used by the frozen detail header,
    // independently of WebKit, the pager, or a calendar scroll view.
    func testHiddenDestinationEdgeReturn() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-native-navigation-control", "-native-control-hidden-root",
                               "-native-control-hidden-destination"]
        app.launch()
        let entry = app.buttons["Native control: trade"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8) && entry.isHittable)
        entry.tap()
        let parent = app.buttons["Native control: settings"]
        XCTAssertTrue(parent.waitForExistence(timeout: 8) && parent.isHittable)
        parent.tap()
        let child = app.staticTexts["Native control: destination"]
        XCTAssertTrue(child.waitForExistence(timeout: 8) && child.isHittable)
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCTAssertFalse(app.navigationBars["Native settings"].exists)
        app.swipeFromLeftEdge()
        let returned = child.waitForNonExistence(timeout: 10)
        print("HIDDEN_DESTINATION returned=\(returned) parent=\(parent.exists && parent.isHittable)")
        XCTAssertTrue(returned, "Physical edge swipe on hidden destination must return")
        XCTAssertTrue(parent.waitForExistence(timeout: 5) && parent.isHittable)
    }

    // Independent UIKit control uses the exact same physical edge drag as
    // the failing SwiftUI control. No application gesture or test-only pop.
    func testUIKitNativeNavigationControl() {
        let device = XCUIDevice.shared
        device.orientation = .portrait
        defer { device.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["-native-navigation-control", "-native-control-uikit"]
        app.launch()
        let trade = app.buttons["UIKit control: trade"]
        XCTAssertTrue(trade.waitForExistence(timeout: 8) && trade.isHittable)
        trade.tap()
        let settings = app.buttons["UIKit control: settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 8) && settings.isHittable)
        settings.tap()
        let destination = app.navigationBars["UIKit settings"]
        XCTAssertTrue(destination.waitForExistence(timeout: 8) && destination.isHittable)
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        app.swipeFromLeftEdge()
        let returned = destination.waitForNonExistence(timeout: 10)
        let parent = settings.exists && settings.isHittable
        print("UIKIT_EDGE_CONTROL returned=\(returned) parent=\(parent) frame=\(app.frame)")
        if !returned {
            capture(app, "UIKit edge control failure")
            let buttons = destination.buttons.allElementsBoundByIndex.filter { $0.isHittable }
            if buttons.count == 1, let back = buttons.first {
                back.tap()
                print("UIKIT_EDGE_CONTROL_BUTTON returned=\(destination.waitForNonExistence(timeout: 5)) parent=\(settings.exists && settings.isHittable)")
            }
        }
        XCTAssertTrue(returned, "UIKit native control physical edge swipe must return")
        XCTAssertTrue(parent, "UIKit parent must be foreground after physical edge swipe")
    }

    // Exercise the same real edge drag on phone and tablet; no test-only pop.
    func testPushedPageEdgeReturn() {
        let device = XCUIDevice.shared
        device.orientation = .portrait
        defer { device.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive", "-edge-return-diagnostics"]
        app.launch()
        continueAfterFailure = false
        func edgeReturn(_ page: XCUIElement, to parent: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertTrue(page.waitForExistence(timeout: 10) && page.isHittable, "Destination must be foreground", file: file, line: line)
            // Match the established calendar/detail physical edge-swipe tests.
            // Native interactive pop measures travel relative to screen width;
            // a fixed 150pt drag can cancel on wider screens.
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            app.swipeFromLeftEdge()
            let returned = page.waitForNonExistence(timeout: 10)
            if !returned {
                capture(app, "Edge return did not dismiss destination")
                let snapshot = app.debugDescription
                let hierarchy = XCTAttachment(string: snapshot)
                hierarchy.name = "Edge return hierarchy"
                hierarchy.lifetime = .keepAlways
                add(hierarchy)
                print("EDGE_RETURN_FAILED orientation=\(device.orientation.rawValue) frame=\(app.frame) page=\(page.identifier)")
                print("EDGE_RETURN_PARENT exists=\(parent.exists) hittable=\(parent.isHittable)")
                print("EDGE_RETURN_NAV_BARS " + app.navigationBars.allElementsBoundByIndex.map { "\($0.identifier):\($0.isHittable)" }.joined(separator: ","))
                let buttons = page.buttons.allElementsBoundByIndex.filter { $0.isHittable }
                print("EDGE_RETURN_NAV_BUTTONS " + buttons.map { "\($0.identifier):\($0.label)" }.joined(separator: ","))
                print("EDGE_RETURN_AX_BEGIN\n" + snapshot + "\nEDGE_RETURN_AX_END")
                // The fixture never logs into an account. Probe a single visible native navigation button
                // only after collecting the failure evidence; this cannot turn a failed swipe into a pass.
                if buttons.count == 1, let back = buttons.first {
                    back.tap()
                    let buttonReturned = page.waitForNonExistence(timeout: 5)
                    print("EDGE_RETURN_BUTTON_PROBE returned=\(buttonReturned) parent=\(parent.exists && parent.isHittable)")
                }
            }
            XCTAssertTrue(returned, "Physical edge swipe did not dismiss destination", file: file, line: line)
            XCTAssertTrue(parent.waitForExistence(timeout: 10) && parent.isHittable, "Parent must be foreground after swipe", file: file, line: line)
        }
        let more = app.buttons["更多"]
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            device.orientation = orientation
            let landscape = orientation != .portrait
            let resized = NSPredicate { _, _ in (app.frame.width > app.frame.height) == landscape }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: resized, object: nil)], timeout: 12), .completed)
            more.tap()
            app.buttons["交易"].tap()
            let login = app.buttons["重新连接"]
            XCTAssertTrue(login.waitForExistence(timeout: 10))
            app.buttons["交易设置"].tap()
            edgeReturn(app.navigationBars["交易设置"], to: login)
            edgeReturn(app.navigationBars["交易"], to: more)
            more.tap()
            app.buttons["设置"].tap()
            let settings = app.navigationBars["设置"]
            XCTAssertTrue(settings.waitForExistence(timeout: 10))
            app.staticTexts["常规设置"].tap()
            edgeReturn(app.navigationBars["常规设置"], to: settings)
            edgeReturn(settings, to: more)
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


// Use the same physical drag for controls and the app. Start one point
// inside the window on either device. Sample the path at a slower speed
// and release beyond halfway without relying on a final flick.
extension XCUIApplication {
    func swipeFromLeftEdge(y: CGFloat = 0.5) {
        let start = coordinate(withNormalizedOffset: CGVector(dx: 0, dy: y))
            .withOffset(CGVector(dx: 1, dy: 0))
        let end = coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: y))
        print("EDGE_DRAG start=\(start.screenPoint) end=\(end.screenPoint)")
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
    }
}
