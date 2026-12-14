import Foundation
import JavaScriptCore
import Darwin

/// Standalone profiling only; never included in the production runtime.
/// Explicit input variants are diagnostic, not a proposed default change.
@main struct BRTStageProfile {
    static func main() throws {
        setbuf(stdout,nil)
        let args=CommandLine.arguments
        guard args.count==5,let count=Int(args[3]),[3000,8964].contains(count),
              ["default","visual-off"].contains(args[4]),
              let js=JSContext(virtualMachine:JSVirtualMachine()) else{exit(2)}
        let root=URL(fileURLWithPath:args[1])
        var finished=false,passed=false
        let log:@convention(block)(String)->Void={print($0)}
        let done:@convention(block)(String)->Void={value in print(value);passed=true;finished=true}
        let fail:@convention(block)(String)->Void={value in print("LW_BRT_PROFILE_FAILURE "+value);finished=true}
        js.exceptionHandler={_,e in print("LW_BRT_PROFILE_JS_ERROR "+(e?.toString() ?? "unknown"));finished=true}
        js.setObject(log,forKeyedSubscript:"profileLog" as NSString)
        js.setObject(done,forKeyedSubscript:"profileDone" as NSString)
        js.setObject(fail,forKeyedSubscript:"profileFail" as NSString)
        for name in ["offline-runtime.js","pinets.js","lightweight-wire-delta.js"] {
            let url=root.appendingPathComponent(name)
            js.evaluateScript(try String(contentsOf:url,encoding:.utf8),withSourceURL:url)
            if finished{exit(1)}
        }
        js.setObject(try String(contentsOfFile:args[2],encoding:.utf8),forKeyedSubscript:"profileSource" as NSString)
        js.setObject(count,forKeyedSubscript:"profileCount" as NSString)
        js.setObject(args[4],forKeyedSubscript:"profileMode" as NSString)
        js.evaluateScript("""
        (async()=>{
          const bars=Array.from({length:profileCount},(_,i)=>{
            const open=100+Math.sin(i/3),openTime=1700000000000+i*60000;
            return {open,high:open+2,low:open-2,close:open,volume:i,openTime,closeTime:openTime+60000};
          });
          const info={mintick:1,minmove:1,pricescale:1,pointvalue:10,mincontract:null,
            timezone:'Asia/Shanghai',type:'futures',currency:'CNY',prefix:'SHFE',ticker:'rb',tickerid:'SHFE:rb',description:'rb'};
          const provider={
            async getMarketData(symbol,timeframe,limit,start,end){
              if(symbol!=='SHFE:rb'||timeframe!=='1')throw Error('Unexpected secondary data');
              return bars.filter(b=>(start==null||b.openTime>=start)&&(end==null||b.openTime<=end));
            },
            async getSymbolInfo(){return {...info};}
          };
          const emit=(stage,ms,extra={})=>profileLog('LW_BRT_STAGE '+JSON.stringify({mode:profileMode,bars:profileCount,stage,ms,...extra}));
          let start=Date.now();
          const indicator=new PineTSLib.Indicator(profileSource);
          if(profileMode==='visual-off'){
            for(const [name,value] of Object.entries({
              'Overlay Mode':'None','Show TP Markers':false,'Show TP Levels':false,
              'Show Entry Level':false,'Show Signals':false,'Trend Candles':false,
              'Dashboard':false,'Detailed TP Dashboard':false
            }))indicator.input[name]=value;
          }
          indicator.prepare({sourceMode:'nativePine'});
          emit('prepare',Date.now()-start);
          const engine=new PineTSLib.PineTS(provider,'SHFE:rb','1',bars.length);
          // Diagnostic-only budget, so slow stages remain observable.
          engine.setExecutionTimeout(60000);engine.setMaxLoops(500000);
          start=Date.now();
          const result=await engine.run(indicator,undefined,undefined,{sourceMode:'nativePine'});
          emit('execute',Date.now()-start);
          const frame={entries:Object.entries(result.plots).map(([id,payload])=>({id,payload})),
            metadata:{title:result.indicator.title,overlay:result.indicator.overlay===true,inputs:indicator.getInputsMeta()}};
          start=Date.now();
          const json=JSON.stringify(frame);
          emit('serialize',Date.now()-start,{chars:json.length,entries:frame.entries.length});
          const largest=frame.entries.map(e=>({id:e.id,title:e.payload.title,chars:JSON.stringify(e).length}))
            .sort((a,b)=>b.chars-a.chars).slice(0,5);
          profileLog('LW_BRT_LARGEST_ENTRIES '+JSON.stringify({mode:profileMode,bars:profileCount,largest}));
          const wire=new QihuiWireDelta();
          start=Date.now();
          const packet=wire.encode('profile',frame,null);
          const packetBytes=packet.entries.reduce((sum,e)=>sum+JSON.stringify(e).length,0);
          emit('wire-initial',Date.now()-start,{chars:packetBytes});
          start=Date.now();
          const stable=wire.encode('profile',frame,packet.token);
          const stableBytes=stable.entries.reduce((sum,e)=>sum+JSON.stringify(e).length,0);
          emit('wire-unchanged',Date.now()-start,{chars:stableBytes});
          // This is exact equality on the same immutable output, not a claim
          // that native mutable-state tail execution is safe.
          profileDone('LIGHTWEIGHT_BRT_STAGE_PROFILE_OK');
        })().catch(e=>profileFail(String(e)));
        """)
        let deadline=Date().addingTimeInterval(150)
        while !finished && Date()<deadline {RunLoop.current.run(until:Date().addingTimeInterval(0.01))}
        if !passed {exit(1)}
    }
}
