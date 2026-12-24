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
        openDetailTool("行情概览")
        let overview = app.staticTexts["行情数据"]
        XCTAssertTrue(overview.waitForExistence(timeout: 8))
        XCTAssertTrue(overview.isHittable, "Pushed page must be foreground before edge return")
        // Let the outgoing hosting controller detach before swiping.
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        app.swipeFromLeftEdge(y: 0.5)
        let returned = overview.waitForNonExistence(timeout: 8)
        if !returned {
            let hierarchy = app.debugDescription
            print("OVERVIEW_EDGE_FAILURE nav=\(app.navigationBars.allElementsBoundByIndex.map { $0.identifier }) overviewHittable=\(overview.isHittable) detailHittable=\(title.isHittable)")
            let attachment = XCTAttachment(string: hierarchy)
            attachment.name = "Overview edge-return failure hierarchy"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertTrue(returned, "Overview must dismiss on a physical edge swipe")
        requireDetailTitle("CZCE.SR")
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
        let overviewEntry = app.buttons["行情概览"]
        XCTAssertTrue(overviewEntry.waitForExistence(timeout: 5))
        let optionEntry = app.buttons["期权"]
        XCTAssertTrue(optionEntry.waitForExistence(timeout: 5) && optionEntry.isHittable)
        XCTAssertLessThan(optionEntry.frame.midY, overviewEntry.frame.midY)
        for name in ["指标", "期权", "交易"] {
            XCTAssertLessThanOrEqual(app.buttons.matching(NSPredicate(format: "label == %@", name)).count, 1,
                                     "No duplicate entry in the top tools menu")
        }
        point(0.1, 0.8).tap()
        XCTAssertTrue(overviewEntry.waitForNonExistence(timeout: 5))
        let originalFavorite = favorite.label
        favorite.tap()
        XCTAssertNotEqual(favorite.label, originalFavorite)
        favorite.tap()
        XCTAssertEqual(favorite.label, originalFavorite)
        openDetailTool("期限结构")
        let termTab = app.buttons["实时"]
        XCTAssertTrue(termTab.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["analysis.ranking"].exists)
        app.swipeFromLeftEdge(y: 0.5)
        XCTAssertTrue(termTab.waitForNonExistence(timeout: 8))
        requireDetailTitle("CZCE.SR")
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

    // Isolated debug-only experiment; this never runs in the formal release workflow.
    // The runner's recording showed the first bars arriving only after the
    // 10s viewport wait had expired. Wait for a real visible range AND painted
    // chart interior (colorful fixture bars); no gesture outcome is relaxed.
    private func experimentViewportReady() throws {
        let chart = element("vela.chart.surface")
        let tag = app.staticTexts["vela.viewport"]
        let ready = NSPredicate { _, _ in
            guard tag.exists, chart.exists, chart.isHittable else { return false }
            let parts = tag.label.split(separator: ",").compactMap { Double($0) }
            guard parts.count == 2, parts[1] > parts[0],
                  let pixels = chart.screenshot().image.cgImage else { return false }
            let w = 80, h = 100
            var buffer = [UInt8](repeating: 0, count: w*h*4)
            return buffer.withUnsafeMutableBytes { bytes in
                guard let ctx = CGContext(data: bytes.baseAddress, width: w, height: h,
                    bitsPerComponent: 8, bytesPerRow: w*4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                ctx.draw(pixels, in: CGRect(x: 0, y: 0, width: w, height: h))
                var colored = 0
                for y in 15..<85 {
                    for x in 5..<65 {
                        let i = (y*w+x)*4
                        let r = Int(bytes[i]), g = Int(bytes[i+1]), b = Int(bytes[i+2])
                        if max(r,g,b) > 55 && max(r,g,b)-min(r,g,b) > 28 { colored += 1 }
                    }
                }
                return colored >= 30
            }
        }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 55)
        XCTAssertEqual(result, .completed, "Real candle viewport and painted chart must exist before touching the price axis")
    }

    private func enterVerticalExperiment() throws {
        openImmersiveFixture(["-price-axis-vertical-experiment", "-vela-input-diagnostics"])
        try experimentViewportReady()
        _ = try visibleRange()
        let viewport = element("detail.viewport")
        let ready = NSPredicate { _, _ in (viewport.value as? String ?? "").contains("vertical:ready") }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 8), .completed,
                       "Native page scroll probe must be installed: \(String(describing: viewport.value))")
    }

    private func expectVerticalNative(_ outcome: String, count: Int) {
        let viewport = element("detail.viewport")
        let token = "vertical:\(outcome);progress=true;native=\(count);programmatic=0"
        let match = NSPredicate { _, _ in (viewport.value as? String ?? "").contains(token) }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: match, object: nil)], timeout: 8)
        if result != .completed {
            print("VERTICAL_PROBE_ASSERT expected=\(token) actual=\(String(describing: viewport.value))")
            let a = XCTAttachment(screenshot: app.screenshot())
            a.name = "Vertical native outcome"
            a.lifetime = .keepAlways
            add(a)
        }
        XCTAssertEqual(result, .completed, "Must be actual native scroll travel before release, not programmatic page turn")
    }

    func testPriceAxisVerticalExperimentCancelWithoutChartPan() throws {
        try enterVerticalExperiment()
        let before = try visibleRange()
        let chart = element("vela.chart.surface")
        let start = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.55))
        let end = start.withOffset(CGVector(dx: -12, dy: -90))
        start.press(forDuration: 0.02, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.65)
        requireDetailTitle("CZCE.SR")
        expectVerticalNative("cancelled", count: 1)
        let after = try visibleRange()
        print("VERTICAL_CANCEL_RANGE before=\(before) after=\(after) input=\(String(describing: app.staticTexts["vela.viewport"].value))")
        XCTAssertEqual(after.0, before.0, accuracy: 1, "A cancelled vertical swipe must not move chart history")
        XCTAssertEqual(after.1, before.1, accuracy: 1)
    }

    func testPriceAxisVerticalExperimentCompleteInAxisBothDirections() throws {
        try enterVerticalExperiment()
        let chart = element("vela.chart.surface")
        let start = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.73))
        let end = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.20))
        start.press(forDuration: 0.02, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        requireDetailTitle("DCE.m")
        expectVerticalNative("finished", count: 1)
        try experimentViewportReady()
        _ = try visibleRange()
        let secondChart = element("vela.chart.surface")
        let next = secondChart.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.23))
        next.press(forDuration: 0.02, thenDragTo: secondChart.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.77)), withVelocity: .fast, thenHoldForDuration: 0)
        requireDetailTitle("CZCE.SR")
        expectVerticalNative("finished", count: 2)
        try experimentViewportReady()
        _ = try visibleRange()
    }

    func testPriceAxisVerticalExperimentPreservesPlotGestures() throws {
        try enterVerticalExperiment()
        let chart = element("vela.chart.surface")
        let viewport = app.staticTexts["vela.viewport"]
        let before = try visibleRange()
        let oldInput = viewport.value as? String ?? ""
        drag(0.22, 0.45, to: 0.70, 0.46)
        requireDetailTitle("CZCE.SR")
        let moved = NSPredicate { _, _ in
            let range = viewport.label.split(separator: ",").compactMap { Double($0) }
            return range.count == 2 && range[1] < before.1 && (viewport.value as? String ?? "") != oldInput
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: moved, object: nil)], timeout: 8), .completed, "Horizontal chart pan still moves actual bars")
        let beforeZoom = try visibleMinutes()
        let plot = element("vela.pinch.interior")
        XCTAssertTrue(plot.waitForExistence(timeout: 5))
        plot.pinch(withScale: 2, velocity: 1)
        requireDetailTitle("CZCE.SR")
        let zoomed = NSPredicate { _, _ in
            let range = viewport.label.split(separator: ",").compactMap { Double($0) }
            return range.count == 2 && (range[1] - range[0]) / 60000 < beforeZoom
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: zoomed, object: nil)], timeout: 8), .completed, "Two fingers still zoom actual bars")
        let trace = try JSONSerialization.jsonObject(with: Data((viewport.value as? String ?? "").utf8)) as? [String: Any]
        let history = trace?["pointerHistory"] as? [[String: Any]]
        XCTAssertEqual(history?.last?["maxContacts"] as? Int, 2, "Two touches must reach Vela")
        let preHold = try visibleRange()
        let start = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.50))
        start.press(forDuration: 0.75, thenDragTo: start.withOffset(CGVector(dx: 10, dy: -100)), withVelocity: .slow, thenHoldForDuration: 0.2)
        requireDetailTitle("CZCE.SR")
        let postHold = try visibleRange()
        XCTAssertEqual(preHold.0, postHold.0, accuracy: 1, "Long-press chart inspection must not flip pages or pan history")
        XCTAssertEqual(preHold.1, postHold.1, accuracy: 1)
        XCTAssertEqual(element("detail.viewport").value as? String, "vertical:ready", "Chart gestures must not start native page transitions")
    }

    func testPriceAxisVerticalExperimentPreservesAxisAndEdge() throws {
        try enterVerticalExperiment()
        let chart = element("vela.chart.surface")
        let axis = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.45))
        axis.doubleTap()
        let panel = app.scrollViews["indicator.menu.scroll"]
        XCTAssertTrue(panel.waitForExistence(timeout: 5), "Axis double-tap opens panel")
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.15)).tap()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
        axis.press(forDuration: 0.02, thenDragTo: axis.withOffset(CGVector(dx: -70, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(app.navigationBars["交易"].waitForExistence(timeout: 8), "Price-axis left swipe still enters existing trade screen (offline fixture; no order)")
        app.swipeFromLeftEdge(y: 0.45)
        requireDetailTitle("CZCE.SR")
        app.swipeFromLeftEdge(y: 0.45)
        XCTAssertTrue(element("immersive.home.CZCE.SR").waitForExistence(timeout: 8), "Existing edge return remains available")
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
        let entries = ["期权", "行情概览", "期限结构", "龙虎榜", "画线", "合约切换"].map { app.buttons[$0] }
        for entry in entries {
            XCTAssertTrue(entry.waitForExistence(timeout: 5) && entry.isHittable)
            XCTAssertLessThanOrEqual(entry.frame.width, 210)
            XCTAssertGreaterThanOrEqual(entry.frame.height, 44)
        }
        for index in 1..<entries.count {
            XCTAssertLessThan(entries[index-1].frame.midY, entries[index].frame.midY)
        }
        XCTAssertFalse(app.buttons["指标设置"].exists, "No duplicate header indicator entry")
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
        for entry in ["交易", "设置", "市场洞察", "财经日历"] {
            XCTAssertTrue(app.buttons[entry].isHittable)
        }
        XCTAssertLessThan(app.buttons["市场洞察"].frame.midY, app.buttons["财经日历"].frame.midY)
        XCTAssertEqual(app.buttons["市场洞察"].frame.maxY, app.buttons["财经日历"].frame.minY, accuracy: 2)
        for entry in ["行情排行", "默认", "涨幅", "成交量", "日增仓"] {
            XCTAssertFalse(app.buttons[entry].exists, "Global menu must not contain list controls")
        }
        point(0.93, 0.75).tap()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["detail.toolbar.back"].exists, "Outside dismissal must not open a market row")
        more.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        app.buttons["市场洞察"].tap()
        let insight = app.navigationBars["市场洞察"]
        XCTAssertTrue(insight.waitForExistence(timeout: 8))
        app.swipeFromLeftEdge(y: 0.5)
        XCTAssertTrue(more.waitForExistence(timeout: 8) && more.isHittable)
        XCTAssertFalse(insight.exists)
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
            let more = app.buttons["更多"]
            XCTAssertTrue(more.waitForExistence(timeout: 8) && more.isHittable)
            more.tap()
            let insightEntry = app.buttons["市场洞察"]
            XCTAssertTrue(insightEntry.waitForExistence(timeout: 8) && insightEntry.isHittable)
            XCTAssertTrue(app.buttons["财经日历"].isHittable)
            insightEntry.tap()
            let insight = app.navigationBars["市场洞察"]
            XCTAssertTrue(insight.waitForExistence(timeout: 8))
            let intervals = app.staticTexts["insight.period"]
            if !intervals.isHittable { app.swipeUp() }
            XCTAssertTrue(intervals.waitForExistence(timeout: 5))
            XCTAssertEqual(intervals.label, "15分 · 60分")
            let coverage = app.staticTexts["insight.coverage"]
            let computed = NSPredicate { _, _ in
                guard coverage.exists else { return false }
                let text = coverage.label
                return text.hasPrefix("BRT ") && !text.hasPrefix("BRT 0/")
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: computed, object: nil)], timeout: 35), .completed,
                           "Existing PineTS must return a confirmed BRT result from the chart fixture")
            let insightRow = app.buttons["insight.row." + ids[0]]
            for _ in 0..<5 where !insightRow.isHittable { app.swipeUp() }
            XCTAssertTrue(insightRow.waitForExistence(timeout: 5) && insightRow.isHittable)
            let dualComputed = NSPredicate { _, _ in
                insightRow.exists && !insightRow.label.contains("未分析") &&
                insightRow.label.contains("15分") && insightRow.label.contains("60分") &&
                insightRow.label.components(separatedBy: "结构").count == 3
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: dualComputed, object: nil)], timeout: 35), .completed,
                           "Both periods must have real PineTS structure outputs")
            insightRow.tap()
            requireDetailTitle(ids[0])
            app.buttons["detail.back"].tap()
            XCTAssertTrue(insight.waitForExistence(timeout: 8))
            for _ in 0..<5 where !intervals.isHittable { app.swipeDown() }
            XCTAssertTrue(intervals.isHittable)
            XCTAssertEqual(intervals.label, "15分 · 60分")
            app.swipeFromLeftEdge(y: 0.5)
            XCTAssertTrue(header.waitForExistence(timeout: 8) && header.isHittable)
            XCTAssertFalse(insight.exists)
            let openTrade = app.buttons["交易中心"]
            XCTAssertTrue(openTrade.waitForExistence(timeout: 8) && openTrade.isHittable)
            openTrade.tap()
            let trade = app.navigationBars["交易"]
            XCTAssertTrue(trade.waitForExistence(timeout: 8))
            drag(0.8, 0.45, to: 0.2, 0.45)
            XCTAssertTrue(trade.exists)
            XCTAssertFalse(insight.exists)
            drag(0.2, 0.45, to: 0.8, 0.45)
            XCTAssertTrue(trade.exists)
            app.swipeFromLeftEdge(y: 0.5)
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
