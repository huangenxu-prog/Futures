import XCTest
final class LightweightPreviewUITests: XCTestCase {
    func testActualDetailViewportAndPine() {
        exercise(disablePinchObserver:false)
    }
    func testOfficialPinchWithoutAdditionalObserver() {
        exercise(disablePinchObserver:true)
    }
    func testActualDetailWorkerPort() {
        exercise(disablePinchObserver:false,worker:true)
    }
    // Test the actual SwiftUI menu and native iOS taps; no DOM-dispatched
    // gestures and no programmatic creation of a test drawing.
    func testActualDetailWorkerFourDrawingsAndRestore() {
        let app = XCUIApplication()
        app.launchArguments = ["-detail-pager-ui-test","-qihui.chart.engine.v1","lightweight","-lightweight-formula-probe","-lightweight-worker-detail","-lightweight-drawing-probe"]
        app.launch()
        defer { app.terminate() }
        func openDetail() -> XCUIElement {
            app.buttons["全部品种"].tap()
            let cell = app.cells.element(boundBy: 0)
            XCTAssertTrue(cell.waitForExistence(timeout: 10))
            cell.coordinate(withNormalizedOffset: CGVector(dx: 0.19,dy: 0.5)).tap()
            let surface = app.descendants(matching: .any).matching(identifier: "lightweight.chart.surface").firstMatch
            XCTAssertTrue(surface.waitForExistence(timeout: 20))
            return surface
        }
        let probe = app.staticTexts["vela.viewport"]
        func wait(_ token: String, timeout: TimeInterval = 15) -> Bool {
            let predicate = NSPredicate { _,_ in
                guard let value = probe.value as? String else { return false }
                return value.contains(token)
            }
            let ok = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object:nil)], timeout:timeout) == .completed
            XCTAssertTrue(ok, "Missing \(token): \(String(describing:probe.value))")
            return ok
        }
        func menu() {
            let tools = app.buttons["图表工具"].firstMatch
            if tools.exists {
                tools.tap()
                app.buttons["画线"].firstMatch.tap()
            } else {
                app.buttons["图表画线工具"].firstMatch.tap()
            }
        }
        func choose(_ title: String) {
            menu()
            let row = app.buttons[title].firstMatch
            if !row.isHittable { app.scrollViews["drawing.menu.scroll"].firstMatch.swipeUp() }
            XCTAssertTrue(row.waitForExistence(timeout: 5), title)
            row.tap()
        }
        let surface = openDetail()
        guard wait("rows=3000 lightweight studies=1",timeout:30),wait("drawings=tool=null;types=") else { return }
        // Clean the fixture's own contract only, through its existing confirmed UI.
        choose("清空当前合约画线")
        app.buttons["清空画线"].firstMatch.tap()
        guard wait("drawings=tool=null;types=") else { return }
        func tap(_ x: Double,_ y: Double) {
            surface.coordinate(withNormalizedOffset: CGVector(dx:x,dy:y)).tap()
        }
        choose("水平线"); guard wait("tool=hline;") else{return}
        tap(0.28,0.18); guard wait("hline:1") else{return}
        choose("趋势线"); guard wait("tool=trendline;") else{return}
        tap(0.22,0.34);tap(0.72,0.45);guard wait("trendline:2") else{return}
        choose("矩形");guard wait("tool=box;") else{return}
        tap(0.20,0.56);tap(0.52,0.70);guard wait("box:2") else{return}
        choose("折线");guard wait("tool=polyline;") else{return}
        tap(0.24,0.46);tap(0.42,0.28)
        surface.coordinate(withNormalizedOffset: CGVector(dx:0.70,dy:0.58)).doubleTap()
        let expected = "types=box:2,hline:1,polyline:3,trendline:2"
        guard wait(expected) else { return }
        print("LW_UI_FOUR_DRAWINGS_CREATED \(String(describing:probe.value))")
        let evidence = XCTAttachment(screenshot:app.screenshot())
        evidence.name = "Four drawings actual detail"
        evidence.lifetime = .keepAlways
        add(evidence)
        // Reopen a new app/WebView. The same contract must restore exactly
        // the four persisted drawing records and their anchor counts.
        app.terminate()
        app.launch()
        _ = openDetail()
        guard wait("rows=3000 lightweight studies=1",timeout:30),wait(expected) else { return }
        print("LW_UI_FOUR_DRAWINGS_RESTORED \(String(describing:probe.value))")
    }
    private func exercise(disablePinchObserver:Bool,worker:Bool=false) {
        let app=XCUIApplication()
        app.launchArguments=["-detail-pager-ui-test","-qihui.chart.engine.v1","lightweight","-lightweight-formula-probe"]
        if disablePinchObserver {app.launchArguments.append("-lightweight-no-pinch-observer")}
        if worker {app.launchArguments.append("-lightweight-worker-detail")}
        app.launch()
        defer {app.terminate()}
        app.buttons["全部品种"].tap()
        let cell=app.cells.element(boundBy:0)
        XCTAssertTrue(cell.waitForExistence(timeout:10))
        cell.coordinate(withNormalizedOffset:CGVector(dx:0.19,dy:0.5)).tap()
        let surface=app.descendants(matching:.any).matching(identifier:"lightweight.chart.surface").firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout:20))
        let viewport=app.staticTexts["vela.viewport"]
        let ready=NSPredicate { _,_ in
            guard viewport.exists else { return false }
            let p=viewport.label.split(separator:",").compactMap{Int64($0)}
            return p.count==2 && p[1]>p[0]
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:ready,object:nil)],timeout:25),.completed)
        let pine=NSPredicate { _,_ in
            (viewport.value as? String) == "rows=3000 lightweight studies=1 painted=0 pending="
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:pine,object:nil)],timeout:30),.completed,String(describing:viewport.value))
        guard ready.evaluate(with:nil),pine.evaluate(with:nil) else{return}
        func visibleRange()->(Int64,Int64)? {
            let values=viewport.label.split(separator:",").compactMap{Int64($0)}
            guard values.count==2,values[1]>values[0] else{return nil}
            return (values[0],values[1])
        }
        guard let initial=visibleRange() else {XCTFail("Missing real chart viewport");return}
        // Use the actual screen, not synthetic chart events. Drag to reveal
        // earlier candles with an enabled Pine study, then zoom around center.
        let start=surface.coordinate(withNormalizedOffset:CGVector(dx:0.22,dy:0.42))
        let end=surface.coordinate(withNormalizedOffset:CGVector(dx:0.76,dy:0.42))
        start.press(forDuration:0.05,thenDragTo:end)
        let moved=NSPredicate { _,_ in
            guard let r=visibleRange() else{return false}
            return r.0<initial.0
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:moved,object:nil)],timeout:8),.completed,"Horizontal pan must expose earlier real candles")
        guard moved.evaluate(with:nil),let beforeZoom=visibleRange() else{return}
        surface.pinch(withScale:1.6,velocity:1.0)
        let zoomed=NSPredicate { _,_ in
            guard let r=visibleRange() else{return false}
            return r.1-r.0<beforeZoom.1-beforeZoom.0
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:zoomed,object:nil)],timeout:8),.completed,"Pinch must narrow the real visible time range")
        XCTAssertTrue(pine.evaluate(with:nil),"Pine study must remain available during interaction")
        print("LW_UI_GESTURE_RESULT observerDisabled=\(disablePinchObserver) initial=\(initial) panned=\(beforeZoom) final=\(String(describing:visibleRange()))")
        let evidence=XCTAttachment(screenshot:app.screenshot())
        evidence.name="Lightweight actual detail"
        evidence.lifetime = .keepAlways
        add(evidence)
    }
}
