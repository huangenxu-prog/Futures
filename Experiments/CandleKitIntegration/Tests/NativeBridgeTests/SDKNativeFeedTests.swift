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
    func testOfficialCandleDataContract() {
        let feed = DirectChartFeed<[MarketBar]>()
        let native = SDKNativeFeed()
        let first = MarketBar(time: 1_700_000_000, open: 3211.25,
            high: 3224.5, low: 3200.75, close: 3218.5, preSettlement: 3190,
            volume: 12345, openInterest: 67890, closeInterest: 67900)
        let next = MarketBar(time: 1_700_000_300, open: 3218.5,
            high: 3218.5, low: 3218.5, close: 3218.5, preSettlement: 3190,
            volume: 0, openInterest: 67900, closeInterest: 67900)
        feed.publish(key: "contract:300", snapshot: [first, next])
        native.attach(feed, key: "contract:300", fallback: [])
        // Expected values are independent of Candle.init(sdkBar:).
        XCTAssertEqual(native.candles, [
            Candle(time: Date(timeIntervalSince1970: 1_700_000_000),
                open: 3211.25, high: 3224.5, low: 3200.75, close: 3218.5, volume: 12345),
            Candle(time: Date(timeIntervalSince1970: 1_700_000_300),
                open: 3218.5, high: 3218.5, low: 3218.5, close: 3218.5, volume: 0)
        ])
        let revised = MarketBar(time: next.time, open: 3218.5, high: 3231,
            low: 3210, close: 3226.5, preSettlement: 3190, volume: 654)
        feed.publish(key: "contract:300", snapshot: [first, revised], tailOnly: true)
        XCTAssertEqual(native.candles.count, 2)
        XCTAssertEqual(native.candles[0].volume, 12345)
        XCTAssertEqual(native.candles[1], Candle(time: Date(timeIntervalSince1970: 1_700_000_300),
            open: 3218.5, high: 3231, low: 3210, close: 3226.5, volume: 654))
        let older = MarketBar(time: 1_699_999_700, open: 3198,
            high: 3211.25, low: 3190, close: 3211.25, preSettlement: nil, volume: 321)
        XCTAssertTrue(native.prepend([older], key: "contract:300", before: first.time))
        XCTAssertEqual(native.candles.map(\.time), [1_699_999_700.0, 1_700_000_000.0, 1_700_000_300.0].map { Date(timeIntervalSince1970: $0) })
        XCTAssertFalse(native.prepend([older], key: "contract:300", before: first.time))
        native.detach()
        print("CANDLEKIT_OFFICIAL_OHLCV_CONTRACT_OK")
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

    // Model the existing Vela subscription with its production feed contract,
    // not a second renderer. A new owner must receive a complete baseline even
    // when the most recent published frame was marked tail-only.
    @MainActor
    func testVelaNativeVelaFeedHandoff() async throws {
        let feed = DirectChartFeed<[MarketBar]>()
        let key = "rb:300"
        let firstOwner = UUID()
        let secondOwner = UUID()
        let native = SDKNativeFeed()
        let initial = (0..<200).map { bar($0) }
        var velaFull = [[MarketBar]]()
        var velaTail = [[MarketBar]]()

        feed.publish(key: key, snapshot: initial)
        feed.attach(key: key, owner: firstOwner, fallback: [],
                    receiveTail: { velaTail.append($0) },
                    receive: { velaFull.append($0) })
        XCTAssertEqual(velaFull.count, 1)
        var updated = initial
        updated[199] = bar(199, close: 3250)
        feed.publish(key: key, snapshot: updated, tailOnly: true)
        XCTAssertEqual(velaTail.last?.last?.close, 3250)

        native.attach(feed, key: key, fallback: initial)
        feed.detach(owner: firstOwner)
        XCTAssertEqual(native.candles, updated.map(Candle.init(sdkBar:)))
        updated[199] = bar(199, close: 3260)
        feed.publish(key: key, snapshot: updated, tailOnly: true)
        XCTAssertEqual(native.candles.last?.close, 3260)
        XCTAssertEqual(velaTail.count, 1)

        velaFull.removeAll()
        velaTail.removeAll()
        feed.attach(key: key, owner: secondOwner, fallback: initial,
                    receiveTail: { velaTail.append($0) },
                    receive: { velaFull.append($0) })
        native.detach()
        XCTAssertEqual(velaFull.count, 1)
        XCTAssertEqual(velaFull.last?.count, 200)
        XCTAssertEqual(velaFull.last?.last?.close, 3260)
        XCTAssertTrue(velaTail.isEmpty)

        updated[199] = bar(199, close: 3270)
        feed.publish(key: key, snapshot: updated, tailOnly: true)
        XCTAssertEqual(velaTail.count, 1)
        XCTAssertEqual(velaTail.last?.last?.close, 3270)
        XCTAssertEqual(native.candles.last?.close, 3260)
        feed.detach(owner: secondOwner)
    }
}
