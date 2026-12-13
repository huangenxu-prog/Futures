import Foundation
import XCTest
import CandleKitCore
@testable import NativeBridge

final class SDKChartSeriesTests: XCTestCase {
    private func bar(_ i: Int, close: Double = 3200) -> MarketBar {
        MarketBar(time: 1_700_000_000 + Int64(i) * 300,
            open: 3200, high: 3300, low: 3100, close: close,
            preSettlement: nil, volume: 10)
    }

    func testSDKRollingWindowNativeViewportAnchorAndCorrections() {
        let baseline = (0..<200).map { bar($0) }
        var series = SDKChartSeries()
        series.replaceSource(baseline)
        let before = SeriesSummary(series.candles)
        var viewport = Viewport(rightEdge: 145, spacing: 8)
        let oldAnchor = viewport.centerX(ofCandle: 130, width: 320)
        let rolling = (1...200).map { bar($0, close: $0 == 175 ? 3250 : 3200) }
        // Prove the direct-array replacement bug using the unmodified upstream.
        XCTAssertEqual(SeriesChange.between(before, rolling.map(Candle.init(sdkBar:))), .replaced)
        var naive = viewport
        naive.apply(.replaced, previousCount: 200, newCount: 200, rightPadding: 3)
        XCTAssertNotEqual(naive.rightEdge, viewport.rightEdge)
        series.acceptSnapshot(rolling)
        let change = SeriesChange.between(before, series.candles)
        XCTAssertEqual(change, .extended(prepended: 0, appended: 1))
        XCTAssertEqual(series.candles.count, 201)
        XCTAssertEqual(series.candles[175].close, 3250)
        viewport.apply(change, previousCount: 200, newCount: 201, rightPadding: 3)
        XCTAssertEqual(viewport.centerX(ofCandle: 130, width: 320), oldAnchor)
        let summary = SeriesSummary(series.candles)
        XCTAssertTrue(series.acceptTail(bar(200, close: 3270)))
        XCTAssertEqual(series.candles.last?.close, 3270)
        XCTAssertEqual(SeriesChange.between(summary, series.candles), .unchanged)
        XCTAssertFalse(series.acceptTail(bar(201)))
        XCTAssertEqual(series.candles.count, 201)
        // History is transport-validated and strictly older than the boundary.
        let page = (-50..<0).map { bar($0) }
        XCTAssertTrue(series.prependHistory(page, before: baseline[0].time))
        let historyChange = SeriesChange.between(summary, series.candles)
        XCTAssertEqual(historyChange, .extended(prepended: 50, appended: 0))
        viewport.apply(historyChange, previousCount: 201, newCount: 251, rightPadding: 3)
        XCTAssertEqual(viewport.centerX(ofCandle: 180, width: 320), oldAnchor)
        XCTAssertFalse(series.prependHistory(page, before: baseline[0].time))
        let history = SeriesSummary(series.candles)
        series.acceptSnapshot((2...201).map { bar($0) })
        XCTAssertEqual(SeriesChange.between(history, series.candles), .extended(prepended: 0, appended: 1))
        XCTAssertEqual(series.candles.count, 252)
        print("CANDLEKIT_NATIVE_ROLLOVER_ANCHOR_OK")
    }

    func testFollowingLatestAndDisjointSnapshot() {
        var series = SDKChartSeries()
        series.replaceSource((0..<200).map { bar($0) })
        var viewport = Viewport.latest(count: 200, spacing: 8)
        let before = SeriesSummary(series.candles)
        series.acceptSnapshot((1...200).map { bar($0) })
        viewport.apply(SeriesChange.between(before, series.candles),
            previousCount: 200, newCount: 201, rightPadding: 3)
        XCTAssertEqual(viewport.rightEdge, 204)
        let old = series.candles
        series.acceptSnapshot((0..<199).map { bar($0) })
        XCTAssertEqual(series.candles, old)
        series.acceptSnapshot((300...499).map { bar($0) })
        XCTAssertEqual(series.candles.count, 200)
        XCTAssertEqual(series.candles.first?.time, Candle(sdkBar: bar(300)).time)
        XCTAssertEqual(SeriesChange.between(SeriesSummary(old), series.candles), .replaced)
        series.replaceSource((0..<2).map { bar($0) })
        XCTAssertEqual(series.candles.count, 2)
        XCTAssertEqual(series.candles.first?.time, Candle(sdkBar: bar(0)).time)
    }
}
