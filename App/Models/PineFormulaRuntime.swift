import Foundation
import JavaScriptCore

struct PineRuntimeFailure: LocalizedError, Sendable {
    let message:String
    var errorDescription:String? { message }
}

struct PineRuntimeBar: Encodable, Equatable, Sendable {
    let open,high,low,close,volume:Double
    /// Real exchange timestamps in milliseconds, not TradingChart's synthetic axis.
    let openTime,closeTime:Int64
}

struct PineSymbolInfo: Encodable, Equatable, Sendable {
    let mintick:Double
    let minmove,pricescale:Int
    let pointvalue,mincontract:Double?
    let timezone,type,currency,prefix,ticker,description:String
}

struct PineRuntimeRequest: Encodable, Equatable, Sendable {
    let source,symbol,timeframe:String
    let bars:[PineRuntimeBar]
    var inputJSON: String? = nil
    let symbolInfo:PineSymbolInfo
}

/// A single background worker for all user-authored scripts. No app/market/trading
/// objects are injected into the JavaScript context. A script change or execution error discards its VM.
final class PineFormulaRuntime: @unchecked Sendable {
    static let shared = PineFormulaRuntime()
    private let queue = DispatchQueue(label:"qihui.pine.worker",qos:.utility)
    private let assetDirectory:URL?
    // Confined to queue. A JSContext retains the upstream compiled indicator
    // and the latest market snapshot for same-script calls to updateTail.
    private var session: (source: String, context: JSContext)?
    init(assetDirectory:URL? = nil) {
        self.assetDirectory=assetDirectory
    }

    func evaluate(_ request:PineRuntimeRequest) async throws -> PinePlotFrame {
        try Task.checkCancellation()
        let output:PinePlotFrame = try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let output=try autoreleasepool { try self.execute(request) }
                    continuation.resume(returning:output)
                } catch { continuation.resume(throwing:error) }
            }
        }
        try Task.checkCancellation()
        return output
    }

    private func execute(_ request:PineRuntimeRequest) throws -> PinePlotFrame {
        guard !Thread.isMainThread else { throw PineRuntimeFailure(message:"Pine 禁止在主线程执行") }
        guard let directory=assetDirectory ?? Bundle.main.resourceURL?.appendingPathComponent("ChartAssets/PineRuntime",isDirectory:true) else {
            throw PineRuntimeFailure(message:"PineTS 资源缺失")
        }
        guard request.source.utf8.count <= 65_536, !request.bars.isEmpty, request.bars.count <= 8964 else {
            throw PineRuntimeFailure(message:"Pine 公式或历史数据超限")
        }
        let input=try JSONEncoder().encode(request)
        let reuse = session?.source == request.source
        guard let js = reuse ? session?.context : JSContext(virtualMachine: JSVirtualMachine()) else {
            throw PineRuntimeFailure(message:"Pine JavaScriptCore 初始化失败")
        }
        // Accessed only on this worker; no JSValue is sent across threads.
        var completion:Result<String,Error>?
        js.exceptionHandler={ _,exception in
            completion = .failure(PineRuntimeFailure(message:exception?.toString() ?? "Pine 执行异常"))
        }
        func load(_ file:String) throws {
            let url=directory.appendingPathComponent(file)
            let source=try String(contentsOf:url,encoding:.utf8)
            js.evaluateScript(source,withSourceURL:url)
            if let completion { _ = try completion.get() }
        }
        defer {
            js.exceptionHandler=nil
            js.setObject(nil,forKeyedSubscript:"qihuiNativeDone" as NSString)
            js.setObject(nil,forKeyedSubscript:"qihuiNativeFail" as NSString)
            js.setObject(nil,forKeyedSubscript:"qihuiRequestJSON" as NSString)
        }
        var succeeded = false
        defer { if !succeeded { session = nil } }
        if !reuse {
            try load("offline-runtime.js")
            try load("pinets.js")
        }
        let done:@convention(block) (String)->Void = { result in
            if completion == nil { completion = .success(result) }
        }
        let fail:@convention(block) (String)->Void = { message in
            if completion == nil { completion = .failure(PineRuntimeFailure(message:message)) }
        }
        js.setObject(done,forKeyedSubscript:"qihuiNativeDone" as NSString)
        js.setObject(fail,forKeyedSubscript:"qihuiNativeFail" as NSString)
        js.setObject(String(decoding:input,as:UTF8.self),forKeyedSubscript:"qihuiRequestJSON" as NSString)
        let deadline=Date().addingTimeInterval(12)
        js.evaluateScript("""
        qihuiRunPine(JSON.parse(qihuiRequestJSON)).then(plots => {
          const entries=Object.entries(plots).map(([id,payload])=>({id,payload}));
          qihuiNativeDone(JSON.stringify({entries, metadata:qihuiPineMetadata()}));
        }).catch(e => qihuiNativeFail(String(e)));
        """)
        // The upstream cooperative execution budget is the CPU limit. This
        // deadline bounds asynchronous waiting, not an uninterruptible JS call.
        while completion == nil && Date() < deadline {
            RunLoop.current.run(until:Date().addingTimeInterval(0.005))
        }
        guard let completion else { throw PineRuntimeFailure(message:"Pine 执行超时") }
        let result=try completion.get()
        guard result.utf8.count<=16*1024*1024 else { throw PineRuntimeFailure(message:"Pine 绘图数据超限") }
        let frame = try JSONDecoder().decode(PinePlotFrame.self, from: Data(result.utf8))
        session = (request.source, js)
        succeeded = true
        return frame
    }
}
