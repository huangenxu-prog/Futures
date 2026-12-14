import XCTest

final class IsolationProbeUITests: XCTestCase {
    func testExactBRTEventParityInWKWebViewWorker() throws {
        let app=XCUIApplication();app.launch();defer{app.terminate()}
        let status=app.staticTexts["probe.status"]
        XCTAssertTrue(status.waitForExistence(timeout:20))
        let deadline=ProcessInfo.processInfo.systemUptime+180
        var raw=""
        var state=[String:Any]()
        while ProcessInfo.processInfo.systemUptime < deadline {
            raw=status.label
            if let data=raw.data(using:.utf8),
               let decoded=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any] {
                state=decoded
                if state["done"] as? Bool == true {break}
            }
            Thread.sleep(forTimeInterval:0.3)
        }
        print("LW_WK_ISOLATION_RESULT \(raw)")
        XCTAssertTrue(ProcessInfo.processInfo.systemUptime < deadline,"Host deadline")
        XCTAssertEqual(state["done"] as? Bool,true)
        XCTAssertEqual(state["pass"] as? Bool,true)
        let report=try XCTUnwrap(state["report"] as? [String:Any])
        let results=try XCTUnwrap(report["results"] as? [[String:Any]])
        XCTAssertEqual(results.count,2)
        for result in results {XCTAssertEqual(result["pass"] as? Bool,true)}
    }
}
