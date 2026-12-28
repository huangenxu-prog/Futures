import XCTest
import UIKit

final class DetailPagerUITests: XCTestCase {
    private let app = XCUIApplication()
    private let ids = ["DCE.m", "CZCE.SR", "SHFE.au"]

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func launch(light: Bool) {
        app.launchArguments = ["-detail-pager-ui-test"] + (light ? ["-test-light"] : [])
        app.launch()
        app.buttons["全部品种"].tap()
    }

    private func enter(_ index: Int) {
        let cell = app.cells.element(boundBy: index)
        XCTAssertTrue(cell.waitForExistence(timeout: 8))
        cell.coordinate(withNormalizedOffset: CGVector(dx: 0.19, dy: 0.5)).tap()
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func requireDetailTitle(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let title = app.buttons["detail.contract." + id]
        let found = title.waitForExistence(timeout: 8)
        if !found {
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Missing detail title: " + id
            screenshot.lifetime = .keepAlways
            add(screenshot)
            let tree = app.debugDescription
            let hierarchy = XCTAttachment(string: tree)
            hierarchy.name = "Accessibility hierarchy: " + id
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            print("DETAIL_TITLE_MISSING id=\(id) viewport=\(element("detail.viewport").exists) home=\(element("immersive.home.list").exists)")
            print(tree)
        }
        XCTAssertTrue(found, "Missing exact contract detail button: " + id, file: file, line: line)
    }

    private func verify(_ index: Int, requireChartReady: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        let title = app.buttons["detail.contract." + ids[index]]
        XCTAssertTrue(title.exists || title.waitForExistence(timeout: 5), "Wrong contract", file: file, line: line)
        XCTAssertTrue(title.isHittable, file: file, line: line)
        let viewport = element("detail.viewport").frame
        let indicators = app.buttons["classic.detail.indicators"]
        XCTAssertTrue(indicators.waitForExistence(timeout: 5) && indicators.isHittable, file: file, line: line)
        XCTAssertGreaterThan(viewport.height, app.frame.height * 0.80, file: file, line: line)
        XCTAssertTrue(viewport.insetBy(dx: -1, dy: -1).contains(indicators.frame), file: file, line: line)
        XCTAssertEqual(indicators.frame.midY, title.frame.midY, accuracy: 6, file: file, line: line)
        XCTAssertFalse(element("classic.detail.toolbar").exists, file: file, line: line)
        let price = app.staticTexts["detail.last"]
        XCTAssertTrue(price.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertGreaterThan(price.frame.midY, viewport.minY + viewport.height * 0.85, file: file, line: line)
        XCTAssertTrue(viewport.insetBy(dx: -1, dy: -1).contains(price.frame), file: file, line: line)
        // A title/toolbar can appear before a newly activated WebKit chart
        // receives its actual candle window. The next real input belongs to
        // that chart, not a still-initializing surface.
        guard requireChartReady else { return }
        let chart = app.staticTexts["vela.viewport"]
        let ready = NSPredicate { _, _ in
            guard chart.exists else { return false }
            let parts = chart.label.split(separator: ",").compactMap { Double($0) }
            return parts.count == 2 && parts[1] > parts[0]
        }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 10)
        if result != .completed {
            print("VIEWPORT_FAILURE contract=\(ids[index]) exists=\(chart.exists) label=\(chart.exists ? chart.label : "missing")")
            let screenshot = XCTAttachment(screenshot:app.screenshot())
            screenshot.name = "Actual viewport not reported"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            let hierarchy = XCTAttachment(string:app.debugDescription)
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
        }
        XCTAssertEqual(result, .completed, "Active chart did not produce a real viewport", file: file, line: line)
    }

    private func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    private func drag(_ x: CGFloat, _ y: CGFloat, to endX: CGFloat, _ endY: CGFloat) {
        point(x, y).press(forDuration: 0.02, thenDragTo: point(endX, endY), withVelocity: .fast, thenHoldForDuration: 0)
    }

    private func dragPriceAxis(up: Bool, dx: CGFloat = 0, distance: CGFloat = 75) {
        let chart = element("vela.chart.surface")
        XCTAssertTrue(chart.waitForExistence(timeout: 5) && chart.isHittable)
        // Start inside the renderer's right price-axis gutter.
        let start = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.45))
        let end = start.withOffset(CGVector(dx: dx, dy: up ? -distance : distance))
        start.press(forDuration: 0.02, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    }

    func testMarketProductVisibility() {
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive", "-market-filter-probe"]
        app.launch()
        let scope = app.buttons["切换行情列表"]
        XCTAssertTrue(scope.waitForExistence(timeout: 8))
        let visible = ["CFFEX.IF", "DCE.m", "CZCE.SR", "SHFE.au"]
        let hidden = ["CFFEX.T", "CZCE.CY", "GFEX.pd", "SHFE.ad"]
        for mode in ["全部商品", "行情排行"] {
            scope.tap()
            app.buttons[mode].tap()
            for id in visible {
                XCTAssertTrue(element("immersive.home." + id).waitForExistence(timeout: 8), id)
            }
            for id in hidden {
                XCTAssertFalse(element("immersive.home." + id).exists, id)
            }
        }
        app.buttons["搜索"].tap()
        let input = app.textFields["搜索期货品种"]
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        input.tap()
        input.typeText("CZCE.CY")
        XCTAssertTrue(app.staticTexts["没有找到匹配的合约"].waitForExistence(timeout: 8))
        XCTAssertFalse(element("immersive.home.CZCE.CY2701").exists)
    }

    func testImmersiveFullBottomChart() {
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive"]
        app.launch()
        app.buttons["切换行情列表"].tap()
        app.buttons["全部商品"].tap()
        let row = element("immersive.home.CZCE.SR")
        XCTAssertTrue(row.waitForExistence(timeout: 8) && row.isHittable)
        row.tap()
        requireDetailTitle("CZCE.SR")
        let chart = element("vela.chart.surface")
        XCTAssertTrue(chart.waitForExistence(timeout: 12))
        let viewport = element("detail.viewport")
        XCTAssertTrue(viewport.exists)
        XCTAssertEqual(viewport.frame.maxY, app.frame.maxY, accuracy: 4)
        // DEBUG-only viewport text is the only intentional space below the surface.
        XCTAssertGreaterThanOrEqual(chart.frame.maxY, app.frame.maxY - 16)
        let initial = chart.frame
        let range = app.staticTexts["vela.viewport"]
        let ready = NSPredicate { _, _ in
            guard range.exists else { return false }
            let parts = range.label.split(separator: ",").compactMap { Double($0) }
            return parts.count == 2 && parts[1] > parts[0]
        }
        let loaded = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 15)
        print("BOTTOM_RANGE label=\(range.exists ? range.label : "missing") initial=\(initial) current=\(chart.frame)")
        if loaded != .completed { print(app.debugDescription) }
        XCTAssertEqual(loaded, .completed)
        let before = chart.frame
        // The first real range must not move the diagnostic-only footer or plot.
        XCTAssertEqual(before.maxY, initial.maxY, accuracy: 2)
        XCTAssertEqual(before.height, initial.height, accuracy: 2)
        XCTAssertFalse(app.buttons["detail.action.toggle"].exists)
        openDetailTool("指标")
        XCTAssertTrue(app.scrollViews["indicator.menu.scroll"].waitForExistence(timeout: 5))
        XCTAssertEqual(chart.frame.maxY, before.maxY, accuracy: 2)
        XCTAssertEqual(chart.frame.height, before.height, accuracy: 2)
        print("BOTTOM_MENU before=\(before) after=\(chart.frame)")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Immersive full-bottom chart"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testImmersiveSharedEntries() {
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive", "-edge-return-diagnostics"]
        app.launch()
        app.buttons["切换行情列表"].tap()
        app.buttons["全部商品"].tap()
        XCTAssertTrue(app.staticTexts["郑商所"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["大商所"].exists)
        XCTAssertTrue(app.staticTexts["上期所"].exists)
        let first = app.cells.element(boundBy: 0)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        // Use the explicit row identity; grouped sections may be represented as cells.
        let row = element("immersive.home.CZCE.SR")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.isHittable)
        row.tap()
        let title = app.buttons["detail.contract.CZCE.SR"]
        requireDetailTitle("CZCE.SR")
        XCTAssertFalse(app.buttons["展开行情明细"].exists)
        let favorite = app.buttons["detail.favorite"]
        let headerPeriod = app.buttons["选择周期"]
        XCTAssertFalse(app.buttons["detail.toolbar.back"].exists)
        let toolsButton = app.buttons["图表工具"]
        XCTAssertTrue(favorite.isHittable)
        XCTAssertTrue(headerPeriod.isHittable)
        XCTAssertLessThan(title.frame.midX, headerPeriod.frame.midX)
        XCTAssertLessThan(headerPeriod.frame.midX, favorite.frame.midX)
        XCTAssertEqual(headerPeriod.frame.midY, favorite.frame.midY, accuracy: 4)
        XCTAssertTrue(toolsButton.isHittable)
        XCTAssertEqual(toolsButton.frame.midY, headerPeriod.frame.midY, accuracy: 24)
        XCTAssertFalse(element("detail.action.capsule").exists)
        XCTAssertFalse(element("detail.page.strip").exists)
        let chart = element("vela.chart.surface")
        XCTAssertTrue(chart.waitForExistence(timeout: 8))
        let chartFrame = chart.frame
        let viewportFrame = element("detail.viewport").frame
        XCTAssertEqual(viewportFrame.maxY, app.frame.maxY, accuracy: 4,
                       "Immersive pager must extend through the bottom safe area")
        XCTAssertLessThanOrEqual(viewportFrame.maxY - chartFrame.maxY, 24,
                                 "Only the debug viewport probe may occupy bottom chart space")
        toolsButton.tap()
        let rankingEntry = app.buttons["龙虎榜"]
        XCTAssertTrue(rankingEntry.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["行情概览"].exists)
        XCTAssertFalse(app.buttons["期限结构"].exists)
        let optionEntry = app.buttons["期权"]
        XCTAssertTrue(optionEntry.waitForExistence(timeout: 5) && optionEntry.isHittable)
        XCTAssertLessThan(optionEntry.frame.midY, rankingEntry.frame.midY)
        for name in ["指标", "期权", "交易"] {
            XCTAssertLessThanOrEqual(app.buttons.matching(NSPredicate(format: "label == %@", name)).count, 1,
                                     "No duplicate entry in the top tools menu")
        }
        point(0.1, 0.8).tap()
        XCTAssertTrue(rankingEntry.waitForNonExistence(timeout: 5))
        let originalFavorite = favorite.label
        favorite.tap()
        XCTAssertNotEqual(favorite.label, originalFavorite)
        favorite.tap()
        XCTAssertEqual(favorite.label, originalFavorite)
        openDetailTool("龙虎榜")
        let rankingTab = app.buttons["多头"]
        XCTAssertTrue(rankingTab.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["analysis.term"].exists)
        app.swipeFromLeftEdge(y: 0.5)
        XCTAssertTrue(rankingTab.waitForNonExistence(timeout: 8))
        requireDetailTitle("CZCE.SR")
        let periodMenu = app.buttons["选择周期"]
        periodMenu.tap()
        let five = app.buttons["5分"]
        XCTAssertTrue(five.waitForExistence(timeout: 5))
        // Exactly the existing ten periods, row-major in a two-column grid.
        let pairs = [("1分", "3分"), ("5分", "10分"), ("15分", "30分"),
                     ("1小时", "2小时"), ("日", "周")]
        var previousY: CGFloat = 0
        for (left, right) in pairs {
            let l = app.buttons[left], r = app.buttons[right]
            XCTAssertTrue(l.exists && l.isHittable && r.exists && r.isHittable)
            XCTAssertLessThan(l.frame.midX, r.frame.midX)
            XCTAssertEqual(l.frame.midY, r.frame.midY, accuracy: 3)
            XCTAssertGreaterThan(l.frame.midY, previousY)
            XCTAssertGreaterThanOrEqual(l.frame.height, 44)
            previousY = l.frame.midY
        }
        XCTAssertFalse(app.buttons["月"].exists)
        let periodFrame = five.frame
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertTrue(five.isHittable)
        XCTAssertEqual(five.frame.midX, periodFrame.midX, accuracy: 4)
        XCTAssertEqual(five.frame.midY, periodFrame.midY, accuracy: 4)
        five.tap()
        XCTAssertTrue(five.waitForNonExistence(timeout: 5))
        XCTAssertEqual(periodMenu.value as? String, "5分")
        periodMenu.tap()
        XCTAssertTrue(five.waitForExistence(timeout: 5))
        XCTAssertTrue(five.isSelected)
        five.tap()
        XCTAssertTrue(five.waitForNonExistence(timeout: 5))
        openDetailTool("合约切换")
        let contractsBar = app.navigationBars["白糖 · 交割月份"]
        XCTAssertTrue(contractsBar.waitForExistence(timeout: 8))
        XCTAssertTrue(contractsBar.isHittable)
        app.swipeFromLeftEdge(y: 0.5)
        XCTAssertTrue(contractsBar.waitForNonExistence(timeout:8))
        requireDetailTitle("CZCE.SR")
        openDetailTool("期权")
        XCTAssertTrue(app.buttons["option.month"].waitForExistence(timeout: 8))
        XCTAssertFalse(element("detail.page.strip").exists)
        app.swipeFromLeftEdge(y: 0.5)
        XCTAssertTrue(app.buttons["option.month"].waitForNonExistence(timeout: 8))
        requireDetailTitle("CZCE.SR")
        openDetailTool("指标")
        XCTAssertTrue(app.buttons["设置"].waitForExistence(timeout: 5))
        app.buttons["设置"].tap()
        XCTAssertTrue(app.navigationBars["指标管理"].waitForExistence(timeout: 8))
        app.buttons["关闭"].tap()
        openDetailTool("交易")
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["快捷开仓"].exists)
        XCTAssertFalse(element("detail.page.strip").exists)
        app.swipeFromLeftEdge(y: 0.5)
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        // Wait for modal dismissal to finish, not just for the underlying
        // title to appear in the accessibility hierarchy.
        XCTAssertTrue(app.buttons["关闭"].waitForNonExistence(timeout:8))
        let ready = NSPredicate { _,_ in title.exists && title.isHittable }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:ready,object:nil)],timeout:8),.completed)
        let viewport = element("detail.viewport")
        XCTAssertTrue(viewport.exists)
        // Native edge return is restored after child navigation.
        app.swipeFromLeftEdge(y: 0.45)
        XCTAssertTrue(app.buttons["切换行情列表"].waitForExistence(timeout: 8), "Native edge returns after child navigation")
    }

    // Independent of the repeated pinch test: exercise real native contract
    // paging even if an earlier chart interaction or child navigation fails.
    func testImmersiveNativeVerticalPaging() throws {
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive"]
        app.launch()
        app.buttons["切换行情列表"].tap()
        app.buttons["全部商品"].tap()
        let row = element("immersive.home.CZCE.SR")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        requireDetailTitle("CZCE.SR")
        _ = try visibleRange()
        drag(0.22, 0.45, to: 0.65, 0.46)
        requireDetailTitle("CZCE.SR")
        dragPriceAxis(up: true)
        requireDetailTitle("DCE.m")
        _ = try visibleRange()
        dragPriceAxis(up: false)
        requireDetailTitle("CZCE.SR")
        _ = try visibleRange()
    }

    // A real partial native edge pop must cancel without changing the selected
    // page or geometry, followed by a real completed pop. No unrelated suite.
    func testDetailInteractiveEdgeReturn() throws {
        openImmersiveFixture(["-native-return-probe", "-vela-input-diagnostics"])
        let viewport = element("detail.viewport")
        let row = element("immersive.home.CZCE.SR")
        let chart = element("vela.chart.surface")
        XCTAssertTrue(chart.waitForExistence(timeout: 10) && chart.isHittable)
        // WebView existence is not render readiness. The first run's screen
        // recording showed its initial bars appearing during the physical drag.
        _ = try visibleRange()
        let ready = NSPredicate { _, _ in
            (viewport.value as? String ?? "").contains("native-return:ready")
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 8), .completed,
                       "System interactive edge must be attached before testing")
        let original = viewport.frame
        let chartFrame = chart.frame
        let contract = app.buttons["detail.contract.CZCE.SR"].label
        let beforeRange = try visibleRange()
        let realViewport = app.staticTexts["vela.viewport"]
        let beforeInput = realViewport.value as? String ?? ""
        // Slow short movement then hold: release velocity is not a fling.
        point(0.002, 0.45).press(forDuration: 0.02, thenDragTo: point(0.20, 0.45),
                                withVelocity: .slow, thenHoldForDuration: 0.55)
        requireDetailTitle("CZCE.SR")
        let cancelled = NSPredicate { _, _ in
            (viewport.value as? String ?? "").contains("native-return:cancelled;progress=true;isolated=true")
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: cancelled, object: nil)], timeout: 8), .completed,
                       "A real native interactive animation must progress and cancel; probe=\(String(describing: viewport.value))")
        XCTAssertEqual(app.buttons["detail.contract.CZCE.SR"].label, contract)
        XCTAssertEqual(viewport.frame.width, original.width, accuracy: 1)
        XCTAssertEqual(viewport.frame.height, original.height, accuracy: 1)
        XCTAssertEqual(chart.frame.height, chartFrame.height, accuracy: 1)
        XCTAssertFalse(row.isHittable)
        let afterRange = try visibleRange()
        XCTAssertEqual(afterRange.0, beforeRange.0, accuracy: 1, "Cancelled edge must not pan chart's left bound")
        XCTAssertEqual(afterRange.1, beforeRange.1, accuracy: 1, "Cancelled edge must not pan chart's right bound")
        XCTAssertEqual(realViewport.value as? String ?? "", beforeInput,
                       "Physical screen-edge contact must not reach WebKit at all")
        // Positive control: immediately beside the reserved 20pt strip,
        // interior rightward pan must still reach Vela and move to older bars.
        drag(0.08, 0.45, to: 0.65, 0.45)
        requireDetailTitle("CZCE.SR")
        let interiorPan = NSPredicate { _, _ in
            let parts = realViewport.label.split(separator: ",").compactMap { Double($0) }
            let input = realViewport.value as? String ?? ""
            return parts.count == 2 && parts[1] < afterRange.1 &&
                input != beforeInput && input.contains("pointerHistory") && input.contains("touchHistory")
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: interiorPan, object: nil)], timeout: 8), .completed,
                       "Interior pan must still reach WebKit and change actual viewport")
        app.swipeFromLeftEdge(y: 0.45)
        XCTAssertTrue(row.waitForExistence(timeout: 8) && row.isHittable, "Completed native edge returns to existing list")
        row.tap()
        requireDetailTitle("CZCE.SR")
        app.buttons["detail.contract.CZCE.SR"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8) && row.isHittable, "Existing tap return remains available")
    }

    func testImmersiveNativeReturnAndBadge() throws {
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive", "-vela-input-diagnostics"]
        app.launch()
        app.buttons["切换行情列表"].tap()
        app.buttons["全部商品"].tap()
        let row = element("immersive.home.CZCE.SR")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let title = app.buttons["detail.contract.CZCE.SR"]
        requireDetailTitle("CZCE.SR")
        // The real rendered range must change as well as the page surviving.
        // Cover ordinary two-finger zoom before selecting any drawing tool.
        let chartSurface = element("vela.chart.surface")
        XCTAssertTrue(chartSurface.waitForExistence(timeout: 10) && chartSurface.isHittable)
        let plot = element("vela.pinch.interior")
        XCTAssertTrue(plot.waitForExistence(timeout: 5))
        XCTAssertTrue(chartSurface.frame.contains(plot.frame) && !plot.frame.isEmpty)
        for scale: CGFloat in [2.0, 0.5, 2.0, 0.5] {
            let before = try visibleMinutes()
            let inputBefore = app.staticTexts["vela.viewport"].value as? String ?? ""
            // Exercise the plot itself, not the enclosing pager/header.
            plot.pinch(withScale: scale, velocity: scale < 1 ? -1 : 1)
            XCTAssertTrue(title.exists && title.isHittable, "Chart pinch must not navigate back")
            XCTAssertFalse(row.isHittable, "Market list must not be exposed by chart pinch")
            let changed = NSPredicate { _, _ in
                let parts = self.app.staticTexts["vela.viewport"].label.split(separator: ",").compactMap { Double($0) }
                guard parts.count == 2, parts[1] > parts[0] else { return false }
                let minutes = (parts[1] - parts[0]) / 60000
                return scale > 1 ? minutes < before : minutes > before
            }
            let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: changed, object: nil)], timeout: 5)
            let inputAfter = app.staticTexts["vela.viewport"].value as? String ?? ""
            print("PINCH_ATTEMPT scale=\(scale) beforeMinutes=\(before) result=\(result.rawValue) inputChanged=\(inputBefore != inputAfter) chart=\(chartSurface.frame)")
            print("PINCH_INPUT_TRACE \(inputAfter.isEmpty ? "unavailable" : inputAfter)")
            let trace = try JSONSerialization.jsonObject(with: Data(inputAfter.utf8)) as? [String: Any]
            let history = trace?["pointerHistory"] as? [[String: Any]]
            XCTAssertNotEqual(inputAfter, inputBefore)
            XCTAssertEqual(history?.last?["maxContacts"] as? Int, 2, "Pinch must deliver two simultaneous contacts")
            if result != .completed {
                let actual = app.staticTexts["vela.viewport"].label
                print("PINCH_RANGE_FAILURE scale=\(scale) beforeMinutes=\(before) actualRange=\(actual) chart=\(element("vela.chart.surface").frame)")
            }
            XCTAssertEqual(result, .completed,
                           "Pinch must change the actual chart range in the requested direction")
        }
        let latest = try visibleRange()
        drag(0.20, 0.45, to: 0.60, 0.45)
        XCTAssertTrue(title.exists, "Interior chart pan must not return")
        let older = NSPredicate { _, _ in
            let parts = self.app.staticTexts["vela.viewport"].label.split(separator: ",").compactMap { Double($0) }
            return parts.count == 2 && parts[1] < latest.1
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: older, object: nil)], timeout: 5), .completed,
                       "Interior rightward pan must move the real chart toward older bars")
        drag(0.08, 0.45, to: 0.65, 0.45)
        XCTAssertTrue(title.exists, "Near-edge chart pan must not return")
        drag(0.65, 0.45, to: 0.08, 0.45)
        XCTAssertTrue(title.exists, "Leftward chart pan must not return")
        // Main and study plots do not page; the right price axis owns paging.
        dragPriceAxis(up: true)
        requireDetailTitle("DCE.m")
        dragPriceAxis(up: false)
        requireDetailTitle("CZCE.SR")
        app.swipeFromLeftEdge(y: 0.45)
        XCTAssertTrue(row.waitForExistence(timeout: 8) && row.isHittable, "Full edge swipe must return")
        row.tap()
        requireDetailTitle("CZCE.SR")
        title.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8), "Header return remains available")
    }

    func testImmersiveFavoriteReorder() {
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive"]
        app.launch()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "immersive.home."))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 8))
        func order() -> [String] {
            rows.allElementsBoundByIndex.filter { $0.isHittable }.sorted { $0.frame.minY < $1.frame.minY }.map(\.identifier)
        }
        let original = order()
        guard original.count >= 3 else { XCTFail("Expected three visible favorite rows"); return }
        XCTAssertEqual(Set(original).count, original.count)
        // Read a single accessibility snapshot while List animates; do
        // not resolve moving rows repeatedly by index during that interval.
        // Once settled, check the live hittable order as before.
        func snapshotOrder() -> [String] {
            guard let list = try? app.collectionViews["immersive.home.list"].snapshot() else { return [] }
            func buttons(_ node: XCUIElementSnapshot) -> [XCUIElementSnapshot] {
                if node.elementType == .button && node.identifier.hasPrefix("immersive.home.") { return [node] }
                return node.children.flatMap { buttons($0) }
            }
            let sorted = buttons(list).sorted { $0.frame.minY < $1.frame.minY }
            print("REORDER_SNAPSHOT", sorted.map { ($0.identifier, $0.frame) })
            return sorted.map(\.identifier)
        }
        func moveCell(_ from: Int, _ to: Int, landing: CGFloat) {
            let cells = app.collectionViews["immersive.home.list"].cells
            let source = cells.element(boundBy: from), target = cells.element(boundBy: to)
            XCTAssertTrue(source.exists && target.exists)
            let start = source.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let end = target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: landing))
            print("FAVORITE_DRAG start=\(start.screenPoint) end=\(end.screenPoint)")
            start.press(forDuration: 1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.4)
        }
        moveCell(0, 2, landing: 0.9)
        let expected = Array(original.dropFirst(1).prefix(2)) + [original[0]] + Array(original.dropFirst(3))
        let changed = NSPredicate { _, _ in snapshotOrder() == expected }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: changed, object: nil)], timeout: 8)
        if result != .completed { print("FAVORITE_REORDER_FAILED original=\(original) expected=\(expected) actual=\(order())\n\(app.debugDescription)") }
        XCTAssertEqual(result, .completed)
        let reordered = order()
        XCTAssertEqual(reordered, expected)
        app.terminate()
        app.launch()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(order(), reordered, "Favorite order was not persisted")
        // Reverse the move, then prove ordinary tap still enters the selected
        // contract rather than being swallowed by the reorder recognizer.
        moveCell(2, 0, landing: 0.1)
        let restored = NSPredicate { _, _ in snapshotOrder() == original }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: restored, object: nil)], timeout: 8), .completed)
        XCTAssertEqual(order(), original)
        app.buttons[original[0]].tap()
        requireDetailTitle(String(original[0].dropFirst("immersive.home.".count)))
        app.buttons["detail.contract." + String(original[0].dropFirst("immersive.home.".count))].tap()
        XCTAssertTrue(app.buttons[original[0]].waitForExistence(timeout: 8))
        // Also exercise a physical tap on the row's text/badge, rather than
        // relying exclusively on the accessibility element's default point.
        app.buttons[original[1]].coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        requireDetailTitle(String(original[1].dropFirst("immersive.home.".count)))
    }

    private func openImmersiveFixture(_ extra: [String]) {
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive"] + extra
        app.launch()
        app.buttons["切换行情列表"].tap()
        app.buttons["全部商品"].tap()
        let row = element("immersive.home.CZCE.SR")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        requireDetailTitle("CZCE.SR")
    }

    private func openDetailTool(_ name: String) {
        if name == "指标" {
            let chart = element("vela.chart.surface")
            XCTAssertTrue(chart.waitForExistence(timeout: 10))
            chart.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.45)).doubleTap()
            return
        }
        if name == "交易" {
            let chart = element("vela.chart.surface")
            XCTAssertTrue(chart.waitForExistence(timeout: 10))
            let start = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.45))
            start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: -70, dy: 0)),
                        withVelocity: .fast, thenHoldForDuration: 0)
            return
        }
        let tools = app.buttons["图表工具"]
        XCTAssertTrue(tools.waitForExistence(timeout: 10))
        tools.tap()
        let entry = app.buttons[name]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertTrue(entry.isHittable)
        entry.tap()
    }

    func testDrawingScrollUnderRefresh() {
        openImmersiveFixture(["-menu-scroll-probe"])
        openDetailTool("画线")
        let scroll = app.scrollViews["drawing.menu.scroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        for _ in 0..<6 {
            let row = app.buttons["重做"]
            if !row.isHittable || !scroll.frame.contains(row.frame) { scroll.swipeUp() }
        }
        let redo = app.buttons["重做"]
        XCTAssertTrue(redo.isHittable)
        XCTAssertTrue(scroll.frame.insetBy(dx: -1, dy: -1).contains(redo.frame))
        let y = redo.frame.midY
        // Allow ordinary chart refresh / layout cycles while the menu is open.
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertTrue(redo.isHittable)
        XCTAssertEqual(redo.frame.midY, y, accuracy: 4)
        redo.tap()
    }

    func testCompactDetailTools() {
        openImmersiveFixture([])
        XCTAssertFalse(element("detail.action.capsule").exists)
        let tools = app.buttons["图表工具"]
        XCTAssertTrue(tools.waitForExistence(timeout: 5) && tools.isHittable)
        tools.tap()
        let entries = ["期权", "龙虎榜", "画线", "合约切换"].map { app.buttons[$0] }
        for entry in entries {
            XCTAssertTrue(entry.waitForExistence(timeout: 5) && entry.isHittable)
            XCTAssertLessThanOrEqual(entry.frame.width, 210)
            XCTAssertGreaterThanOrEqual(entry.frame.height, 44)
        }
        for index in 1..<entries.count {
            XCTAssertLessThan(entries[index-1].frame.midY, entries[index].frame.midY)
        }
        XCTAssertFalse(app.buttons["行情概览"].exists)
        XCTAssertFalse(app.buttons["期限结构"].exists)
        XCTAssertFalse(app.buttons["指标设置"].exists, "No duplicate header indicator entry")
    }

    func testClassicPaletteReplacesLight() {
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive"]
        app.launch()
        let more = app.buttons["更多"]
        XCTAssertTrue(more.waitForExistence(timeout: 8) && more.isHittable)
        more.tap()
        let settings = app.buttons["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5) && settings.isHittable)
        settings.tap()
        let appearance = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "外观与配色")).firstMatch
        XCTAssertTrue(appearance.waitForExistence(timeout: 5) && appearance.isHittable)
        appearance.tap()
        let preset = app.buttons["appearance.theme.classic"]
        XCTAssertTrue(preset.waitForExistence(timeout: 5) && preset.isHittable)
        XCTAssertFalse(app.buttons["appearance.theme.light"].exists)
        for id in ["dark", "wenhua", "navy"] {
            XCTAssertTrue(app.buttons["appearance.theme." + id].exists)
        }
        preset.tap()
        XCTAssertTrue(preset.isSelected)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Classic palette selection"
        capture.lifetime = .keepAlways
        add(capture)
        let back = app.navigationBars["外观与配色"].buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5) && back.isHittable)
        back.tap()
        let settingsBack = app.navigationBars["设置"].buttons.firstMatch
        XCTAssertTrue(settingsBack.waitForExistence(timeout: 5) && settingsBack.isHittable)
        settingsBack.tap()
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        app.buttons["切换行情列表"].tap()
        app.buttons["全部商品"].tap()
        let row = element("immersive.home.CZCE.SR")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        requireDetailTitle("CZCE.SR")
        // A WebKit remote AX snapshot was interrupted while resolving the
        // debug viewport label in CI run 51782148956. Verify the actual rendered
        // pixels instead of depending on the remote accessibility server.
        // The offline fixture's candles are all rising, so red outlines in the
        // plot plus the original charcoal background prove a real painted chart.
        func classicChartPixels(_ screenshot: XCUIScreenshot) -> (background: Int, rising: Int, total: Int) {
            guard let image = screenshot.image.cgImage,
                  let space = CGColorSpace(name: CGColorSpace.sRGB) else { return (0, 0, 0) }
            let width = image.width, height = image.height
            guard let context = CGContext(data: nil, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                  let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return (0, 0, 0) }
            context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            var background = 0, rising = 0, total = 0
            // Exclude the app chrome, status bar, right axis and bottom edge.
            for y in stride(from: height / 4, to: height * 3 / 4, by: 2) {
                for x in stride(from: width / 10, to: width * 4 / 5, by: 2) {
                    let offset = y * context.bytesPerRow + x * 4
                    let r = Int(data[offset]), g = Int(data[offset + 1]), b = Int(data[offset + 2])
                    total += 1
                    if abs(r - 0x11) <= 5 && abs(g - 0x13) <= 5 && abs(b - 0x18) <= 5 { background += 1 }
                    if abs(r - 0xFF) <= 20 && abs(g - 0x5B) <= 20 && abs(b - 0x5B) <= 20 { rising += 1 }
                }
            }
            return (background, rising, total)
        }
        let deadline = Date().addingTimeInterval(30)
        var rendered = false
        repeat {
            rendered = autoreleasepool {
                let snapshot = XCUIScreen.main.screenshot()
                let counts = classicChartPixels(snapshot)
                let painted = counts.total > 0 && counts.background * 2 > counts.total && counts.rising >= 20
                if painted {
                    let chartCapture = XCTAttachment(screenshot: snapshot)
                    chartCapture.name = "Immersive chart with classic palette"
                    chartCapture.lifetime = .keepAlways
                    add(chartCapture)
                    print("CLASSIC_CHART_PIXELS background=\(counts.background) rising=\(counts.rising) total=\(counts.total)")
                }
                return painted
            }
            if !rendered { Thread.sleep(forTimeInterval: 0.5) }
        } while !rendered && Date() < deadline
        if !rendered {
            let failed = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            failed.name = "Classic chart pixel evidence failure"
            failed.lifetime = .keepAlways
            add(failed)
        }
        XCTAssertTrue(rendered, "Vela must actually paint the classic charcoal background and red rising candles")
        // Actual classic layout screenshots for the same two pre-existing
        // themes, with offline fixture data and no trading or network action.
        for mode in ["dark", "wenhua"] {
            app.terminate()
            app.launchArguments = ["-detail-pager-ui-test", "-qihui.appearance.mode.v1", mode]
            app.launch()
            let all = app.buttons["全部品种"]
            XCTAssertTrue(all.waitForExistence(timeout: 8) && all.isHittable)
            all.tap()
            XCTAssertTrue(app.cells.element(boundBy: 0).waitForExistence(timeout: 8))
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "Classic layout - " + mode + " palette"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testRetiredMarketInsightEntry() {
        for immersive in [true, false] {
            app.launchArguments = ["-detail-pager-ui-test"] + (immersive ? ["-test-immersive"] : [])
            app.launch()
            if immersive {
                let more = app.buttons["更多"]
                XCTAssertTrue(more.waitForExistence(timeout: 8) && more.isHittable)
                more.tap()
                XCTAssertTrue(app.buttons["财经日历"].waitForExistence(timeout: 5) && app.buttons["财经日历"].isHittable)
                XCTAssertFalse(app.buttons["市场洞察"].exists)
                XCTAssertTrue(app.buttons["交易"].isHittable)
                XCTAssertTrue(app.buttons["设置"].isHittable)
            } else {
                let calendar = app.buttons["金融日历"]
                XCTAssertTrue(calendar.waitForExistence(timeout: 8) && calendar.isHittable)
                XCTAssertFalse(app.buttons["更多"].exists)
                XCTAssertFalse(app.buttons["交易中心"].exists)
                XCTAssertFalse(app.buttons["市场洞察"].exists)
            }
            XCTAssertFalse(app.buttons["外盘"].exists)
            app.terminate()
        }
    }

    func testRetiredOverviewAndTermEntries() {
        openImmersiveFixture([])
        let tools = app.buttons["图表工具"]
        XCTAssertTrue(tools.waitForExistence(timeout: 5) && tools.isHittable)
        tools.tap()
        let ranking = app.buttons["龙虎榜"]
        XCTAssertTrue(ranking.waitForExistence(timeout: 5) && ranking.isHittable)
        XCTAssertFalse(app.buttons["行情概览"].exists)
        XCTAssertFalse(app.buttons["期限结构"].exists)
        XCTAssertLessThanOrEqual(ranking.frame.width, 150, "Immersive detail menu must not reserve excessive horizontal space")
        ranking.tap()
        XCTAssertTrue(app.buttons["多头"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["analysis.term"].exists)
        app.terminate()
        launch(light: false)
        enter(0)
        requireDetailTitle(ids[0])
        let classicTools = app.buttons["图表工具"]
        XCTAssertTrue(classicTools.waitForExistence(timeout: 5) && classicTools.isHittable)
        classicTools.tap()
        XCTAssertTrue(app.buttons["画线"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["合约切换"].isHittable)
        XCTAssertFalse(app.buttons["期权"].exists)
        let classicRanking = app.buttons["龙虎榜"]
        XCTAssertTrue(classicRanking.waitForExistence(timeout: 5) && classicRanking.isHittable)
        XCTAssertFalse(app.buttons["行情概览"].exists)
        XCTAssertFalse(app.buttons["期限结构"].exists)
        classicRanking.tap()
        XCTAssertTrue(app.buttons["多头"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["analysis.term"].exists)
    }

    func testIndicatorPopoverBottomAnchor() {
        openImmersiveFixture(["-menu-scroll-probe"])
        let chart = element("vela.chart.surface")
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        XCTAssertFalse(element("detail.action.capsule").exists)
        let axis = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.45))
        axis.doubleTap()
        let panel = app.scrollViews["indicator.menu.scroll"]
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        let settings = app.buttons["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5) && settings.isHittable)
        XCTAssertGreaterThan(settings.frame.midY, chart.frame.minY + chart.frame.height * 0.65,
                             "Indicator panel must be anchored at the bottom of the chart")
    }

    func testPriceAxisIndicatorMenu() {
        openImmersiveFixture(["-menu-scroll-probe"])
        let chart = element("vela.chart.surface")
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        XCTAssertFalse(element("detail.action.capsule").exists)
        let panel = app.scrollViews["indicator.menu.scroll"]
        let axis = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.45))
        axis.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertFalse(panel.exists, "A single clean tap must not open settings")
        axis.doubleTap()
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        XCTAssertTrue(element("indicator.group.main").exists)
        let settings = app.buttons["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(settings.frame.midY, chart.frame.minY + chart.frame.height * 0.65,
                             "The indicator popover must open above the lower chart anchor, not from the header")
        for title in ["EMA", "MACD"] {
            let row = app.buttons[title]
            for _ in 0..<5 { if !row.isHittable { panel.swipeUp() } }
            XCTAssertTrue(row.isHittable && row.isSelected)
            row.tap()
            XCTAssertTrue(panel.exists)
            XCTAssertFalse(row.isSelected)
        }
        XCTAssertTrue(element("indicator.group.sub").exists)
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.15)).tap()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
        // The identical native double tap remains available with all indicators off.
        axis.doubleTap()
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        let macd = app.buttons["MACD"]
        for _ in 0..<5 { if !macd.isHittable { panel.swipeUp() } }
        XCTAssertTrue(macd.isHittable)
        XCTAssertFalse(macd.isSelected)
        macd.tap()
        XCTAssertTrue(macd.isSelected)
        XCTAssertTrue(app.buttons["设置"].isHittable)
    }

    func testIndicatorScrollUnderRefresh() {
        openImmersiveFixture(["-menu-scroll-probe"])
        openDetailTool("指标")
        let indicators = app.scrollViews["indicator.menu.scroll"]
        XCTAssertTrue(indicators.waitForExistence(timeout: 5))
        let roc = app.buttons["ROC"]
        for _ in 0..<6 { if !roc.isHittable || !indicators.frame.contains(roc.frame) { indicators.swipeUp() } }
        XCTAssertTrue(roc.isHittable)
        XCTAssertTrue(indicators.frame.insetBy(dx: -1, dy: -1).contains(roc.frame))
        let indicatorY = roc.frame.midY
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertTrue(roc.isHittable)
        XCTAssertEqual(roc.frame.midY, indicatorY, accuracy: 4)
        roc.tap()
        XCTAssertTrue(indicators.exists, "Indicator toggling must not dismiss its popover")
        XCTAssertTrue(roc.isHittable)
        XCTAssertEqual(roc.frame.midY, indicatorY, accuracy: 4)
        XCTAssertTrue(app.buttons["设置"].isHittable)
        app.buttons["设置"].tap()
        XCTAssertTrue(app.navigationBars["指标管理"].waitForExistence(timeout: 8))
        app.buttons["关闭"].tap()
    }

    func testTradeOptionEntryVisibilityPreference() {
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive", "-trade-feedback-layout-test"]
        app.launch()
        let more = app.buttons["更多"]
        func menu(_ choice: String) {
            XCTAssertTrue(more.waitForExistence(timeout: 8) && more.isHittable)
            more.tap()
            let entry = app.buttons[choice]
            XCTAssertTrue(entry.waitForExistence(timeout: 5) && entry.isHittable)
            entry.tap()
        }
        func setVisibility(_ visible: Bool) {
            menu("设置")
            let general = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "常规设置")).firstMatch
            XCTAssertTrue(general.waitForExistence(timeout: 5))
            general.tap()
            let toggle = app.switches["显示期权入口"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            let expected = visible ? "1" : "0"
            XCTAssertTrue(toggle.isHittable)
            if toggle.value as? String != expected {
                // SwiftUI exposes the entire labelled form row as the Switch.
                // Hit the trailing native switch control, not the row's midpoint.
                print("OPTION_SWITCH_FRAME", toggle.frame)
                toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            }
            let changed = NSPredicate { _, _ in toggle.value as? String == expected }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: changed, object: nil)], timeout: 5), .completed)
            XCTAssertEqual(toggle.value as? String, expected)
            // Use native Back buttons; edge-return gestures are not under test here.
            let generalBack = app.navigationBars["常规设置"].buttons.firstMatch
            XCTAssertTrue(generalBack.waitForExistence(timeout: 5) && generalBack.isHittable)
            generalBack.tap()
            let settingsBack = app.navigationBars["设置"].buttons.firstMatch
            XCTAssertTrue(settingsBack.waitForExistence(timeout: 8) && settingsBack.isHittable)
            settingsBack.tap()
            XCTAssertTrue(more.waitForExistence(timeout: 8))
        }
        func verifyTrade(_ visible: Bool) {
            menu("交易")
            let future = app.buttons["trade.product.future"]
            let option = app.buttons["trade.product.option"]
            XCTAssertTrue(future.waitForExistence(timeout: 8) && future.isHittable)
            if visible {
                XCTAssertTrue(option.waitForExistence(timeout: 5) && option.isHittable)
            } else {
                XCTAssertTrue(option.waitForNonExistence(timeout: 5))
            }
            app.swipeFromLeftEdge(y: 0.5)
            XCTAssertTrue(more.waitForExistence(timeout: 8))
        }
        func verifyImmersiveDetail(_ visible: Bool) {
            app.buttons["切换行情列表"].tap()
            app.buttons["全部商品"].tap()
            let row = element("immersive.home.CZCE.SR")
            XCTAssertTrue(row.waitForExistence(timeout: 8) && row.isHittable)
            row.tap()
            requireDetailTitle("CZCE.SR")
            let tools = app.buttons["图表工具"]
            XCTAssertTrue(tools.waitForExistence(timeout: 8) && tools.isHittable)
            tools.tap()
            let ranking = app.buttons["龙虎榜"]
            XCTAssertTrue(ranking.waitForExistence(timeout: 5) && ranking.isHittable)
            XCTAssertFalse(app.buttons["行情概览"].exists)
            XCTAssertFalse(app.buttons["期限结构"].exists)
            let option = app.buttons["期权"]
            if visible { XCTAssertTrue(option.waitForExistence(timeout: 5) && option.isHittable) }
            else { XCTAssertTrue(option.waitForNonExistence(timeout: 5)) }
        }
        func verifyClassicDetail(_ visible: Bool) {
            app.terminate()
            launch(light: false)
            enter(0)
            requireDetailTitle(ids[0])
            XCTAssertFalse(app.buttons["classic.detail.trade"].exists)
            let tools = app.buttons["图表工具"]
            XCTAssertTrue(tools.waitForExistence(timeout: 5) && tools.isHittable)
            tools.tap()
            XCTAssertTrue(app.buttons["龙虎榜"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["期权"].exists, "Classic detail menu contains only the three owner-approved entries")
        }
        func launchImmersive() {
            app.terminate()
            app.launchArguments = ["-detail-pager-ui-test", "-test-immersive", "-trade-feedback-layout-test"]
            app.launch()
        }
        setVisibility(false)
        verifyTrade(false)
        verifyImmersiveDetail(false)
        verifyClassicDetail(false) // preference survives restart and style changes
        launchImmersive()
        setVisibility(true)
        verifyTrade(true)
        verifyImmersiveDetail(true)
        verifyClassicDetail(true)
    }

    func testHoldingNameLongPressOpensExactChartWithoutSelecting() {
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive",
                               "-pinned-quote-ui-test", "-holding-chart-acceptance-test"]
        app.launch()
        let more = app.buttons["更多"]
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        more.tap()
        app.buttons["交易"].tap()
        let future = app.buttons["trade.product.future"]
        XCTAssertTrue(future.waitForExistence(timeout: 8))
        let soy = app.buttons["豆粕2705 多"]
        let sugar = app.buttons["白糖2705 空"]
        XCTAssertTrue(soy.waitForExistence(timeout: 8) && soy.isHittable)
        XCTAssertTrue(sugar.waitForExistence(timeout: 8) && sugar.isHittable)
        // Use physical name-cell coordinates, not accessibility actions, to
        // verify the exclusive production tap/long-press gesture.
        soy.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        let selectedSoy = app.buttons["豆粕2705"]
        XCTAssertTrue(selectedSoy.waitForExistence(timeout: 5))
        let quantity = app.textFields["手数"]
        XCTAssertEqual(quantity.value as? String, "2")
        XCTAssertFalse(app.buttons["detail.contract.DCE.m"].exists)
        sugar.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).press(forDuration: 1.0)
        requireDetailTitle("CZCE.SR")
        let title = app.buttons["detail.contract.CZCE.SR"]
        XCTAssertTrue(title.label.contains("白糖2705"), "Must display exact holding delivery, not main 2701")
        let chart = element("vela.chart.surface")
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        let price = app.staticTexts["detail.last"]
        XCTAssertTrue(price.waitForExistence(timeout: 5))
        let ready = NSPredicate { _, _ in price.exists && price.label == Double(3126).formatted() }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 8), .completed)
        app.swipeFromLeftEdge(y: 0.5)
        XCTAssertTrue(future.waitForExistence(timeout: 8))
        XCTAssertTrue(selectedSoy.exists && selectedSoy.isHittable, "Long press must not select the held contract")
        XCTAssertEqual(quantity.value as? String, "2")
        sugar.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["白糖2705"].waitForExistence(timeout: 5))
        XCTAssertEqual(quantity.value as? String, "3", "Short tap must retain immediate selection behavior")
        XCTAssertFalse(title.exists, "Short tap must not navigate")
    }

    func testPinnedQuoteReconnectNotice() {
        openImmersiveFixture(["-pinned-quote-ui-test", "-reconnect-notice-acceptance-test"])
        let notice = app.staticTexts["detail.reconnecting"]
        XCTAssertFalse(notice.exists, "Healthy initial product page must not show reconnecting")
        openDetailTool("合约切换")
        XCTAssertTrue(app.navigationBars["白糖 · 交割月份"].waitForExistence(timeout: 8))
        let target = app.staticTexts["白糖2705"]
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        target.tap()
        // Fixture emits an initial SSE frame, fails once, does a delayed
        // HTTP fallback, then emits a newer full quote on the reconnected SSE.
        XCTAssertTrue(notice.waitForExistence(timeout: 8), "Must show reconnecting during an actual fixture stream failure")
        XCTAssertEqual(notice.label, "重连中")
        XCTAssertTrue(notice.waitForNonExistence(timeout: 8), "Must clear only when the stream reconnects")
        let price = app.staticTexts["detail.last"]
        let ready = NSPredicate { _, _ in price.exists && price.label == Double(3126).formatted() }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 8), .completed)
    }

    func testOwnerTradeLoginStatusSheet() {
        // Enter the same real trade/account sheet via the existing home menu.
        // Price-axis swipe is not part of this status-only acceptance.
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive", "-trade-feedback-layout-test"]
        app.launch()
        let more = app.buttons["更多"]
        XCTAssertTrue(more.waitForExistence(timeout: 8) && more.isHittable)
        more.tap()
        let entry = app.buttons["交易"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5) && entry.isHittable)
        entry.tap()
        let probe = app.buttons["trade.feedback.probe"]
        XCTAssertTrue(probe.waitForExistence(timeout: 15))
        let account = app.buttons["账户明细与设置"]
        XCTAssertTrue(account.waitForExistence(timeout: 8) && account.isHittable)
        account.tap()
        XCTAssertTrue(app.staticTexts["账户权益"].waitForExistence(timeout: 8))
        func row(_ label: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
        }
        // New status rows live below the existing account information. Verify
        // each displayed native field and offline placeholder; a missing value
        // must never appear as a confirmed login.
        for label in ["交易连接", "天勤认证（本次初始化）", "待确认", "银河前置最近通知",
                      "无独立确认回执", "开盘前重登", "尚无结果"] {
            let field = row(label)
            for _ in 0..<4 {
                if field.exists { break }
                app.swipeUp()
            }
            XCTAssertTrue(field.waitForExistence(timeout: 5), "Missing account status field: \(label)")
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Trade login status sheet: offline, no invented online state"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["关闭"].tap()
        XCTAssertTrue(probe.waitForExistence(timeout: 8))
    }

    func testTradeFeedbackAnchorAndTimeout() {
        openImmersiveFixture(["-trade-feedback-layout-test"])
        openDetailTool("交易")
        let probe = app.buttons["trade.feedback.probe"]
        XCTAssertTrue(probe.waitForExistence(timeout: 8))
        element("trade.account.summary").tap()
        XCTAssertTrue(app.staticTexts["账户权益"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["可用资金"].exists)
        XCTAssertTrue(app.staticTexts["占用保证金"].exists)
        XCTAssertTrue(app.staticTexts["风险度"].exists)
        XCTAssertTrue(app.buttons["退出账户"].exists)
        app.buttons["关闭"].tap()
        XCTAssertTrue(probe.waitForExistence(timeout: 8))
        // Real pushed profit calendar, no account login or order mutation.
        let profit = app.buttons["平仓盈亏"]
        XCTAssertTrue(profit.waitForExistence(timeout: 8) && profit.isHittable)
        profit.tap()
        let calendar = app.staticTexts["盈亏日历"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 8))
        XCTAssertFalse(app.navigationBars["盈亏日历"].exists)
        app.swipeFromLeftEdge(y: 0.5)
        XCTAssertTrue(calendar.waitForNonExistence(timeout: 8), "Profit calendar must return by physical left-edge swipe")
        XCTAssertTrue(probe.waitForExistence(timeout: 8) && probe.isHittable)
        let tab = app.buttons["trade.record.tab.持仓"]
        let order = app.buttons["trade.record.tab.委托"]
        XCTAssertTrue(tab.isHittable)
        XCTAssertTrue(order.isHittable)
        let baseline = tab.frame
        let banner = element("trade.feedback.banner")
        probe.tap()
        XCTAssertTrue(banner.waitForExistence(timeout: 2))
        let visible = banner.frame
        XCTAssertGreaterThanOrEqual(visible.minY, baseline.maxY - 2)
        XCTAssertLessThan(visible.minY, baseline.maxY + 30)
        XCTAssertLessThan(visible.maxY, app.frame.maxY - 35)
        order.tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 6))
        XCTAssertEqual(tab.frame.minY, baseline.minY, accuracy: 2)
        app.swipeFromLeftEdge(y: 0.5)
        XCTAssertTrue(probe.waitForNonExistence(timeout: 8), "Trade must support native edge-swipe return")
        requireDetailTitle("CZCE.SR")
    }

    func testRankingEntryIndependentOfMarketData() {
        openImmersiveFixture([])
        openDetailTool("龙虎榜")
        let rankingTab = app.buttons["多头"]
        XCTAssertTrue(rankingTab.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["analysis.term"].exists)
        app.swipeFromLeftEdge(y: 0.5)
        XCTAssertTrue(rankingTab.waitForNonExistence(timeout: 8))
        requireDetailTitle("CZCE.SR")
        app.buttons["图表工具"].tap()
        XCTAssertTrue(app.buttons["龙虎榜"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["期限结构"].exists)
        XCTAssertFalse(app.buttons["行情概览"].exists)
    }

    func testImmersiveDrawingPinch() throws {
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive"]
        app.launch()
        app.buttons["切换行情列表"].tap()
        app.buttons["全部商品"].tap()
        element("immersive.home.CZCE.SR").tap()
        let before = try visibleMinutes()
        openDetailTool("画线")
        app.buttons["水平线"].tap()
        point(0.45, 0.42).tap()
        element("detail.viewport").pinch(withScale: 2.5, velocity: 1)
        let after = try visibleMinutes()
        XCTAssertGreaterThan(after, 0)
        XCTAssertLessThan(after, before, "Completed drawing must not block chart pinch")
        XCTAssertTrue(app.buttons["detail.contract.CZCE.SR"].exists)
    }

    func testHomeScopeMenuUnderRefresh() {
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive", "-home-menu-refresh-probe"]
        app.launch()
        let scope = app.buttons["切换行情列表"]
        XCTAssertTrue(scope.waitForExistence(timeout: 8))
        for name in ["全部商品", "自选", "全部商品"] {
            scope.tap()
            let panel = element("home.scope.panel")
            XCTAssertTrue(panel.waitForExistence(timeout: 5))
            let choice = app.buttons[name]
            XCTAssertTrue(choice.isHittable)
            let frame = choice.frame
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            XCTAssertTrue(choice.isHittable)
            XCTAssertEqual(choice.frame.midY, frame.midY, accuracy: 3)
            choice.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
            XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
            XCTAssertEqual(scope.value as? String, name)
        }
        scope.tap()
        let panel = element("home.scope.panel")
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        point(0.92, 0.75).tap()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
        XCTAssertEqual(scope.value as? String, "全部商品")
    }

    func testHomeMoreMenuUnderRefresh() {
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive", "-home-menu-refresh-probe"]
        app.launch()
        let more = app.buttons["更多"]
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        let marketRow = app.buttons["immersive.home.DCE.m"]
        XCTAssertTrue(marketRow.waitForExistence(timeout: 8))
        let initialQuote = marketRow.label
        let changedQuote = NSPredicate { _, _ in marketRow.label != initialQuote }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: changedQuote, object: nil)], timeout: 5), .completed,
                       "Fixture must actually publish changing quotes")
        let scope = app.buttons["切换行情列表"]
        for option in ["涨幅", "成交量", "日增仓", "自选"] {
            scope.tap()
            XCTAssertFalse(app.buttons["默认"].exists)
            let target = app.buttons[option]
            XCTAssertTrue(target.waitForExistence(timeout: 5))
            XCTAssertTrue(target.isHittable)
            let frame = target.frame
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            XCTAssertTrue(target.isHittable, "Menu must survive quote refresh")
            XCTAssertEqual(target.frame.midX, frame.midX, accuracy: 4)
            XCTAssertEqual(target.frame.midY, frame.midY, accuracy: 4)
            // A physical tap in the blank trailing half of the row must
            // select on the first attempt, not pass through to the live list.
            target.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
            XCTAssertTrue(target.waitForNonExistence(timeout: 5))
            XCTAssertFalse(app.buttons["detail.toolbar.back"].exists)
            scope.tap()
            XCTAssertTrue(target.waitForExistence(timeout: 5))
            XCTAssertTrue(target.isSelected, "Selected sort must persist when the menu is reopened")
            // The selected row must also respond immediately at its leading edge.
            target.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).tap()
            XCTAssertTrue(target.waitForNonExistence(timeout: 5))
        }
        more.tap()
        let panel = element("home.more.panel")
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        for entry in ["交易", "设置", "财经日历"] {
            XCTAssertTrue(app.buttons[entry].isHittable)
        }
        XCTAssertFalse(app.buttons["市场洞察"].exists)
        XCTAssertLessThan(app.buttons["设置"].frame.midY, app.buttons["财经日历"].frame.midY)
        XCTAssertEqual(app.buttons["设置"].frame.maxY, app.buttons["财经日历"].frame.minY, accuracy: 2)
        for entry in ["行情排行", "默认", "涨幅", "成交量", "日增仓"] {
            XCTAssertFalse(app.buttons[entry].exists, "Global menu must not contain list controls")
        }
        point(0.93, 0.75).tap()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["detail.toolbar.back"].exists, "Outside dismissal must not open a market row")
        more.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        app.buttons["财经日历"].tap()
        let calendar = app.navigationBars["财经日历"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 8))
        app.swipeFromLeftEdge(y: 0.5)
        XCTAssertTrue(more.waitForExistence(timeout: 8) && more.isHittable)
        XCTAssertFalse(calendar.exists)
        scope.tap()
        app.buttons["行情排行"].tap()
        XCTAssertTrue(scope.waitForExistence(timeout: 8))
        XCTAssertEqual(scope.value as? String, "行情排行")
        scope.tap()
        app.buttons["成交量"].tap()
        scope.tap()
        XCTAssertTrue(app.buttons["成交量"].isSelected)
        app.buttons["自选"].tap()
        XCTAssertEqual(scope.value as? String, "自选")
        scope.tap()
        XCTAssertTrue(element("home.scope.panel").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["自选"].isSelected)
        XCTAssertFalse(app.buttons["成交量"].isSelected)
        app.buttons["自选"].tap()
    }

    private func swipePriceAxisToTrade() {
        XCTAssertFalse(app.buttons["classic.detail.trade"].exists)
        let chart = element("vela.chart.surface")
        XCTAssertTrue(chart.waitForExistence(timeout: 8) && chart.isHittable)
        let start = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.45))
        start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: -70, dy: 0)),
                    withVelocity: .fast, thenHoldForDuration: 0)
    }

    // Only the owner-reported corner clearance and quote separator colors.
    func testOwnerClassicVolumeCornerClearanceAndGridColors() {
        // Values match the locked Vela quietGridColor palette, not invented UI colors.
        let themes: [(String, Int, Int)] = [("dark", 0x000000, 0x050505),
            ("classic", 0x111318, 0x16181D), ("wenhua", 0x151515, 0x251515),
            ("navy", 0x131C2D, 0x182233)]
        for (mode, background, grid) in themes {
            app.terminate()
            app.launchArguments = ["-detail-pager-ui-test", "-qihui.appearance.mode.v1", mode]
            app.launch()
            app.buttons["全部品种"].tap()
            enter(0)
            requireDetailTitle(ids[0])
            let volume = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "成交量 ")).firstMatch
            XCTAssertTrue(volume.waitForExistence(timeout: 8) && volume.isHittable)
            let rightGap = app.frame.maxX - volume.frame.maxX
            XCTAssertGreaterThanOrEqual(rightGap, 15, "成交量必须避开底部右圆角")
            XCTAssertGreaterThan(volume.frame.midY, app.frame.minY + app.frame.height * 0.88)
            let screen = XCUIScreen.main.screenshot()
            let evidence = XCTAttachment(screenshot: screen)
            evidence.name = "Classic quote corner and grid - " + mode
            evidence.lifetime = .keepAlways
            add(evidence)
            // Crop the footer only. A long horizontal run of the selected
            // theme's grid color is evidence of a rendered separator, not text.
            guard let image = screen.image.cgImage else { XCTFail("Screenshot"); return }
            let sy = CGFloat(image.height) / app.frame.height
            let bottom = (volume.frame.midY - app.frame.minY) * sy
            let rect = CGRect(x: 0, y: max(0, bottom - 72 * sy),
                              width: CGFloat(image.width), height: 79 * sy)
                .integral.intersection(CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height)))
            guard let crop = image.cropping(to: rect),
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: nil, width: crop.width, height: crop.height,
                                      bitsPerComponent: 8, bytesPerRow: crop.width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                  let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { XCTFail("Footer crop"); return }
            ctx.draw(crop, in: CGRect(x: 0, y: 0, width: CGFloat(crop.width), height: CGFloat(crop.height)))
            let shifts = [16, 8, 0]
            var longest = 0
            for y in 0..<crop.height {
                var run = 0
                for x in 0..<crop.width {
                    let offset = y * ctx.bytesPerRow + x * 4
                    var matches = true
                    for c in 0..<3 {
                        let bg = (background >> shifts[c]) & 255
                        let line = (grid >> shifts[c]) & 255
                        let v = Int(data[offset+c])
                        let delta = line - bg
                        if delta == 0 { matches = matches && abs(v-bg) <= 2 }
                        else if delta > 0 { matches = matches && v >= bg + max(2, delta / 3) && v <= line + 2 }
                        else { matches = matches && v <= bg - max(2, -delta / 3) && v >= line - 2 }
                    }
                    run = matches ? run + 1 : 0
                    longest = max(longest, run)
                }
            }
            XCTAssertGreaterThan(longest, crop.width / 3, "盘口分隔线必须使用当前主题的网格色: " + mode)
        }
    }

    // Owner-approved classic layout and shared theme regression, offline only.
    func testOwnerClassicDetailThemeAndNavigation() {
        let palettes: [(String, Int)] = [("dark", 0x000000), ("classic", 0x111318),
                                           ("wenhua", 0x151515), ("navy", 0x131C2D)]
        for (mode, rgb) in palettes {
            app.terminate()
            app.launchArguments = ["-detail-pager-ui-test", "-qihui.appearance.mode.v1", mode]
            app.launch()
            let all = app.buttons["全部品种"]
            XCTAssertTrue(all.waitForExistence(timeout: 8) && all.isHittable)
            all.tap()
            XCTAssertFalse(app.buttons["交易中心"].exists)
            XCTAssertFalse(app.buttons["更多"].exists)
            XCTAssertFalse(app.buttons["外盘"].exists)
            let calendar = app.buttons["金融日历"]
            XCTAssertTrue(calendar.waitForExistence(timeout: 5) && calendar.isHittable)
            if mode == "dark" {
                calendar.tap()
                XCTAssertTrue(app.navigationBars["财经日历"].waitForExistence(timeout: 8))
                app.swipeFromLeftEdge(y: 0.5)
                XCTAssertTrue(all.waitForExistence(timeout: 8))
            }
            enter(0)
            verify(0, requireChartReady: false)
            let title = app.buttons["detail.contract." + ids[0]]
            let favorite = app.buttons["detail.favorite"]
            let period = app.buttons["选择周期"]
            let indicator = app.buttons["classic.detail.indicators"]
            let more = app.buttons["图表工具"]
            for control in [favorite, period, indicator, more] {
                XCTAssertTrue(control.waitForExistence(timeout: 5) && control.isHittable)
                XCTAssertEqual(control.frame.midY, title.frame.midY, accuracy: 6)
            }
            XCTAssertLessThan(favorite.frame.midX, period.frame.midX)
            XCTAssertLessThan(period.frame.midX, indicator.frame.midX)
            XCTAssertLessThan(indicator.frame.midX, more.frame.midX)
            XCTAssertFalse(app.buttons["classic.detail.trade"].exists)
            XCTAssertFalse(app.buttons["下单"].exists)
            // The footer really renders each existing theme's surface; check only
            // the quote region, not the chart or an arbitrary app screenshot.
            let price = app.staticTexts["detail.last"]
            let screenshot = XCUIScreen.main.screenshot()
            let shot = XCTAttachment(screenshot: screenshot)
            shot.name = "Classic detail - " + mode
            shot.lifetime = .keepAlways
            add(shot)
            guard let image = screenshot.image.cgImage else { XCTFail("Screenshot"); return }
            let sy = CGFloat(image.height) / app.frame.height
            let rect = CGRect(x: 0, y: (price.frame.minY - app.frame.minY) * sy,
                              width: CGFloat(image.width), height: max(2, price.frame.height * sy))
                .integral.intersection(CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height)))
            guard let crop = image.cropping(to: rect),
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: crop.width, height: crop.height,
                                          bitsPerComponent: 8, bytesPerRow: crop.width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                  let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { XCTFail("Quote screenshot crop"); return }
            context.draw(crop, in: CGRect(x: 0, y: 0, width: CGFloat(crop.width), height: CGFloat(crop.height)))
            var matches = 0
            var sampled = 0
            for y in stride(from: 0, to: crop.height, by: 3) {
                for x in stride(from: 0, to: crop.width, by: 3) {
                    let i = y * context.bytesPerRow + x * 4
                    sampled += 1
                    if abs(Int(pixels[i]) - ((rgb >> 16) & 255)) <= 5 &&
                       abs(Int(pixels[i+1]) - ((rgb >> 8) & 255)) <= 5 &&
                       abs(Int(pixels[i+2]) - (rgb & 255)) <= 5 { matches += 1 }
                }
            }
            XCTAssertGreaterThan(matches * 2, sampled, "Quote surface must use the selected theme: " + mode)
            if mode == "dark" {
                // Existing price-axis gesture is the sole classic detail trade entry.
                verify(0)
                swipePriceAxisToTrade()
                let trade = app.navigationBars["交易"]
                XCTAssertTrue(trade.waitForExistence(timeout: 8))
                app.swipeFromLeftEdge(y: 0.5)
                XCTAssertTrue(trade.waitForNonExistence(timeout: 8))
                requireDetailTitle(ids[0])
            }
            more.tap()
            for label in ["龙虎榜", "画线", "合约切换"] {
                XCTAssertTrue(app.buttons[label].waitForExistence(timeout: 5) && app.buttons[label].isHittable)
            }
            XCTAssertFalse(app.buttons["期权"].exists)
        }
    }

    func testOwnerImmersiveExternalRemovalAndMenuWidth() {
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive"]
        app.launch()
        let scope = app.buttons["切换行情列表"]
        XCTAssertTrue(scope.waitForExistence(timeout: 8))
        scope.tap()
        XCTAssertTrue(app.buttons["全部商品"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["外盘"].exists)
        app.buttons["全部商品"].tap()
        let row = element("immersive.home.CZCE.SR")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        requireDetailTitle("CZCE.SR")
        let more = app.buttons["图表工具"]
        XCTAssertTrue(more.waitForExistence(timeout: 8) && more.isHittable)
        more.tap()
        let ranking = app.buttons["龙虎榜"]
        XCTAssertTrue(ranking.waitForExistence(timeout: 5) && ranking.isHittable)
        XCTAssertLessThanOrEqual(ranking.frame.width, 150)
        XCTAssertTrue(app.buttons["画线"].isHittable)
        XCTAssertTrue(app.buttons["合约切换"].isHittable)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Compact immersive detail menu"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testHomeEntriesAndImmediateSheet() {
        for light in [false, true] {
            launch(light: light)
            for entry in 0..<15 {
                let index = entry % 3
                enter(index)
                if entry < 3 {
                    verify(index)
                    swipePriceAxisToTrade()
                    // Full trading screen only; do not log in or place an order.
                    let title = app.navigationBars["交易"]
                    XCTAssertTrue(title.waitForExistence(timeout: 5), "Full trade header did not appear")
                    XCTAssertTrue(title.isHittable, "Full trade header is not visible")
                    let back = title.buttons["BackButton"]
                    XCTAssertTrue(back.isHittable)
                    back.tap()
                    XCTAssertTrue(title.waitForNonExistence(timeout: 8))
                }
                // This case validates immediate navigation, trade sheet and
                // toolbar geometry, not chart interaction. The dedicated
                // chart tests still require a real rendered viewport.
                verify(index, requireChartReady: false)
                app.buttons["detail.back"].tap()
            }
            // Native left swipe opens the favorite action without a hold;
            // touching the row and changing favorites are separate actions.
            let header = app.buttons["行情排行"]
            XCTAssertTrue(header.waitForExistence(timeout: 5))
            let row = app.cells.element(boundBy: 0)
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            // The row's permanent star uses the same spoken labels. Only
            // match the action exposed by the native swipe.
            let nativeSwipeButtons = app.buttons.matching(NSPredicate(
                format: "label IN %@ AND NOT (identifier BEGINSWITH %@)",
                ["加入自选", "移出自选"], "home.favorite."))
            let addFavorite = nativeSwipeButtons.matching(NSPredicate(format: "label == %@", "加入自选")).firstMatch
            let removeFavorite = nativeSwipeButtons.matching(NSPredicate(format: "label == %@", "移出自选")).firstMatch
            func revealFavoriteAction(_ action: XCUIElement) {
                row.swipeLeft(velocity: .fast)
                XCTAssertTrue(action.waitForExistence(timeout: 5) && action.isHittable)
            }
            row.swipeLeft(velocity: .fast)
            let action = nativeSwipeButtons.firstMatch
            XCTAssertTrue(action.waitForExistence(timeout: 5) && action.isHittable)
            let temporarilyAdded = action.label == "加入自选"
            action.tap()
            if temporarilyAdded {
                revealFavoriteAction(removeFavorite)
                removeFavorite.tap()
                revealFavoriteAction(addFavorite)
                addFavorite.tap()
            } else {
                revealFavoriteAction(addFavorite)
                addFavorite.tap()
            }
            row.swipeRight(velocity: .fast)
            XCTAssertTrue(header.exists && header.isHittable)
            XCTAssertFalse(app.navigationBars["市场洞察"].exists)
            XCTAssertFalse(app.navigationBars["交易"].exists)
            let openSettings = app.buttons["设置"]
            XCTAssertTrue(openSettings.waitForExistence(timeout: 8) && openSettings.isHittable)
            openSettings.tap()
            XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 8))
            XCTAssertFalse(app.buttons["settings.market.insight"].exists)
            XCTAssertFalse(app.staticTexts["市场洞察"].exists)
            app.swipeFromLeftEdge(y: 0.5)
            XCTAssertTrue(header.waitForExistence(timeout: 8) && header.isHittable)
            XCTAssertFalse(app.buttons["更多"].exists)
            XCTAssertFalse(app.buttons["市场洞察"].exists)
            let calendarEntry = app.buttons["金融日历"]
            XCTAssertTrue(calendarEntry.waitForExistence(timeout: 5) && calendarEntry.isHittable)
            calendarEntry.tap()
            let calendar = app.navigationBars["财经日历"]
            XCTAssertTrue(calendar.waitForExistence(timeout: 8))
            app.swipeFromLeftEdge(y: 0.5)
            XCTAssertTrue(header.waitForExistence(timeout: 8) && header.isHittable)
            XCTAssertFalse(calendar.exists)
            XCTAssertFalse(app.buttons["交易中心"].exists)
            enter(0)
            verify(0)
            swipePriceAxisToTrade()
            let trade = app.navigationBars["交易"]
            XCTAssertTrue(trade.waitForExistence(timeout: 8))
            drag(0.8, 0.45, to: 0.2, 0.45)
            XCTAssertTrue(trade.exists)
            XCTAssertFalse(calendar.exists)
            drag(0.2, 0.45, to: 0.8, 0.45)
            XCTAssertTrue(trade.exists)
            app.swipeFromLeftEdge(y: 0.5)
            let detailBack = app.buttons["detail.back"]
            XCTAssertTrue(detailBack.waitForExistence(timeout: 8) && detailBack.isHittable)
            detailBack.tap()
            XCTAssertTrue(header.waitForExistence(timeout: 8) && header.isHittable)
            if temporarilyAdded {
                revealFavoriteAction(removeFavorite)
                removeFavorite.tap()
            }
            app.terminate()
        }
    }

    // The debug-only diagnostic is fed by Vela's actual viewport event.
    private func visibleRange() throws -> (Double,Double) {
        let chart=app.staticTexts["vela.viewport"]
        XCTAssertTrue(chart.waitForExistence(timeout:10))
        let ready=NSPredicate { _,_ in
            let parts=chart.label.split(separator:",").compactMap{Double($0)}
            return parts.count==2 && parts[1]>parts[0]
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:ready,object:nil)],timeout:10),.completed)
        let parts=chart.label.split(separator:",").compactMap{Double($0)}
        XCTAssertEqual(parts.count,2)
        return (parts[0],parts[1])
    }
    private func visibleMinutes() throws -> Double {
        let range=try visibleRange()
        return (range.1-range.0)/60000
    }

    // Isolate gesture arbitration from the existing bottom-toolbar geometry
    // check. These are actual touch drags on the production chart and pager.
    func testDeliberateVerticalPagingOnly() {
        launch(light: false)
        enter(0)
        func onPage(_ index: Int) {
            verify(index)
        }
        onPage(0)
        drag(0.22,0.45,to:0.77,0.56)
        onPage(0)
        drag(0.32,0.67,to:0.62,0.45)
        onPage(0)
        // Short axis swipes and vertical drags in both plots must stay put.
        dragPriceAxis(up: true, distance: 30)
        onPage(0)
        drag(0.50,0.55,to:0.50,0.30)
        onPage(0)
        drag(0.50,0.82,to:0.50,0.70)
        onPage(0)
        dragPriceAxis(up: true)
        onPage(1)
        dragPriceAxis(up: false)
        onPage(0)
        // Wider thumb diagonal: 50pt vertical / 55pt horizontal, neither horizontal nor short.
        dragPriceAxis(up: true, dx: -55, distance: 50)
        onPage(1)
        dragPriceAxis(up: false, dx: -55, distance: 50)
        onPage(0)
        // A rightward chart pan, even near the edge, must not dismiss.
        drag(0.08,0.45,to:0.65,0.45)
        onPage(0)
        app.swipeFromLeftEdge(y: 0.45)
        XCTAssertTrue(app.cells.element(boundBy: 0).waitForExistence(timeout: 8), "Native edge return must return to the market")
    }

    // Real production chart and navigation, signed-out fixture: never submit orders.
    func testPriceAxisLeftSwipeTradeEntry() throws {
        openImmersiveFixture([])
        _ = try visibleRange()
        let chart = element("vela.chart.surface")
        XCTAssertTrue(chart.waitForExistence(timeout: 8) && chart.isHittable)
        let trade = app.navigationBars["交易"]
        func swipe(_ x: CGFloat, _ dx: CGFloat, _ dy: CGFloat = 0) {
            let start = chart.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.45))
            start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: dx, dy: dy)),
                        withVelocity: .fast, thenHoldForDuration: 0)
        }
        // Plot pan and short axis motion must not open the trading screen.
        swipe(0.5, -70)
        XCTAssertFalse(trade.exists)
        swipe(0.98, -25)
        XCTAssertFalse(trade.exists)
        requireDetailTitle("CZCE.SR")
        swipe(0.98, -70)
        XCTAssertTrue(trade.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["快捷开仓"].exists)
        app.swipeFromLeftEdge(y: 0.5)
        XCTAssertTrue(trade.waitForNonExistence(timeout: 8))
        requireDetailTitle("CZCE.SR")
        XCTAssertFalse(element("detail.action.capsule").exists)
        // Price-axis entry remains available after returning from trading.
        openDetailTool("交易")
        XCTAssertTrue(trade.waitForExistence(timeout: 8))
    }

    func testChartInputAndPaging() throws {
        launch(light: false)
        enter(0)
        verify(0)
        XCTAssertEqual(element("detail.viewport").value as? String, "pages=3")
        // Verify the seam in both directions and an entire forward/reverse cycle.
        for index in [2, 1, 0] {
            dragPriceAxis(up: false)
            verify(index)
        }
        for index in [1, 2, 0] {
            dragPriceAxis(up: true)
            verify(index)
        }
        // Classic and immersive use the same native contract paging.
        for step in 0..<8 {
            if step % 2 == 0 { dragPriceAxis(up: true); verify(1) }
            else { dragPriceAxis(up: false); verify(0) }
        }
        let before = try visibleMinutes()
        element("detail.viewport").pinch(withScale: 3, velocity: 1)
        verify(0)
        let after = try visibleMinutes()
        print("Chart window in minutes before and after pinch:", before, after)
        XCTAssertGreaterThan(after, 0)
        XCTAssertLessThan(after, before)
        let latest=try visibleRange()
        drag(0.22, 0.49, to: 0.77, 0.49)
        let older=NSPredicate { _,_ in
            guard let range=try? self.visibleRange() else{return false}
            return range.1<latest.1
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:older,object:nil)],timeout:5),.completed,
                       "Horizontal pan must move the real Vela viewport toward older bars")
        verify(0)
        XCUIDevice.shared.press(.home)
        app.activate()
        verify(0)
        let fiveMinutes = app.buttons["5m"]
        let labelFrame = fiveMinutes.frame
        XCTAssertTrue(app.frame.contains(labelFrame))
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: labelFrame.midX - app.frame.minX, dy: labelFrame.midY - app.frame.minY)).tap()
        XCTAssertTrue(fiveMinutes.isSelected)
        // The selected timeframe must follow the contract page.
        verify(0)
        for forwards in [true, false] {
            if forwards { dragPriceAxis(up: true); verify(1) }
            else { dragPriceAxis(up: false); verify(0) }
            XCTAssertTrue(app.buttons["5m"].isSelected)
        }
        app.buttons["detail.back"].tap()
        XCTAssertTrue(app.cells.element(boundBy: 1).waitForExistence(timeout: 8))
        enter(1)
        verify(1)
    }

    func testPinnedDeliveryRealtimeQuote() throws {
        app.launchArguments = ["-detail-pager-ui-test","-test-immersive","-pinned-quote-ui-test"]
        app.launch()
        app.buttons["切换行情列表"].tap()
        app.buttons["全部商品"].tap()
        let row = element("immersive.home.CZCE.SR")
        XCTAssertTrue(row.waitForExistence(timeout:8))
        row.tap()
        requireDetailTitle("CZCE.SR")
        func choose(_ month: String) {
            openDetailTool("合约切换")
            XCTAssertTrue(app.navigationBars["白糖 · 交割月份"].waitForExistence(timeout:8))
            let target = app.staticTexts["白糖" + month]
            XCTAssertTrue(target.waitForExistence(timeout:8))
            target.tap()
        }
        let price = app.staticTexts["detail.last"]
        func expectPrice(_ value: Double) {
            let expected = value.formatted()
            let ready = NSPredicate { _,_ in price.exists && price.label == expected }
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:ready,object:nil)],timeout:8),.completed)
        }
        choose("2705")
        // The final value is available only on the reconnected stream.
        // HTTP keeps returning the older fixture. Neither it nor another
        // month's main board may replace the latest exact delivery price.
        expectPrice(3126)
        let detailStar = app.buttons["detail.favorite"]
        XCTAssertTrue(detailStar.waitForExistence(timeout: 8))
        if detailStar.label == "移出自选" { detailStar.tap() }
        XCTAssertEqual(detailStar.label, "加入自选")
        detailStar.tap()
        XCTAssertEqual(detailStar.label, "移出自选")
        choose("2701")
        expectPrice(3026)

        // Immersive mode returns through the contract heading, not classic detail.back.
        let back = app.buttons["detail.contract.CZCE.SR"]
        XCTAssertTrue(back.waitForExistence(timeout: 8) && back.isHittable)
        back.tap()
        app.buttons["切换行情列表"].tap()
        app.buttons["自选"].tap()
        let main = element("immersive.home.CZCE.SR")
        let fixed = element("immersive.home.CZCE.SR2705")
        let star = app.buttons["home.favorite.CZCE.SR|CZCE.SR2705|2705"]
        func searchMonth() {
            app.buttons["搜索"].tap()
            let input = app.textFields["搜索期货品种"]
            XCTAssertTrue(input.waitForExistence(timeout: 8))
            input.tap()
            input.typeText("sr2705")
            XCTAssertTrue(star.waitForExistence(timeout: 8))
        }
        searchMonth()
        XCTAssertEqual(star.label, "移出自选", "Detail star must save the selected delivery, not the product")
        star.tap()
        XCTAssertEqual(star.label, "加入自选")
        star.tap()
        app.buttons["关闭搜索"].tap()
        XCTAssertTrue(main.waitForExistence(timeout: 8))
        XCTAssertTrue(fixed.waitForExistence(timeout: 8))

        app.terminate()
        app.launch()
        XCTAssertTrue(main.waitForExistence(timeout: 8))
        XCTAssertTrue(fixed.waitForExistence(timeout: 8))
        // The actual saved order determines the two native pager neighbors.
        let prefix = "immersive.home."
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
            .allElementsBoundByIndex.filter { $0.isHittable }
            .sorted { $0.frame.minY < $1.frame.minY }.map { String($0.identifier.dropFirst(prefix.count)) }
        guard let index = rows.firstIndex(of: "CZCE.SR2705"), rows.count > 1 else {
            XCTFail("Expected a fixed-month row and its neighbors"); return
        }
        let next = rows[(index + 1) % rows.count]
        let previous = rows[(index + rows.count - 1) % rows.count]
        fixed.tap()
        requireDetailTitle("CZCE.SR")
        XCTAssertTrue(app.buttons["detail.contract.CZCE.SR"].label.contains("2705"))
        expectPrice(3126)
        _ = try visibleRange()
        func expectMain(_ id: String) throws {
            requireDetailTitle(id)
            XCTAssertTrue(app.buttons["detail.contract." + id].label.contains("2701"))
            _ = try visibleRange()
        }
        func expectFixed() throws {
            requireDetailTitle("CZCE.SR")
            XCTAssertTrue(app.buttons["detail.contract.CZCE.SR"].label.contains("2705"))
            _ = try visibleRange()
        }
        dragPriceAxis(up: true)
        try expectMain(next)
        dragPriceAxis(up: false)
        try expectFixed()
        dragPriceAxis(up: false)
        try expectMain(previous)
        dragPriceAxis(up: true)
        try expectFixed()
        XCTAssertTrue(back.waitForExistence(timeout: 8) && back.isHittable)
        back.tap()

        searchMonth()
        XCTAssertEqual(star.label, "移出自选")
        star.tap()
        app.buttons["关闭搜索"].tap()
        XCTAssertTrue(main.waitForExistence(timeout: 8))
        XCTAssertFalse(fixed.exists)
    }

}
