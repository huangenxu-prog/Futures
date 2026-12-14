import Foundation
import JavaScriptCore
import Darwin

/// Diagnostic only: evaluate whether a larger *initial* execution allowance
/// enables exact native tail reuse at full history. Never packaged in the app.
@main struct BRTColdBudgetProbe {
    static func main() throws {
        setbuf(stdout,nil)
        let args=CommandLine.arguments
        guard args.count==4,let count=Int(args[3]),(3000...8964).contains(count),
              let js=JSContext(virtualMachine:JSVirtualMachine()) else{exit(2)}
        let root=URL(fileURLWithPath:args[1])
        var finished=false,passed=false
        js.exceptionHandler={_,exception in
            print("LW_BRT_DIAGNOSTIC_JS_ERROR "+(exception?.toString() ?? "unknown"))
            finished=true
        }
        let log:@convention(block)(String)->Void={print($0)}
        let done:@convention(block)(String)->Void={value in print(value);passed=true;finished=true}
        let fail:@convention(block)(String)->Void={value in print("LW_BRT_DIAGNOSTIC_FAILURE "+value);finished=true}
        js.setObject(log,forKeyedSubscript:"probeLog" as NSString)
        js.setObject(done,forKeyedSubscript:"probeDone" as NSString)
        js.setObject(fail,forKeyedSubscript:"probeFail" as NSString)
        for name in ["offline-runtime.js","pinets.js","lightweight-session-runtime.js"] {
            let url=root.appendingPathComponent(name)
            var code=try String(contentsOf:url,encoding:.utf8)
            if name=="lightweight-session-runtime.js" {
                let marker="s.engine.setExecutionTimeout(5000);s.engine.setMaxLoops(500000);"
                guard code.components(separatedBy:marker).count==2 else{exit(2)}
                // Change only the in-memory test adapter's cold-run allowance.
                // Its normal 5s tail allowance and 500k loop limit stay intact.
                code=code.replacingOccurrences(of:marker,with:"s.engine.setExecutionTimeout(30000);s.engine.setMaxLoops(500000);")
            }
            js.evaluateScript(code,withSourceURL:url)
            if finished{exit(1)}
        }
        js.setObject(try String(contentsOfFile:args[2],encoding:.utf8),forKeyedSubscript:"probeSource" as NSString)
        js.setObject(count,forKeyedSubscript:"probeCount" as NSString)
        js.evaluateScript("""
        (async()=>{
          const bars=Array.from({length:probeCount},(_,i)=>{
            const open=100+Math.sin(i/3),openTime=1700000000000+i*60000;
            return {open,high:open+2,low:open-2,close:open,volume:i,openTime,closeTime:openTime+60000};
          });
          const info={mintick:1,minmove:1,pricescale:1,pointvalue:10,mincontract:null,
            timezone:'Asia/Shanghai',type:'futures',currency:'CNY',prefix:'SHFE',ticker:'rb',description:'rb'};
          const study={id:'BRT',source:probeSource,cacheable:false};
          let snapshot={epoch:'warm',revision:'0',symbol:'SHFE:rb',timeframe:'1',symbolInfo:info,bars};
          const install=()=>qihuiLWInstall(JSON.parse(JSON.stringify(snapshot)));
          function canonical(frame){
            const copy=JSON.parse(frame);
            for(const entry of copy.entries){
              if(!['__labels__','__tables__'].includes(entry.id))continue;
              const ids=new Map();
              for(const sample of entry.payload.data||[]){
                if(!Array.isArray(sample.value))continue;
                for(const object of sample.value){
                  if(!object||typeof object.id!=='number')continue;
                  if(!ids.has(object.id))ids.set(object.id,ids.size);
                  object.id=ids.get(object.id);
                }
              }
            }
            return copy;
          }
          function differences(a,b,path='
          }
          install();
          let start=Date.now();
          const initial=await qihuiLWEvaluate(study);
          probeLog(JSON.stringify({stage:'cold',bars:probeCount,ms:Date.now()-start,bytes:initial.length,stats:qihuiLWStats()}));
          let last=bars.at(-1);
          bars[bars.length-1]={...last,close:last.open+0.1,volume:last.volume+1};
          snapshot.revision='1';install();start=Date.now();
          const tail=await qihuiLWEvaluate(study);
          const stats=qihuiLWStats();
          probeLog(JSON.stringify({stage:'tail',bars:probeCount,ms:Date.now()-start,bytes:tail.length,stats}));
          if(stats.tail!==1||stats.full!==1)throw Error('Expected exact native tail, not fallback');
          snapshot.epoch='independent';install();start=Date.now();
          const independent=await qihuiLWEvaluate(study);
          const diff=differences(canonical(tail),canonical(independent));
          const parity=diff.length===0;
          if(!parity)probeLog('LW_BRT_DIFF '+JSON.stringify(diff));
          probeLog(JSON.stringify({stage:'independent',bars:probeCount,ms:Date.now()-start,parity}));
          if(!parity)throw Error('Full-history BRT parity mismatch');
          probeDone('LW_BRT_COLD_AND_TAIL_PARITY_OK');
        })().catch(e=>probeFail(String(e)));
        """)
        let deadline=Date().addingTimeInterval(100)
        while !finished && Date()<deadline {RunLoop.current.run(until:Date().addingTimeInterval(0.01))}
        if !passed {exit(1)}
    }
}
,out=[]){
            if(out.length>=8||a===b)return out;
            if(a===null||b===null||typeof a!=='object'||typeof b!=='object'){
              out.push({path,a,b});return out;
            }
            const keys=[...new Set([...Object.keys(a),...Object.keys(b)])].sort();
            for(const k of keys){differences(a[k],b[k],path+'.'+k,out);if(out.length>=8)break;}
            return out;
          }
          install();
          let start=Date.now();
          const initial=await qihuiLWEvaluate(study);
          probeLog(JSON.stringify({stage:'cold',bars:probeCount,ms:Date.now()-start,bytes:initial.length,stats:qihuiLWStats()}));
          let last=bars.at(-1);
          bars[bars.length-1]={...last,close:last.open+0.1,volume:last.volume+1};
          snapshot.revision='1';install();start=Date.now();
          const tail=await qihuiLWEvaluate(study);
          const stats=qihuiLWStats();
          probeLog(JSON.stringify({stage:'tail',bars:probeCount,ms:Date.now()-start,bytes:tail.length,stats}));
          if(stats.tail!==1||stats.full!==1)throw Error('Expected exact native tail, not fallback');
          snapshot.epoch='independent';install();start=Date.now();
          const independent=await qihuiLWEvaluate(study);
          const parity=canonical(tail)===canonical(independent);
          probeLog(JSON.stringify({stage:'independent',bars:probeCount,ms:Date.now()-start,parity}));
          if(!parity)throw Error('Full-history BRT parity mismatch');
          probeDone('LW_BRT_COLD_AND_TAIL_PARITY_OK');
        })().catch(e=>probeFail(String(e)));
        """)
        let deadline=Date().addingTimeInterval(100)
        while !finished && Date()<deadline {RunLoop.current.run(until:Date().addingTimeInterval(0.01))}
        if !passed {exit(1)}
    }
}
