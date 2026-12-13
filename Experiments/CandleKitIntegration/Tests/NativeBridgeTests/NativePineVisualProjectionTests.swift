import Foundation
import XCTest
@testable import NativeBridge

final class NativePineVisualProjectionTests: XCTestCase {
    func testExactIndexColorAndGapBoundary() throws {
        let source = """
        {"entries":[
          {"id":"trend","payload":{"title":"Trend","options":{"style":"style_linebr","linewidth":3},"data":[
            {"time":1000,"value":20,"options":{"color":"#FF0000"}},
            {"time":2000,"value":21,"options":{"color":"#00FF00"}},
            {"time":4000,"value":24,"options":{"color":"#FF0000"}}]}},
          {"id":"fill","payload":{"title":"Gradient","options":{"style":"fill","gradient":true},"data":[
            {"time":1000,"value":null,"options":{"top_value":25,"bottom_value":20,"top_color":"#FF000080","bottom_color":"#FF000000"}},
            {"time":2000,"value":null,"options":{"top_value":26,"bottom_value":21,"top_color":"#FF000080","bottom_color":"#FF000000"}},
            {"time":4000,"value":null,"options":{"top_value":29,"bottom_value":24,"top_color":"#FF000080","bottom_color":"#FF000000"}}]}},
          {"id":"tp","payload":{"title":"TP1","options":{"style":"shape","location":"Absolute","shape":"shape_xcross"},"data":[{"time":2000,"value":27},{"time":4000,"value":null}]}}
        ]}
        """
        let frame = try JSONDecoder().decode(PinePlotFrame.self, from: Data(source.utf8))
        let projection = NativePineVisualProjection(frame: frame, timestampsMS: [1000,2000,3000,4000])
        XCTAssertEqual(projection.frame, frame)
        let segment = try XCTUnwrap(projection.lines.first?.segments.first)
        XCTAssertEqual(projection.lines.first?.segments.count, 1)
        XCTAssertEqual(segment.first.index, 0)
        XCTAssertEqual(segment.last.index, 1)
        XCTAssertEqual(segment.first.value, 20)
        XCTAssertEqual(segment.last.value, 21)
        XCTAssertEqual(segment.first.color, "#FF0000")
        XCTAssertEqual(segment.last.color, "#00FF00")
        let strip = try XCTUnwrap(projection.gradients.first?.strips.first)
        XCTAssertEqual(projection.gradients.first?.strips.count, 1)
        XCTAssertEqual(strip.first.top, 25)
        XCTAssertEqual(strip.last.bottom, 21)
        XCTAssertEqual(projection.markers.count, 1)
        XCTAssertEqual(projection.markers.first?.index, 1)
        XCTAssertEqual(projection.markers.first?.value, 27)
        XCTAssertTrue(projection.unmatchedTimestamps.isEmpty)
        XCTAssertTrue(projection.unsupported.isEmpty)
    }

    func testLiveLabelsAndHistogramPreserveSignalPosition() throws {
        let source = """
        {"entries":[
          {"id":"__labels__","payload":{"data":[
            {"time":1000,"value":[{"x":0,"y":99,"style":"label_up","text":"stale"}]},
            {"time":2000,"value":[
              {"x":1,"y":21,"xloc":"bi","yloc":"price","style":"style_label_up","text":"买","color":"#FF0000","textcolor":"#FFFFFF"},
              {"x":1000,"y":23,"xloc":"bt","yloc":"price","style":"label_down","text":"卖"},
              {"x":0,"y":99,"style":"label_up","text":"deleted","_deleted":true}
            ]}]}},
          {"id":"hist","payload":{"title":"MACD","options":{"style":"style_histogram","histbase":0,"linewidth":2},"data":[
            {"time":1000,"value":-2,"options":{"color":"#00FF00"}},
            {"time":2000,"value":1,"options":{"color":"#FF0000"}}]}}
        ]}
        """
        let frame = try JSONDecoder().decode(PinePlotFrame.self, from: Data(source.utf8))
        let projection = NativePineVisualProjection(frame: frame, timestampsMS: [1000,2000])
        XCTAssertEqual(projection.labels.map(\.text), ["买","卖"])
        XCTAssertEqual(projection.labels.map(\.index), [1,0])
        XCTAssertEqual(projection.labels.map(\.value), [21,23])
        XCTAssertEqual(projection.histograms.first?.points.map(\.value), [-2,1])
        XCTAssertEqual(projection.histograms.first?.points.map(\.color), ["#00FF00","#FF0000"])
        XCTAssertTrue(projection.unsupported.isEmpty)
    }

    func testFillRespectsHiddenAnchorsAndDoesNotPaintInactiveMode() throws {
        let source = """
        {"entries":[
          {"id":"anchorA","payload":{"options":{"display":"none"},"data":[
            {"time":1000,"value":20},{"time":2000,"value":21},{"time":3000,"value":null}]}},
          {"id":"anchorB","payload":{"data":[
            {"time":1000,"value":10},{"time":2000,"value":11},{"time":3000,"value":12}]}},
          {"id":"fill","payload":{"options":{"style":"fill","plot1":"anchorA","plot2":"anchorB","color":"#FF0000"},"data":[
            {"time":1000,"value":null},{"time":2000,"value":null,"options":{"color":"#00FF00"}},{"time":3000,"value":null}]}},
          {"id":"char","payload":{"options":{"style":"char","location":"Bottom","char":"☀"},"data":[
            {"time":1000,"value":false},{"time":2000,"value":true}]}},
          {"id":"marker","payload":{"options":{"style":"shape","location":"Absolute","shape":"shape_label_down","text":"卖"},"data":[
            {"time":2000,"value":23}]}}
        ]}
        """
        let frame = try JSONDecoder().decode(PinePlotFrame.self, from: Data(source.utf8))
        let projection = NativePineVisualProjection(frame: frame, timestampsMS: [1000, 2000, 3000])
        XCTAssertEqual(projection.lines.map(\.id), ["anchorB"])
        let strips = try XCTUnwrap(projection.gradients.first?.strips)
        XCTAssertEqual(strips.count, 1)
        XCTAssertEqual(strips.first?.last.top, 21)
        XCTAssertEqual(strips.first?.last.bottom, 11)
        XCTAssertEqual(strips.first?.last.topColor, "#00FF00")
        XCTAssertEqual(projection.glyphs.map(\.index), [1])
        XCTAssertEqual(projection.labels.map(\.text), ["卖"])
        XCTAssertTrue(projection.unsupported.isEmpty)
    }

    func testRealBRTVisualProjectionUsesUnchangedPineOutput() async throws {
        let env = ProcessInfo.processInfo.environment
        let directory = try XCTUnwrap(env["QIHUI_PINE_ASSETS"])
        let fixture = try XCTUnwrap(env["QIHUI_BRT_FIXTURE"])
        let bars = (0..<1200).map { i -> MarketBar in
            let close = ((100 + 0.025*Double(i) + 8*sin(Double(i)*0.23) + 2*sin(Double(i)*0.61))*100).rounded()/100
            let open = ((close+0.4*cos(Double(i)))*100).rounded()/100
            return MarketBar(time: 1_700_000_000+Int64(i)*1800,
                open: open, high: close+1, low: close-1, close: close,
                preSettlement: nil, volume: Int64(100+i))
        }
        let market = PineChartSnapshot(symbol: "SHFE.rb2701", period: 1800,
                                       tick: 0.01, multiplier: 10, bars: bars)
        let formula = FormulaDefinition(name: "BRT", source: try String(contentsOfFile: fixture, encoding: .utf8))
        let output = try await PineFormulaRuntime(assetDirectory: URL(fileURLWithPath: directory)).evaluate(market.request(for: formula))
        let projection = NativePineVisualProjection(frame: output, timestampsMS: bars.map { $0.time*1000 })
        XCTAssertEqual(projection.frame, output)
        XCTAssertTrue(projection.unmatchedTimestamps.isEmpty)
        let center = try XCTUnwrap(projection.lines.first { $0.title == "Band Center" })
        XCTAssertGreaterThan(center.segments.count, 1000)
        XCTAssertGreaterThan(Set(center.segments.compactMap { $0.last.color }).count, 1)
        for title in ["Center Gradient", "Trail Gradient"] {
            let disabled = try XCTUnwrap(projection.gradients.first { $0.title == title })
            XCTAssertTrue(disabled.strips.isEmpty)
        }
        for title in ["Bullish Outer Gradient", "Bearish Outer Gradient"] {
            let gradient = try XCTUnwrap(projection.gradients.first { $0.title == title })
            XCTAssertFalse(gradient.strips.isEmpty, title)
        }
        let lookup = Dictionary(uniqueKeysWithValues: bars.enumerated().map { ($0.element.time*1000,$0.offset) })
        for segment in center.segments {
            let p = try XCTUnwrap(output.entry("Band Center")?.points.first { lookup[$0.timestampMS] == segment.last.index })
            XCTAssertEqual(segment.last.value, p.value.number)
        }
        XCTAssertGreaterThan(projection.labels.count, 0)
        XCTAssertTrue(projection.labels.contains { $0.style == "label_up" })
        XCTAssertTrue(projection.labels.contains { $0.style == "label_down" })
        XCTAssertEqual(projection.paintedCandles.count, bars.count)
        XCTAssertFalse(projection.markers.isEmpty)
        for marker in projection.markers {
            let entry = try XCTUnwrap(output.entries.first { $0.id == marker.id })
            let point = try XCTUnwrap(entry.points.first { $0.timestampMS == bars[marker.index].time*1000 })
            XCTAssertEqual(marker.value, point.value.number)
        }
        XCTAssertTrue(projection.tables.contains { table in
            (table["cells"]?.items ?? []).flatMap { $0.items ?? [] }.contains { $0["text"]?.text == "Bull Probability" }
        })
        XCTAssertTrue(projection.unsupported.isEmpty, projection.unsupported.joined(separator: ", "))
        XCTAssertFalse(projection.unsupported.contains("candle"))
        XCTAssertFalse(projection.unsupported.contains("__labels__"))
        XCTAssertFalse(projection.unsupported.contains(where: { $0.hasPrefix("shape location: TP") }))
        // Emit exact non-numeric payload examples for the next rendering step.
        // No synthetic label or inferred buy/sell direction is acceptable.
        for entry in output.entries where entry.isObjectCollection || entry.style == "candle" || entry.style == "shape" {
            let examples = entry.points.filter { $0.value.number != nil || $0.value.fields != nil || !($0.value.items ?? []).isEmpty }
            print("PINE_VISUAL_PAYLOAD", entry.id, entry.title, entry.options, String(describing: examples.first))
        }
        print("PINE_VISUAL_REMAINING", projection.unsupported, "markers", projection.markers.count)
    }
}
