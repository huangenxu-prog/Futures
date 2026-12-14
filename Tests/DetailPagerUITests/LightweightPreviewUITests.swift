import XCTest
final class LightweightPreviewUITests: XCTestCase {
    func testActualDetailViewportAndPine() {
        let app=XCUIApplication()
        app.launchArguments=["-detail-pager-ui-test","-qihui.chart.engine.v1","lightweight","-lightweight-formula-probe"]
        app.launch()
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
        let evidence=XCTAttachment(screenshot:app.screenshot())
        evidence.name="Lightweight actual detail"
        evidence.lifetime = .keepAlways
        add(evidence)
    }
}
