import Foundation
import JavaScriptCore

/// Separate from Vela's runtime. All JS objects stay on one serial worker.
final class LightweightPineWorker: @unchecked Sendable {
    static let shared = LightweightPineWorker()
    struct Study: Encodable, Sendable {
        let id, source: String
        let inputJSON: String?
        let cacheable: Bool
    }
    struct Market: Encodable, Sendable {
        let epoch, revision, symbol, timeframe: String
        let bars: [PineRuntimeBar]
        let symbolInfo: PineSymbolInfo
        init(_ request: PineRuntimeRequest, epoch: UUID, revision: UInt64) {
            self.epoch=epoch.uuidString;self.revision=String(revision)
            symbol=request.symbol;timeframe=request.timeframe
            bars=request.bars;symbolInfo=request.symbolInfo
        }
    }
    struct Outcome: Sendable {
        let id: String
        let frame: PinePlotFrame?
        let error: String?
    }
    private let queue=DispatchQueue(label:"qihui.lightweight.pine",qos:.utility)
    private let assetDirectory: URL?
    private var context: JSContext?
    init(assetDirectory: URL?=nil) {self.assetDirectory=assetDirectory}

    private final class Cancellation: @unchecked Sendable {
        private let lock=NSLock()
        private var value=false
        func cancel(){lock.lock();value=true;lock.unlock()}
        var cancelled:Bool {lock.lock();defer{lock.unlock()};return value}
    }

    // Emit individual results on the single serial worker. Cancellation
    // stops queued work between studies, not a running synchronous JS call.
    func stream(_ market:Market,studies:[Study]) -> AsyncThrowingStream<Outcome,Error> {
        let cancellation=Cancellation()
        return AsyncThrowingStream { continuation in
            continuation.onTermination={_ in cancellation.cancel()}
            queue.async {
                do {
                    try autoreleasepool {
                        try self.run(market,studies:studies,cancellation:cancellation) {
                            continuation.yield($0)
                        }
                    }
                    continuation.finish()
                } catch {continuation.finish(throwing:error)}
            }
        }
    }
    func evaluate(_ market:Market,studies:[Study]) async throws -> [Outcome] {
        try Task.checkCancellation()
        var values:[Outcome]=[]
        for try await output in stream(market,studies:studies) {
            try Task.checkCancellation()
            values.append(output)
        }
        try Task.checkCancellation()
        return values
    }
    private func runtime() throws -> JSContext {
        if let context {return context}
        guard let dir=assetDirectory ?? Bundle.main.resourceURL?.appendingPathComponent("ChartAssets/PineRuntime",isDirectory:true),
              let js=JSContext(virtualMachine:JSVirtualMachine()) else {
            throw PineRuntimeFailure(message:"Lightweight Pine 资源或上下文缺失")
        }
        var failure:String?
        js.exceptionHandler={_,e in failure=e?.toString() ?? "JavaScript 初始化失败"}
        defer {js.exceptionHandler=nil}
        for file in ["offline-runtime.js","pinets.js","lightweight-session-runtime.js"] {
            let url=dir.appendingPathComponent(file)
            js.evaluateScript(try String(contentsOf:url,encoding:.utf8),withSourceURL:url)
            if let failure {throw PineRuntimeFailure(message:failure)}
        }
        context=js
        return js
    }
    private func install(_ market:Market,into js:JSContext) throws {
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        let json=String(decoding:try encoder.encode(market),as:UTF8.self)
        var failure:String?
        js.exceptionHandler={_,e in failure=e?.toString() ?? "行情上下文异常"}
        defer {js.exceptionHandler=nil;js.setObject(nil,forKeyedSubscript:"qihuiLWMarketJSON" as NSString)}
        js.setObject(json,forKeyedSubscript:"qihuiLWMarketJSON" as NSString)
        js.evaluateScript("qihuiLWInstall(JSON.parse(qihuiLWMarketJSON))")
        if let failure {throw PineRuntimeFailure(message:failure)}
    }
    private func run(_ market:Market,studies:[Study],cancellation:Cancellation,emit:(Outcome)->Void) throws {
        var installed:JSContext?
        for study in studies {
            guard !cancellation.cancelled else{throw CancellationError()}
            let js:JSContext
            if let installed,context === installed {js=installed}
            else {
                js=try runtime()
                do {try install(market,into:js)}
                catch {context=nil;throw error}
                installed=js
            }
            let outcome:Outcome
            do {outcome = .init(id:study.id,frame:try execute(study,in:js),error:nil)}
            catch {outcome = .init(id:study.id,frame:nil,error:error.localizedDescription)}
            guard !cancellation.cancelled else{throw CancellationError()}
            emit(outcome)
        }
    }
    private func execute(_ study:Study,in js:JSContext) throws -> PinePlotFrame {
        var completion:Result<String,Error>?
        js.exceptionHandler={_,e in
            self.context=nil
            if completion==nil {completion = .failure(PineRuntimeFailure(message:e?.toString() ?? "JavaScript 异常"))}
        }
        let done:@convention(block)(String)->Void={value in
            if completion==nil {completion = .success(value)}
        }
        let fail:@convention(block)(String)->Void={message in
            if completion==nil {completion = .failure(PineRuntimeFailure(message:message))}
        }
        defer {
            js.exceptionHandler=nil
            for key in ["qihuiLWDone","qihuiLWFail","qihuiLWStudyJSON"] {js.setObject(nil,forKeyedSubscript:key as NSString)}
        }
        js.setObject(done,forKeyedSubscript:"qihuiLWDone" as NSString)
        js.setObject(fail,forKeyedSubscript:"qihuiLWFail" as NSString)
        js.setObject(String(decoding:try JSONEncoder().encode(study),as:UTF8.self),forKeyedSubscript:"qihuiLWStudyJSON" as NSString)
        let deadline=Date().addingTimeInterval(12)
        js.evaluateScript("""
        (() => {
          const done=qihuiLWDone, fail=qihuiLWFail;
          qihuiLWEvaluate(JSON.parse(qihuiLWStudyJSON)).then(done).catch(e=>fail(String(e)));
        })()
        """)
        while completion==nil && Date()<deadline {RunLoop.current.run(until:Date().addingTimeInterval(0.005))}
        guard let completion else {context=nil;throw PineRuntimeFailure(message:"Lightweight Pine 执行超时")}
        let output=try completion.get()
        guard output.utf8.count<=16*1024*1024 else {throw PineRuntimeFailure(message:"Pine 绘图数据超限")}
        return try JSONDecoder().decode(PinePlotFrame.self,from:Data(output.utf8))
    }
}
