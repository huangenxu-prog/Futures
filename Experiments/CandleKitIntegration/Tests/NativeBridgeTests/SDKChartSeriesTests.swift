import Foundation
import XCTest
import CandleKitCore
@testable import NativeBridge

// Qualification diagnostics: prove upstream behavior rather than repairing it.
// Passing this test confirms the documented rejection condition, not suitability.
final class SDKChartSeriesTests: XCTestCase {
    private func bar(_ i: Int) -> MarketBar {
        MarketBar(time: 1_700_000_000 + Int64(i) * 300,
            open: 3200, high: 3300, low: 3100, close: 3200,
            preSettlement: nil, volume: 10)
    }

    func testUnmodifiedCandleKitRollingWindowQualification() {
        let baseline = (0..<200).map { Candle(sdkBar: bar($0)) }
        let rolling = (1...200).map { Candle(sdkBar: bar($0)) }
        let original = Viewport(rightEdge: 145, spacing: 8)
        var viewport = original
        let anchor = original.centerX(ofCandle: 130, width: 320)
        let change = SeriesChange.between(SeriesSummary(baseline), rolling)
        XCTAssertEqual(change, .replaced)
        viewport.apply(change, previousCount: baseline.count,
                       newCount: rolling.count, rightPadding: 3)
        XCTAssertNotEqual(viewport.centerX(ofCandle: 129, width: 320), anchor)
        XCTAssertEqual(viewport.rightEdge, 203)
        print("CANDLEKIT_NATIVE_QUALIFICATION_REJECTED rolling-window viewport reset")
    }

    func testUnmodifiedCandleKitNativeAppendAndPrepend() {
        let baseline = (0..<200).map { Candle(sdkBar: bar($0)) }
        let extended = (-50...200).map { Candle(sdkBar: bar($0)) }
        let change = SeriesChange.between(SeriesSummary(baseline), extended)
        XCTAssertEqual(change, .extended(prepended: 50, appended: 1))
        var viewport = Viewport(rightEdge: 145, spacing: 8)
        let anchor = viewport.centerX(ofCandle: 130, width: 320)
        viewport.apply(change, previousCount: baseline.count,
                       newCount: extended.count, rightPadding: 3)
        XCTAssertEqual(viewport.centerX(ofCandle: 180, width: 320), anchor)
    }
}
