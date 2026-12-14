import Foundation
import JavaScriptCore
import CryptoKit

// Isolated cold-path A/B. No App resources, runtime mutation or tail authorization.
@main struct UpstreamColdAB {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 4 else { exit(2) }
        let root = URL(fileURLWithPath: args[1])
        let fixture = try String(contentsOfFile: args[2], encoding: .utf8)
        let output = URL(fileURLWithPath: args[3])
        var records = [[String: Any]]()
        for round in 0..<4 {
            // Alternate order on the same runner; 3 strict attempts, one
            // separately labeled extended diagnostic for output parity.
            let arms = round % 2 == 0 ? ["stock", "candidate"] : ["candidate", "stock"]
            let budget = round == 3 ? 60000 : 5000
            for arm in arms {
                guard let js = JSContext(virtualMachine: JSVirtualMachine()) else { exit(2) }
                var result: [String: Any]?
                var exception: String?
                js.exceptionHandler = { _, value in exception = value?.toString() ?? "Unknown JS exception" }
                let complete: @convention(block) (String) -> Void = { value in
                    result = (try? JSONSerialization.jsonObject(with: Data(value.utf8))) as? [String: Any]
                    if result == nil { exception = "Invalid result" }
                }
                js.setObject(complete, forKeyedSubscript: "complete" as NSString)
                let files = [
                    root.appendingPathComponent("stock/offline-runtime.js"),
                    root.appendingPathComponent(arm + "/pinets.js"),
                    root.appendingPathComponent("vela-objects.js"),
                    root.appendingPathComponent("projection.js")
                ]
                for file in files {
                    js.evaluateScript(try String(contentsOf: file, encoding: .utf8), withSourceURL: file)
                    if exception != nil { break }
                }
                js.setObject(fixture, forKeyedSubscript: "scriptSource" as NSString)
                js.setObject(budget, forKeyedSubscript: "budget" as NSString)
                if exception == nil {
                    js.evaluateScript("""
                    (async()=>{
                      const bars=Array.from({length:3000},(_,i)=>{
                        const open=100+Math.sin(i/3),openTime=1700000000000+i*60000;
                        return {open,high:open+2,low:open-2,close:open,volume:i,openTime,closeTime:openTime+60000};
                      });
                      const info={mintick:1,minmove:1,pricescale:1,pointvalue:10,mincontract:null,
                        timezone:'Asia/Shanghai',type:'futures',currency:'CNY',prefix:'SHFE',ticker:'rb',tickerid:'SHFE:rb',description:'rb'};
                      const provider={async getMarketData(sym,tf,limit,start,end){
                        if(sym!=='SHFE:rb'||tf!=='1')throw Error('Unexpected secondary context');
                        return bars.filter(b=>(start==null||b.openTime>=start)&&(end==null||b.openTime<=end));
                      },async getSymbolInfo(){return {...info}}};
                      let phase='prepare',started=Date.now(),prepareMs=null,executeMs=null;
                      try{
                        const indicator=new PineTSLib.Indicator(scriptSource);
                        indicator.prepare({sourceMode:'nativePine'});
                        prepareMs=Date.now()-started;
                        const engine=new PineTSLib.PineTS(provider,'SHFE:rb','1',bars.length);
                        engine.setExecutionTimeout(budget);engine.setMaxLoops(500000);
                        phase='execute';started=Date.now();
                        const ctx=await engine.run(indicator,undefined,undefined,{sourceMode:'nativePine'});
                        executeMs=Date.now()-started;
                        phase='project';started=Date.now();
                        const frame={entries:Object.entries(ctx.plots).map(([id,payload])=>({id,payload})),
                          metadata:{title:ctx.indicator.title,overlay:ctx.indicator.overlay===true}};
                        const model=QihuiProject(frame,bars);
                        // Keep all ordinary plot data, including hidden signals and
                        // anchors. Projected object IDs are normalized by current
                        // production projection. Preserve undefined/NaN explicitly.
                        const canonical=(v)=>{
                          if(v===undefined)return {__labValue:'undefined'};
                          if(typeof v==='number'&&!Number.isFinite(v))return {__labValue:String(v)};
                          if(typeof v==='number'&&Object.is(v,-0))return {__labValue:'-0'};
                          if(Array.isArray(v))return v.map(canonical);
                          if(v&&typeof v==='object')return Object.fromEntries(Object.keys(v).sort().map(k=>[k,canonical(v[k])]));
                          return v;
                        };
                        const payload=JSON.stringify(canonical({model,ordinary:frame.entries.filter(e=>!e.id.startsWith('__'))}));
                        complete(JSON.stringify({ok:true,prepareMs,executeMs,projectMs:Date.now()-started,
                          unsupported:model.unsupported,series:model.series.length,payload}));
                      }catch(e){complete(JSON.stringify({ok:false,phase,elapsedMs:Date.now()-started,prepareMs,executeMs,error:String(e)}));}
                    })();
                    """)
                }
                let deadline = Date().addingTimeInterval(Double(budget)/1000 + 35)
                while result == nil && exception == nil && Date() < deadline {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.01))
                }
                var record = result ?? ["ok": false, "error": exception ?? "Host deadline"]
                if let payload = record.removeValue(forKey: "payload") as? String {
                    record["digest"] = SHA256.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
                }
                record["round"] = round
                record["arm"] = arm
                record["budgetMs"] = budget
                records.append(record)
                print("LW_UPSTREAM_COLD_AB " + String(decoding: try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]), as: UTF8.self))
            }
        }
        let stock = records.filter { $0["arm"] as? String == "stock" }
        let candidate = records.filter { $0["arm"] as? String == "candidate" }
        let strictCandidate = candidate.filter { $0["budgetMs"] as? Int == 5000 }
        let a = stock.last?["digest"] as? String, b = candidate.last?["digest"] as? String
        let parity = a != nil && a == b && records.allSatisfy { r in
            guard r["ok"] as? Bool == true else { return true }
            return (r["digest"] as? String) == a
        }
        let pass = parity && strictCandidate.count == 3 && strictCandidate.allSatisfy { $0["ok"] as? Bool == true }
        let report: [String: Any] = ["pass":pass,"coldOutputParity":parity,"records":records,
                                    "scope":"Synthetic 3000-bar BRT, macOS JavaScriptCore; not real iOS WKWebView or live-tail approval"]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted,.sortedKeys]).write(to: output)
        print("LW_UPSTREAM_COLD_AB_RESULT pass=\(pass) parity=\(parity)")
        if !pass { exit(1) }
    }
}
