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
let done: @convention(block) (String) -> Void = { result in
    print(result); passed = true; finished = true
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
    js.evaluateScript("qihuiPineProbe(trendSource,macdSource).then(r=>qihuiDone(JSON.stringify(r))).catch(e=>qihuiFail(String(e) + '\\n' + String(e.stack||'')))")
}
let deadline = Date().addingTimeInterval(30)
while !finished && Date() < deadline { RunLoop.current.run(until:Date().addingTimeInterval(0.01)) }
if !passed { exit(1) }
