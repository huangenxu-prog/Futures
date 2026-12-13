import Foundation
import XCTest
import CandleKitCore
@testable import NativeBridge

final class SDKNativeFeedTests: XCTestCase {
    private func bar(_ i: Int, close: Double = 3200) -> MarketBar {
        MarketBar(time: 1_700_000_000 + Int64(i) * 300,
                  open: 3200, high: 3300, low: 3100, close: close,
                  preSettlement: nil, volume: 10)
    }

    @MainActor
    func testProductionFeedLifecycleAndNativeViewport() async throws {
        let feed = DirectChartFeed<[MarketBar]>()
        let native = SDKNativeFeed()
        let initial = (0..<200).map { bar($0) }
        feed.publish(key: "rb:300", snapshot: initial)
        native.attach(feed, key: "rb:300", fallback: [])
        XCTAssertEqual(native.candles, initial.map(Candle.init(sdkBar:)))
        let baseline = SeriesSummary(native.candles)
        var viewport = Viewport(rightEdge: 145, spacing: 8)
        let anchor = viewport.centerX(ofCandle: 130, width: 320)
        var updated = initial
        updated[199] = bar(199, close: 3250)
        feed.publish(key: "rb:300", snapshot: updated, tailOnly: true)
        XCTAssertEqual(native.candles.last?.close, 3250)
        XCTAssertEqual(SeriesChange.between(baseline, native.candles), .unchanged)

        let rollover = (1...200).map { bar($0, close: $0 == 175 ? 3270 : 3200) }
        feed.publish(key: "rb:300", snapshot: rollover)
        XCTAssertEqual(Array(native.candles.dropFirst()), rollover.map(Candle.init(sdkBar:)))
        let change = SeriesChange.between(baseline, native.candles)
        XCTAssertEqual(change, .extended(prepended: 0, appended: 1))
        viewport.apply(change, previousCount: 200, newCount: 201, rightPadding: 3)
        XCTAssertEqual(viewport.centerX(ofCandle: 130, width: 320), anchor)
        XCTAssertTrue(native.prepend((-50..<0).map { bar($0) }, key: "rb:300", before: initial[0].time))
        let before = SeriesSummary(native.candles)
        XCTAssertFalse(native.prepend((-50..<0).map { bar($0) }, key: "rb:300", before: initial[0].time))
        feed.publish(key: "rb:300", snapshot: (2...201).map { bar($0) })
        XCTAssertEqual(SeriesChange.between(before, native.candles), .extended(prepended: 0, appended: 1))
        XCTAssertEqual(native.candles.first?.time, Candle(sdkBar: bar(-50)).time)
        let other = (300...499).map { bar($0) }
        feed.publish(key: "ag:900", snapshot: other)
        XCTAssertEqual(native.candles.count, 252)
        native.attach(feed, key: "ag:900", fallback: [])
        XCTAssertEqual(native.candles, other.map(Candle.init(sdkBar:)))
        XCTAssertFalse(native.prepend(initial, key: "rb:300", before: other[0].time))

        // Switching to a different owner must not let the old owner cancel it.
        let next = SDKNativeFeed()
        next.attach(feed, key: "ag:900", fallback: [])
        native.detach()
        let later = (301...500).map { bar($0) }
        feed.publish(key: "ag:900", snapshot: later)
        XCTAssertEqual(next.candles.last?.time, Candle(sdkBar: bar(500)).time)
        XCTAssertEqual(native.candles.last?.time, Candle(sdkBar: bar(499)).time)
        next.detach()
        feed.publish(key: "ag:900", snapshot: (302...501).map { bar($0) })
        XCTAssertEqual(next.candles.last?.time, Candle(sdkBar: bar(500)).time)
        print("CANDLEKIT_DIRECT_CHART_FEED_LIFECYCLE_OK")
    }
}
