import Foundation
import JavaScriptCore

let args = CommandLine.arguments
guard args.count == 3, let js = JSContext() else { fatalError("bundle path and experiment directory required") }
let root = URL(fileURLWithPath: args[2])
var finished = false
var passed = false
js.exceptionHandler = { _, exception in
    print("JavaScript exception: \(exception?.toString() ?? "unknown")")
    finished = true
}
let done: @convention(block) (String, String) -> Void = { result, frames in
    do {
        struct Frames: Decodable { let trend,macd,fills:PinePlotFrame }
        let data = try JSONDecoder().decode(Frames.self,from:Data(frames.utf8))
        func require(_ ok:Bool,_ reason:String) throws {
            if !ok { throw NSError(domain:"PinePlotFrame",code:1,userInfo:[NSLocalizedDescriptionKey:reason]) }
        }
        try require(data.trend.entry("Stop")?.style == "style_circles","Stop style")
        try require(data.trend.entry("Buy")?.points.filter{ $0.text == "买" && $0.value.number != nil }.count == 44,"Buy coordinates/text")
        try require(data.trend.entry("Sell")?.points.filter{ $0.text == "卖" && $0.value.number != nil }.count == 44,"Sell coordinates/text")
        try require(data.trend.entry("TrendColor")?.points.compactMap(\.color).count == 1200,"Per-bar colors")
        try require(data.macd.entry("MACD")?.style == "style_histogram","Histogram style")
        try require(Set(data.macd.entry("MACD")?.points.compactMap(\.color) ?? []).count >= 4,"Histogram colors")
        try require(data.macd.entry("Sun")?.points.filter{ $0.isSignal && $0.glyph == "☀" }.count == 42,"Sun glyph")
        try require(data.macd.entry("Moon")?.points.filter{ $0.isSignal && $0.glyph == "☾" }.count == 43,"Moon glyph")
        try require(data.fills.entry("Band")?.fillTargets.count == 2,"Fill targets")
        try require(data.fills.entry("Gradient")?.options["gradient"]?.bool == true,"Gradient options")
        try require(data.fills.entry("Gradient")?.points.contains{ $0.options["top_color"]?.text != nil && $0.options["bottom_color"]?.text != nil } == true,"Gradient colors")
        print(result); print("Swift native drawing contract passed"); passed = true
    } catch { print("Swift contract failure: \(error)") }
    finished = true
}
let fail: @convention(block) (String) -> Void = { error in
    print(error); finished = true
}
js.setObject(done, forKeyedSubscript: "qihuiDone" as NSString)
js.setObject(fail, forKeyedSubscript: "qihuiFail" as NSString)
func load(_ url: URL) throws -> String { try String(contentsOf:url,encoding:.utf8) }
js.evaluateScript(try load(root.appendingPathComponent("offline-runtime.js")))
if !finished { js.evaluateScript(try load(URL(fileURLWithPath:args[1]))) }
if !finished { js.evaluateScript(try load(root.appendingPathComponent("probe.js"))) }
if !finished {
    js.setObject(try load(root.appendingPathComponent("fixtures/trend-stop.pine")), forKeyedSubscript:"trendSource" as NSString)
    js.setObject(try load(root.appendingPathComponent("fixtures/macd.pine")), forKeyedSubscript:"macdSource" as NSString)
    js.setObject(try load(root.appendingPathComponent("fixtures/fills.pine")), forKeyedSubscript:"fillSource" as NSString)
    js.evaluateScript("qihuiPineProbe(trendSource,macdSource,fillSource).then(r=>qihuiDone(JSON.stringify(r),JSON.stringify(qihuiProbeFrames))).catch(e=>qihuiFail(String(e) + '\\n' + String(e.stack||'')))")
}
let deadline = Date().addingTimeInterval(30)
while !finished && Date() < deadline { RunLoop.current.run(until:Date().addingTimeInterval(0.01)) }
if !passed { exit(1) }
