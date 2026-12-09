import XCTest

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
        let footer = app.buttons["指标参数设置"]
        XCTAssertTrue(footer.exists || footer.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(footer.isHittable, file: file, line: line)
        XCTAssertGreaterThan(viewport.height, app.frame.height * 0.80, file: file, line: line)
        // The settings button is centered inside the Vela bottom toolbar.
        // Its accessibility frame is not the outer toolbar frame. Verify
        // containment and a bounded bottom gap instead of edge equality.
        let footerFrame = footer.frame
        XCTAssertTrue(viewport.insetBy(dx: -1, dy: -1).contains(footerFrame),
                      "Bottom toolbar button is clipped by the page", file: file, line: line)
        let toolbar = element("classic.detail.toolbar")
        XCTAssertTrue(toolbar.exists, file: file, line: line)
        let toolbarFrame = toolbar.frame
        XCTAssertTrue(toolbarFrame.insetBy(dx: -1, dy: -1).contains(footerFrame), file: file, line: line)
        XCTAssertEqual(toolbarFrame.maxY, viewport.maxY, accuracy: 2, file: file, line: line)
        XCTAssertEqual(footerFrame.midY, toolbarFrame.midY, accuracy: 2, file: file, line: line)
        XCTAssertEqual(title.frame.minY, viewport.minY, accuracy: 2, file: file, line: line)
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
        XCTAssertTrue(app.buttons["展开行情明细"].exists)
        app.buttons["展开行情明细"].tap()
        XCTAssertTrue(app.buttons["收起行情明细"].exists)
        app.buttons["收起行情明细"].tap()
        let favorite = app.buttons["detail.favorite"]
        let headerPeriod = app.buttons["选择周期"]
        let bottomBack = app.buttons["detail.toolbar.back"]
        let toolsButton = app.buttons["图表工具"]
        let indicatorsButton = app.buttons["指标选择"]
        let optionsButton = app.buttons["期权"]
        let tradeButton = app.buttons["进入交易"]
        XCTAssertTrue(favorite.isHittable)
        XCTAssertTrue(headerPeriod.isHittable)
        XCTAssertLessThan(title.frame.midX, headerPeriod.frame.midX)
        XCTAssertLessThan(headerPeriod.frame.midX, favorite.frame.midX)
        XCTAssertEqual(headerPeriod.frame.midY, favorite.frame.midY, accuracy: 4)
        let footerButtons = [bottomBack, toolsButton, indicatorsButton, optionsButton, tradeButton]
        for button in footerButtons {
            XCTAssertTrue(button.isHittable)
            XCTAssertEqual(button.frame.midY, bottomBack.frame.midY, accuracy: 4)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        }
        for pair in zip(footerButtons, footerButtons.dropFirst()) {
            XCTAssertLessThan(pair.0.frame.midX, pair.1.frame.midX)
        }
        XCTAssertGreaterThan(bottomBack.frame.midY, headerPeriod.frame.midY)
        let originalFavorite = favorite.label
        favorite.tap()
        XCTAssertNotEqual(favorite.label, originalFavorite)
        favorite.tap()
        XCTAssertEqual(favorite.label, originalFavorite)
        openDetailTool("期限结构")
        XCTAssertTrue(app.buttons["实时"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["analysis.ranking"].exists)
        app.buttons["返回"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        openDetailTool("龙虎榜")
        XCTAssertTrue(app.buttons["多头"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["analysis.term"].exists)
        app.buttons["返回"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        let periodMenu = app.buttons["选择周期"]
        periodMenu.tap()
        let five = app.buttons["5分"]
        XCTAssertTrue(five.waitForExistence(timeout: 5))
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
        XCTAssertTrue(app.navigationBars["白糖 · 交割月份"].waitForExistence(timeout: 8))
        app.buttons["完成"].tap()
        app.buttons["期权"].tap()
        XCTAssertTrue(app.buttons["完成"].waitForExistence(timeout: 8))
        app.buttons["完成"].tap()
        app.buttons["指标选择"].tap()
        XCTAssertTrue(app.buttons["设置"].waitForExistence(timeout: 5))
        app.buttons["设置"].tap()
        XCTAssertTrue(app.navigationBars["指标管理"].waitForExistence(timeout: 8))
        app.buttons["关闭"].tap()
        app.buttons["进入交易"].tap()
        XCTAssertTrue(app.buttons["关闭"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["快捷开仓"].exists)
        app.buttons["关闭"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        // Wait for modal dismissal to finish, not just for the underlying
        // title to appear in the accessibility hierarchy.
        XCTAssertTrue(app.buttons["关闭"].waitForNonExistence(timeout:8))
        let ready = NSPredicate { _,_ in title.exists && title.isHittable }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:ready,object:nil)],timeout:8),.completed)
        let viewport = element("detail.viewport")
        XCTAssertTrue(viewport.exists)
        print("EDGE_BEFORE frame=\(viewport.frame) trace=\(String(describing:viewport.value))")
        // Preserve the original exact gesture and assertion. Never log in
        // or send an order. Capture the native recognizer state on failure.
        drag(0.01, 0.45, to: 0.65, 0.45)
        let returned = app.buttons["切换行情列表"].waitForExistence(timeout: 8)
        if !returned {
            print("EDGE_AFTER viewport=\(viewport.exists) trace=\(viewport.exists ? String(describing:viewport.value) : "missing")")
            let screenshot = XCTAttachment(screenshot:app.screenshot())
            screenshot.name = "Edge return after modal dismissal"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            let hierarchy = app.debugDescription
            print(hierarchy)
            let attachment = XCTAttachment(string:hierarchy)
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertTrue(returned, "Original edge gesture after dismissing all sheets must return")
    }

    func testImmersiveNativeReturnAndBadge() throws {
        app.launchArguments = ["-detail-pager-ui-test", "-test-immersive", "-nav-pop-diagnostics"]
        app.launch()
        app.buttons["切换行情列表"].tap()
        app.buttons["全部商品"].tap()
        let row = element("immersive.home.CZCE.SR")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let title = app.buttons["detail.contract.CZCE.SR"]
        requireDetailTitle("CZCE.SR")
        let viewport = element("detail.viewport")
        func assertSingleBackOwner() {
            let policy = NSPredicate { _, _ in
                guard let value = viewport.value as? String else { return false }
                return value.contains("nav=present") &&
                    (value.contains("content=off") || value.contains("content=absent") || value.contains("content=unavailable")) &&
                    (value.contains("edge=off") || value.contains("edge=absent"))
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: policy, object: nil)], timeout: 8), .completed,
                           "Ancestor navigation must not compete with the detail edge recognizer")
        }
        assertSingleBackOwner()
        // The real rendered range must change as well as the page surviving.
        // Cover ordinary two-finger zoom before selecting any drawing tool.
        for scale: CGFloat in [2.0, 0.5, 2.0, 0.5] {
            let before = try visibleMinutes()
            viewport.pinch(withScale: scale, velocity: 1)
            XCTAssertTrue(title.exists && title.isHittable, "Chart pinch must not navigate back")
            XCTAssertFalse(row.isHittable, "Market list must not be exposed by chart pinch")
            let changed = NSPredicate { _, _ in
                let parts = self.app.staticTexts["vela.viewport"].label.split(separator: ",").compactMap { Double($0) }
                guard parts.count == 2, parts[1] > parts[0] else { return false }
                let minutes = (parts[1] - parts[0]) / 60000
                return scale > 1 ? minutes < before : minutes > before
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: changed, object: nil)], timeout: 5), .completed,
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
        // A physical screen-edge gesture, rather than the old widened
        // custom activation strip, is the native navigation contract.
        drag(0.01, 0.45, to: 0.06, 0.45)
        XCTAssertTrue(title.exists, "Short edge movement must not return")
        drag(0.01, 0.45, to: 0.35, 0.45)
        XCTAssertTrue(row.waitForExistence(timeout: 8), "Native edge pan must return from chart")
        row.tap()
        requireDetailTitle("CZCE.SR")
        assertSingleBackOwner()
        let back = app.buttons["detail.contract.CZCE.SR"]
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        back.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8), "Contract icon must return")
        row.tap()
        requireDetailTitle("CZCE.SR")
        back.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8), "Contract name must return")
        row.tap()
        requireDetailTitle("CZCE.SR")
        let toolbarBack = app.buttons["detail.toolbar.back"]
        XCTAssertTrue(toolbarBack.isHittable)
        toolbarBack.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8), "Bottom toolbar back must return")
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
        // Use the original #531 native List cell gesture, not a nested
        // button drag. Keep the stricter exact-ID and persistence checks.
        let first = app.cells.element(boundBy: 0), last = app.cells.element(boundBy: 2)
        XCTAssertTrue(first.exists && last.exists)
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
            .press(forDuration: 0.7, thenDragTo: last.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.9)),
                   withVelocity: .slow, thenHoldForDuration: 0.4)
        let expected = Array(original.dropFirst(1).prefix(2)) + [original[0]] + Array(original.dropFirst(3))
        let changed = NSPredicate { _, _ in order() == expected }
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
        app.cells.element(boundBy: 2).coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
            .press(forDuration: 0.7, thenDragTo: app.cells.element(boundBy: 0).coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.1)),
                   withVelocity: .slow, thenHoldForDuration: 0.4)
        let restored = NSPredicate { _, _ in order() == original }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: restored, object: nil)], timeout: 8), .completed)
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

    func testIndicatorScrollUnderRefresh() {
        openImmersiveFixture(["-menu-scroll-probe"])
        app.buttons["指标选择"].tap()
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

    func testTradeFeedbackAnchorAndTimeout() {
        openImmersiveFixture(["-trade-feedback-layout-test"])
        app.buttons["进入交易"].tap()
        let probe = app.buttons["trade.feedback.probe"]
        XCTAssertTrue(probe.waitForExistence(timeout: 8))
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
        app.buttons["关闭"].tap()
    }

    func testRankingEntryIndependentOfMarketData() {
        openImmersiveFixture([])
        openDetailTool("龙虎榜")
        XCTAssertTrue(app.buttons["多头"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["analysis.term"].exists)
        app.buttons["返回"].tap()
        requireDetailTitle("CZCE.SR")
        openDetailTool("期限结构")
        XCTAssertTrue(app.buttons["实时"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["analysis.ranking"].exists)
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
        for option in ["涨幅", "成交量", "日增仓", "默认"] {
            more.tap()
            let target = app.buttons[option]
            XCTAssertTrue(target.waitForExistence(timeout: 5))
            XCTAssertTrue(target.isHittable)
            let frame = target.frame
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            XCTAssertTrue(target.isHittable, "Menu must survive quote refresh")
            XCTAssertEqual(target.frame.midX, frame.midX, accuracy: 4)
            XCTAssertEqual(target.frame.midY, frame.midY, accuracy: 4)
            target.tap()
            XCTAssertTrue(target.waitForNonExistence(timeout: 5))
            more.tap()
            XCTAssertTrue(target.waitForExistence(timeout: 5))
            XCTAssertTrue(target.isSelected, "Selected sort must persist when the menu is reopened")
            // Tap a known row again rather than assume an outside coordinate.
            target.tap()
            XCTAssertTrue(target.waitForNonExistence(timeout: 5))
        }
        more.tap()
        app.buttons["行情排行"].tap()
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["切换行情列表"].label.contains("切换行情列表"))
    }

    func testHomeEntriesAndImmediateSheet() {
        for light in [false, true] {
            launch(light: light)
            for entry in 0..<15 {
                let index = entry % 3
                enter(index)
                if entry < 3 {
                    app.buttons["下单"].tap()
                    // Full trading screen only; do not log in or place an order.
                    let title = app.navigationBars["交易"]
                    XCTAssertTrue(title.waitForExistence(timeout: 5), "Full trade header did not appear")
                    XCTAssertTrue(title.isHittable, "Full trade header is not visible")
                    XCTAssertTrue(app.buttons["关闭"].isHittable)
                    app.buttons["关闭"].tap()
                }
                // This case validates immediate navigation, trade sheet and
                // toolbar geometry, not chart interaction. The dedicated
                // chart tests still require a real rendered viewport.
                verify(index, requireChartReady: false)
                app.buttons["detail.back"].tap()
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
        // Less than 100pt on a phone-sized display.
        drag(0.50,0.55,to:0.50,0.48)
        onPage(0)
        drag(0.50,0.79,to:0.50,0.40)
        onPage(1)
        drag(0.50,0.30,to:0.50,0.70)
        onPage(0)
    }

    func testChartInputAndPaging() throws {
        launch(light: false)
        enter(0)
        verify(0)
        XCTAssertEqual(element("detail.viewport").value as? String, "pages=3")
        drag(0.50, 0.41, to: 0.50, 0.79)
        verify(0)
        for step in 0..<32 {
            let index = [1, 2, 1, 0][step % 4]
            // A .fast XCTest drag over 0.60 screen height at 750pt/s
            // can exceed the product's explicit 700ms quick-swipe limit.
            // Use the same deliberate quick gesture proven by the separate
            // paging test; retain all 32 transitions and endpoint checks.
            if step % 4 < 2 { drag(0.50, 0.79, to: 0.50, 0.40) }
            else { drag(0.50, 0.30, to: 0.50, 0.70) }
            if !app.buttons["detail.contract." + ids[index]].exists {
                print("PAGER TRACE step=\(step) expected=\(ids[index])", element("detail.viewport").value ?? "", app.debugDescription)
            }
            verify(index)
            if step == 1 {
                drag(0.50, 0.79, to: 0.50, 0.40)
                verify(2)
            }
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
        // Selecting a period replaces the chart host. Verify the real new
        // viewport before sending another gesture, as in the 32-turn loop.
        verify(0)
        for (index, forwards) in [(1, true), (0, false)] {
            if forwards { drag(0.50, 0.79, to: 0.50, 0.40) }
            else { drag(0.50, 0.30, to: 0.50, 0.70) }
            verify(index)
            XCTAssertTrue(fiveMinutes.isSelected)
        }
    }

    func testPinnedDeliveryRealtimeQuote() {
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
        choose("2701")
        expectPrice(3026)
    }

}
