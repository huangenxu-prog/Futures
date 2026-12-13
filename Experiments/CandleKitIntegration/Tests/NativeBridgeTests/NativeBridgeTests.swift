import Foundation
import XCTest
import CandleKitCore
@testable import NativeBridge

final class NativeBridgeTests: XCTestCase {
    func testNativeCoordinatesAndDirectSDKConversion() throws {
        let times: [Int64] = [1_796_988_300, 1_796_988_600, 1_797_225_900, 1_797_226_200]
        let bars = times.enumerated().map { index, time in
            MarketBar(time: time, open: 3200 + Double(index), high: 3210,
                      low: 3190, close: 3202, preSettlement: nil, volume: 15)
        }
        let candles = bars.map(Candle.init(sdkBar:))
        for (bar, candle) in zip(bars, candles) {
            XCTAssertEqual(candle.time.timeIntervalSince1970, Double(bar.time))
            XCTAssertEqual(candle.open, bar.open)
            XCTAssertEqual(candle.high, bar.high)
            XCTAssertEqual(candle.low, bar.low)
            XCTAssertEqual(candle.close, bar.close)
            XCTAssertEqual(candle.volume, Double(bar.volume))
        }
        let viewport = Viewport.latest(count: candles.count, spacing: 8)
        for index in 1..<candles.count {
            XCTAssertEqual(viewport.centerX(ofCandle: index, width: 320) -
                           viewport.centerX(ofCandle: index - 1, width: 320), 8)
        }
    }

    func testNativeIndicatorAndPineDisplayBoundary() throws {
        let json = """
        {"entries":[
          {"id":"line","payload":{"title":"LINE1","options":{"style":"style_line","color":"#FFFF00"},"data":[{"time":1700000000000,"value":3200},{"time":1700000300000,"value":3205}]}},
          {"id":"score","payload":{"title":"Score","options":{"style":"style_line","display":"data_window"},"data":[{"time":1700000000000,"value":0.8}]}},
          {"id":"gradient","payload":{"options":{"style":"fill","gradient":true},"data":[]}},
          {"id":"label","payload":{"options":{"style":"shape"},"data":[]}}
        ]}
        """
        let frame = try JSONDecoder().decode(PinePlotFrame.self, from: Data(json.utf8))
        let adapter = CandleKitPinePlotAdapter(formula: FormulaDefinition(), frame: frame)
        let candles = [1700000000.0, 1700000300.0].map {
            Candle(time: Date(timeIntervalSince1970: $0), open: 3200, high: 3205,
                   low: 3198, close: 3203, volume: 10)
        }
        let out = adapter.compute(candles)
        XCTAssertEqual(out.plot("line")?.values, [3200, 3205])
        XCTAssertEqual(out.plot("score")?.style, .hidden)
        XCTAssertEqual(adapter.plotColors.first!, "#FFFF00")
        XCTAssertEqual(adapter.unsupported, ["fill", "shape"])
        let macd = MACDIndicator().compute(candles)
        XCTAssertNotNil(macd.plot("histogram"))
        let roc = ROCIndicator(period: 1).compute(candles)
        XCTAssertNotNil(roc.plot("roc"))
    }

    func testOfficialIndicatorCacheSeparatesFormulasAndAsyncResults() throws {
        func frame(_ value: Double) throws -> PinePlotFrame {
            let json = """
            {"entries":[{"id":"line","payload":{"title":"Value","options":{"style":"style_line"},"data":[{"time":1700000000000,"value":\(value)}]}}]}
            """
            return try JSONDecoder().decode(PinePlotFrame.self, from: Data(json.utf8))
        }
        let a = FormulaDefinition(name: "Formula A")
        let b = FormulaDefinition(name: "Formula B")
        let one = CandleKitPinePlotAdapter(formula: a, frame: try frame(3200))
        let two = CandleKitPinePlotAdapter(formula: b, frame: try frame(3300))
        let updated = CandleKitPinePlotAdapter(formula: a, frame: try frame(3250))
        let candles = [Candle(time: Date(timeIntervalSince1970: 1700000000),
                              open: 3200, high: 3300, low: 3190, close: 3200)]
        var cache = IndicatorCache()
        let first = cache.results(for: [one, two], candles: candles)
        XCTAssertEqual(first[0].plot("line")?.values, [3200])
        XCTAssertEqual(first[1].plot("line")?.values, [3300])
        XCTAssertEqual(cache.computations, 2)
        _ = cache.results(for: [one, two], candles: candles)
        XCTAssertEqual(cache.computations, 2)
        let second = cache.results(for: [updated, two], candles: candles)
        XCTAssertEqual(second[0].plot("line")?.values, [3250])
        XCTAssertEqual(second[1].plot("line")?.values, [3300])
        XCTAssertEqual(cache.computations, 3)
    }

    func testActualPineRuntimeAndBRTOutputInventory() async throws {
        let env = ProcessInfo.processInfo.environment
        let assetPath = try XCTUnwrap(env["QIHUI_PINE_ASSETS"])
        let brtPath = try XCTUnwrap(env["QIHUI_BRT_FIXTURE"])
        let bars = (0..<1200).map { i -> MarketBar in
            let price = 3200 + 50 * sin(Double(i) / 31) + Double(i) / 20
            return MarketBar(time: 1_700_000_000 + Int64(i)*300,
                open: price, high: price+5, low: price-5, close: price+1,
                preSettlement: nil, volume: Int64(100+i%35))
        }
        let snapshot = PineChartSnapshot(symbol: "SHFE.rb2701", period: 300,
                                         tick: 1, multiplier: 10, bars: bars)
        let runtime = PineFormulaRuntime(assetDirectory: URL(fileURLWithPath: assetPath))
        let source = """
        //@version=6
        indicator("LINE1", overlay=true)
        plot(ta.ema(ta.ema(close,20),50), title="LINE1", color=color.yellow)
        """
        var formula = FormulaDefinition(name: "LINE1", source: source)
        let frame = try await runtime.evaluate(snapshot.request(for: formula))
        let adapter = CandleKitPinePlotAdapter(formula: formula, frame: frame)
        let output = adapter.compute(bars.map(Candle.init(sdkBar:)))
        let line = try XCTUnwrap(output.plots.first { $0.name == "LINE1" })
        XCTAssertEqual(line.values.count, bars.count)
        XCTAssertGreaterThan(line.values.compactMap { $0 }.count, 1000)
        XCTAssertTrue(adapter.unsupported.isEmpty, "\(adapter.unsupported)")
        // Same real PineTS execution contract, original BRT compatibility fixture.
        // Its unsupported native drawing capabilities must be explicit.
        formula = FormulaDefinition(name: "BRT", source: try String(contentsOfFile: brtPath, encoding: .utf8))
        let brtFrame = try await runtime.evaluate(snapshot.request(for: formula))
        let brt = CandleKitPinePlotAdapter(formula: formula, frame: brtFrame)
        XCTAssertNotNil(brtFrame.entry("Center Line"))
        XCTAssertTrue(brtFrame.entries.contains { $0.style == "fill" })
        XCTAssertTrue(brt.unsupported.contains("fill"))
        print("CANDLEKIT_BRT_CAPABILITY_GAPS \(brt.unsupported)")
        let complex = PineComplexDrawing(frame: brtFrame, bars: bars)
        let known = Dictionary(uniqueKeysWithValues: bars.map { ($0.time * 1000, $0) })
        let painted = try XCTUnwrap(complex.candlePlots.values.first)
        XCTAssertEqual(painted.count, bars.count)
        for candle in painted {
            let bar = try XCTUnwrap(known[candle.time])
            XCTAssertEqual(candle.open, bar.open)
            XCTAssertEqual(candle.high, bar.high)
            XCTAssertEqual(candle.low, bar.low)
            XCTAssertEqual(candle.close, bar.close)
        }
        XCTAssertGreaterThan(complex.gradients.flatMap(\.samples).count, 1000)
        XCTAssertFalse(complex.dynamicPlots.isEmpty)
        XCTAssertFalse(complex.labels.isEmpty)
        XCTAssertFalse(complex.tables.isEmpty)
        let sourceLabels = brtFrame.entries.first { $0.id == "__labels__" }?.points
            .flatMap { $0.value.items ?? [] }.filter { $0["_deleted"]?.bool != true } ?? []
        XCTAssertEqual(complex.labels.count, sourceLabels.count)
        for label in complex.labels {
            XCTAssertNotNil(known[label.time])
            XCTAssertFalse(label.text.isEmpty)
        }
        for gradient in complex.gradients {
            let first = try XCTUnwrap(brtFrame.entries.first { $0.id == gradient.anchors[0] })
            let second = try XCTUnwrap(brtFrame.entries.first { $0.id == gradient.anchors[1] })
            let a = Dictionary(first.points.compactMap { p in p.value.number.map { (p.timestampMS, $0) } }, uniquingKeysWith: { _, last in last })
            let b = Dictionary(second.points.compactMap { p in p.value.number.map { (p.timestampMS, $0) } }, uniquingKeysWith: { _, last in last })
            for sample in gradient.samples {
                XCTAssertEqual(sample.firstValue, a[sample.time])
                XCTAssertEqual(sample.secondValue, b[sample.time])
            }
        }
        print("CANDLEKIT_BRT_DRAWING_PAYLOAD candles=\(painted.count) gradientSamples=\(complex.gradients.flatMap(\.samples).count) labels=\(complex.labels.count) shapes=\(complex.absoluteShapes.flatMap(\.points).count) dynamicPlots=\(complex.dynamicPlots.count) tables=\(complex.tables.count) unsupported=\(complex.unsupported)")

    }
}
