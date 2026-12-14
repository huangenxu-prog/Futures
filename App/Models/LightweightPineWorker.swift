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
        var wireBytes:Int?=nil
        var wireDelta=false
    }
    private struct WireIdentity:Equatable {
        let epoch,symbol,timeframe:String
        let info:PineSymbolInfo
        init(_ market:Market){epoch=market.epoch;symbol=market.symbol;timeframe=market.timeframe;info=market.symbolInfo}
    }
    private struct WireState {
        let source:String
        let inputs:String?
        let token:String
        let frame:PinePlotFrame
    }
    private struct WireHeader:Decodable {
        let base:String?
        let token:String
        let metadata:PinePlotFrame.Metadata?
        let count:Int
    }
    private struct WireEntry:Decodable {
        let id,mode:String
        let payload:PinePlotValue?
        let retain:Int?
        let fields:[String:PinePlotValue]?
        let points:[PinePlotValue]?
    }
    private struct WireOutput {
        let frame:PinePlotFrame
        let bytes:Int
        let delta:Bool
    }
    private var wireIdentity:WireIdentity?
    private var wireStates:[String:WireState]=[:]
    private var wireOrder:[String]=[]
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
        wireIdentity=nil;wireStates.removeAll();wireOrder.removeAll()
        guard let dir=assetDirectory ?? Bundle.main.resourceURL?.appendingPathComponent("ChartAssets/PineRuntime",isDirectory:true),
              let js=JSContext(virtualMachine:JSVirtualMachine()) else {
            throw PineRuntimeFailure(message:"Lightweight Pine 资源或上下文缺失")
        }
        var failure:String?
        js.exceptionHandler={_,e in failure=e?.toString() ?? "JavaScript 初始化失败"}
        defer {js.exceptionHandler=nil}
        for file in ["offline-runtime.js","pinets.js","lightweight-wire-delta.js","lightweight-session-runtime.js"] {
            let url=dir.appendingPathComponent(file)
            js.evaluateScript(try String(contentsOf:url,encoding:.utf8),withSourceURL:url)
            if let failure {throw PineRuntimeFailure(message:failure)}
        }
        context=js
        return js
    }
    private func install(_ market:Market,into js:JSContext) throws {
        let identity=WireIdentity(market)
        if wireIdentity != identity {
            wireIdentity=identity;wireStates.removeAll();wireOrder.removeAll()
        }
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
            do {
                let result=try execute(study,in:js)
                outcome = .init(id:study.id,frame:result.frame,error:nil,wireBytes:result.bytes,wireDelta:result.delta)
            } catch {
                wireStates[study.id]=nil;wireOrder.removeAll{$0==study.id}
                outcome = .init(id:study.id,frame:nil,error:error.localizedDescription)
            }
            guard !cancellation.cancelled else{throw CancellationError()}
            emit(outcome)
        }
    }
    private func execute(_ study:Study,in js:JSContext) throws -> WireOutput {
        let candidate=wireStates[study.id]
        let prior:WireState? = candidate?.source==study.source && candidate?.inputs==study.inputJSON ? candidate:nil
        var completion:Result<String,Error>?
        var entryError:Error?
        var changes:[WireEntry]=[]
        var bytes=0
        // Bound every independently decoded entry and the total frame.
        // Larger aggregate frames no longer hit the former 16 MiB string cap.
        let maxEntry=16*1024*1024,maxFrame=64*1024*1024
        let decoder=JSONDecoder()
        js.exceptionHandler={_,e in
            self.context=nil
            if completion==nil {completion = .failure(PineRuntimeFailure(message:e?.toString() ?? "JavaScript 异常"))}
        }
        let entry:@convention(block)(String)->Void={value in
            guard entryError==nil else{return}
            let size=value.utf8.count
            guard changes.count<1024,size<=maxEntry,bytes<=maxFrame-size else {
                entryError=PineRuntimeFailure(message:"Pine 分批绘图数据超限");return
            }
            bytes+=size
            do {changes.append(try decoder.decode(WireEntry.self,from:Data(value.utf8)))}
            catch {entryError=error}
        }
        let done:@convention(block)(String)->Void={value in
            if completion==nil {completion = .success(value)}
        }
        let fail:@convention(block)(String)->Void={message in
            if completion==nil {completion = .failure(PineRuntimeFailure(message:message))}
        }
        defer {
            js.exceptionHandler=nil
            for key in ["qihuiLWEntry","qihuiLWDone","qihuiLWFail","qihuiLWStudyJSON","qihuiLWAck"] {js.setObject(nil,forKeyedSubscript:key as NSString)}
        }
        js.setObject(entry,forKeyedSubscript:"qihuiLWEntry" as NSString)
        js.setObject(done,forKeyedSubscript:"qihuiLWDone" as NSString)
        js.setObject(fail,forKeyedSubscript:"qihuiLWFail" as NSString)
        let ack:Any=prior.map{$0.token as Any} ?? NSNull()
        js.setObject(ack,forKeyedSubscript:"qihuiLWAck" as NSString)
        js.setObject(String(decoding:try JSONEncoder().encode(study),as:UTF8.self),forKeyedSubscript:"qihuiLWStudyJSON" as NSString)
        let deadline=Date().addingTimeInterval(12)
        js.evaluateScript("""
        (() => {
          const entry=qihuiLWEntry, done=qihuiLWDone, fail=qihuiLWFail;
          qihuiLWStream(JSON.parse(qihuiLWStudyJSON),qihuiLWAck,entry).then(done).catch(e=>fail(String(e)));
        })()
        """)
        while completion==nil && Date()<deadline {RunLoop.current.run(until:Date().addingTimeInterval(0.005))}
        guard let completion else {context=nil;throw PineRuntimeFailure(message:"Lightweight Pine 执行超时")}
        let output=try completion.get()
        if let entryError {throw entryError}
        let size=output.utf8.count
        guard size<=maxEntry,bytes<=maxFrame-size else {throw PineRuntimeFailure(message:"Pine 绘图头数据超限")}
        bytes+=size
        let header=try decoder.decode(WireHeader.self,from:Data(output.utf8))
        guard !header.token.isEmpty,header.count==changes.count,
              header.base==nil || (prior != nil && header.base==prior?.token) else {
            throw PineRuntimeFailure(message:"Pine 绘图差分版本不匹配")
        }
        let old=Dictionary((header.base==nil ? [] : prior?.frame.entries ?? []).map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        var entries:[PinePlotFrame.Entry]=[]
        var ids=Set<String>()
        entries.reserveCapacity(changes.count)
        for change in changes {
            guard ids.insert(change.id).inserted else {throw PineRuntimeFailure(message:"Pine 绘图序列重复")}
            let payload:PinePlotValue
            switch change.mode {
            case "replace":
                guard let value=change.payload else{throw PineRuntimeFailure(message:"Pine 绘图完整序列缺失")}
                payload=value
            case "splice":
                guard header.base != nil,let previous=old[change.id]?.payload["data"]?.items,
                      let retain=change.retain,retain>=0,retain<=previous.count,
                      var fields=change.fields,let points=change.points else {
                    throw PineRuntimeFailure(message:"Pine 绘图差分边界无效")
                }
                fields["data"] = .array(Array(previous.prefix(retain))+points)
                payload = .object(fields)
            default:throw PineRuntimeFailure(message:"未知 Pine 绘图差分类型")
            }
            entries.append(.init(id:change.id,payload:payload))
        }
        let frame=PinePlotFrame(metadata:header.metadata,entries:entries)
        // Commit only after every entry was decoded and reconstructed.
        wireStates[study.id]=WireState(source:study.source,inputs:study.inputJSON,token:header.token,frame:frame)
        wireOrder.removeAll{$0==study.id};wireOrder.append(study.id)
        while wireOrder.count>8 {wireStates[wireOrder.removeFirst()]=nil}
        return WireOutput(frame:frame,bytes:bytes,delta:header.base != nil)
    }
}
