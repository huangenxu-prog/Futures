import XCTest

final class ProbeUITests: XCTestCase {
    func testNativeWebViewDragAndPinch() throws { try runProbe(brt: false) }
    func testCompleteBRTOfflineAndNativeGestures() throws { try runProbe(brt: true) }
    private func runProbe(brt: Bool) throws {
        let app = XCUIApplication()
        if brt { app.launchArguments = ["-probe-brt"] }
        app.launch()
        defer { app.terminate() }
        let status = app.staticTexts["probe.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 15))
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 20))
        func decode(_ raw: String) -> [String: Any] {
            guard let data = raw.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
            return object
        }
        func state() -> [String: Any] { decode(status.label) }
        func range(_ s: [String: Any]) -> (Double, Double)? {
            guard let r = s["range"] as? [String: Any],
                  let a = r["from"] as? Double, let b = r["to"] as? Double, b > a else { return nil }
            return (a,b)
        }
        func settled(_ s: [String: Any]) -> Bool {
            (s["pending"] as? Bool) == false && (s["animation"] as? Bool) == false
        }
        func wait(_ name: String, timeout: TimeInterval = 20, condition: ([String: Any]) -> Bool) -> Bool {
            // XCUI accessibility reads can themselves block on runner idleness.
            // Judge and log the exact same snapshot, with an unchanged monotonic
            // deadline. A snapshot returned after the deadline is not a pass.
            let start = ProcessInfo.processInfo.systemUptime
            let deadline = start + timeout
            var raw = ""
            var ok = false
            var reads = 0
            while ProcessInfo.processInfo.systemUptime < deadline {
                raw = status.label
                reads += 1
                let matches = condition(decode(raw))
                if ProcessInfo.processInfo.systemUptime > deadline { break }
                if matches { ok = true; break }
                Thread.sleep(forTimeInterval: 0.1)
            }
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            print("LW_IOS_INPUT_\(name) \(raw)")
            print("LW_IOS_WAIT \(name) success=\(ok) reads=\(reads) elapsed=\(elapsed)")
            XCTAssertTrue(ok, "\(name): \(raw)")
            return ok
        }
        guard wait("READY", timeout: 45, condition: { ($0["ready"] as? Bool) == true && range($0) != nil && settled($0) }),
              let initial = range(state()) else { return }
        XCTAssertEqual(state()["bars"] as? Int, 3000)
        XCTAssertEqual(state()["studies"] as? Int, brt ? 1 : 2)
        XCTAssertEqual(state()["offline"] as? Bool, true)
        XCTAssertEqual(state()["engineVersion"] as? String, "5.4.0")
        XCTAssertEqual(state()["nativePaneFocus"] as? Bool, true)
        if brt {
            guard wait("BRT_PAINT", condition: { s in
                guard let v = s["visuals"] as? [String: Any] else { return false }
                return (v["paintedFills"] as? Int ?? 0) > 0 && (v["paintedCells"] as? Int ?? 0) > 0
            }) else { return }
        }
        let a = web.coordinate(withNormalizedOffset: CGVector(dx: 0.24, dy: 0.25))
        let b = web.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.25))
        a.press(forDuration: 0.05, thenDragTo: b)
        guard wait("PAN", condition: { s in
            guard let r = range(s) else { return false }
            return r.0 < initial.0 - 2 && settled(s)
        }), let panned = range(state()) else { return }
        let countBefore = state()["touchMoves"] as? Int ?? 0
        // Genuine XCTest multitouch on an actual iOS WKWebView, not DOM
        // dispatchEvent. Both contact delivery and real viewport are required.
        web.pinch(withScale: 1.6, velocity: 1.0)
        guard wait("PINCH", condition: { s in
            guard let r = range(s) else { return false }
            return r.1-r.0 < (panned.1-panned.0)*0.9 &&
                (s["maxTouches"] as? Int ?? 0) >= 2 &&
                (s["touchMoves"] as? Int ?? 0) > countBefore && settled(s)
        }) else { return }
        // A synchronous successful chart cursor commit is durable evidence;
        // polling a transient flag can miss a real activation on a busy runner.
        // Require a NEW activation for this hold, not a previous touch.
        guard let beforeHold = state()["cursorActivations"] as? Int else {
            XCTFail("Missing pre-hold cursor activation counter")
            return
        }
        let hold = web.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.20))
        hold.press(forDuration: 0.85)
        _ = wait("LONG_PRESS", condition: { ($0["cursorActivations"] as? Int ?? 0) > beforeHold })
        _ = wait("LONG_PRESS_RELEASE", condition: { ($0["crosshair"] as? Bool) == false && ($0["activeTouches"] as? Int) == 0 })
        XCTAssertEqual(state()["errors"] as? Int, 0)
        XCTAssertEqual(state()["bars"] as? Int, 3000)
        XCTAssertEqual(state()["studies"] as? Int, brt ? 1 : 2)
        XCTAssertEqual(state()["offline"] as? Bool, true)
        if !brt {
            // Use the actual iOS touch path to drag the separator, not JS.
            guard let beforeDrag = state()["panes"] as? [Double], beforeDrag.count == 2,
                  beforeDrag[0] > 100, beforeDrag[1] > 40 else {
                XCTFail("Missing initial pane geometry")
                return
            }
            let divider = web.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: beforeDrag[0]/Double(web.frame.height)))
            let target = web.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: (beforeDrag[0]-40)/Double(web.frame.height)))
            divider.press(forDuration: 0.05, thenDragTo: target)
            guard wait("DIVIDER_DRAG", condition: { s in
                guard let h = s["panes"] as? [Double], h.count == 2 else { return false }
                return abs(h[0]-beforeDrag[0]+40) < 8 && abs(h[1]-beforeDrag[1]-40) < 8 &&
                    abs(h.reduce(0,+)-beforeDrag.reduce(0,+)) < 3
            }) else { return }
            let initialPaneState = state()
            guard let heights = initialPaneState["panes"] as? [Double], heights.count == 2,
                  let weights = initialPaneState["paneWeights"] as? [Double],
                  let jobs = initialPaneState["workerJobs"] as? Int,
                  let viewBefore = range(initialPaneState) else {
                XCTFail("Missing actual two-pane geometry")
                return
            }
            let main = web.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.20))
            main.doubleTap()
            guard wait("MAIN_FOCUS", condition: { s in
                (s["focusedPane"] as? Int) == 0 && (s["paneVisibility"] as? [Bool]) == [true,false] &&
                (s["panes"] as? [Double])?.last == 0
            }) else { return }
            main.doubleTap()
            guard wait("MAIN_RESTORE", condition: { s in
                guard let actual = s["panes"] as? [Double], actual.count == heights.count else { return false }
                return (s["paneVisibility"] as? [Bool]) == [true,true] && (s["paneWeights"] as? [Double]) == weights &&
                    zip(actual,heights).allSatisfy { abs($0.0-$0.1) < 5 } &&
                    abs(actual.reduce(0,+)-heights.reduce(0,+)) < 3
            }) else { return }
            let fraction = (heights[0]+heights[1]/2)/Double(web.frame.height)
            let sub = web.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: min(0.96, max(0.55, fraction))))
            sub.doubleTap()
            guard wait("STUDY_FOCUS", condition: { s in
                (s["focusedPane"] as? Int) == 1 && (s["paneVisibility"] as? [Bool]) == [false,true] &&
                (s["panes"] as? [Double])?.first == 0
            }) else { return }
            main.doubleTap()
            guard wait("STUDY_RESTORE", condition: { s in
                guard let actual = s["panes"] as? [Double], actual.count == heights.count else { return false }
                return (s["paneVisibility"] as? [Bool]) == [true,true] && (s["paneWeights"] as? [Double]) == weights &&
                    zip(actual,heights).allSatisfy { abs($0.0-$0.1) < 5 } &&
                    abs(actual.reduce(0,+)-heights.reduce(0,+)) < 3
            }) else { return }
            XCTAssertEqual(state()["workerJobs"] as? Int, jobs)
            if let after = range(state()) {
                XCTAssertLessThan(abs(after.0-viewBefore.0),1)
                XCTAssertLessThan(abs(after.1-viewBefore.1),1)
            } else { XCTFail("Missing restored viewport") }
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Actual iOS WKWebView Vela input probe"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
