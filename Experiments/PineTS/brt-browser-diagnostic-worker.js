// Standalone diagnostic only. Not imported by the application or its worker.
// 60s is a measurement ceiling, never a production timeout change.
importScripts('./PineRuntime/offline-runtime.js','./PineRuntime/pinets.js','./projection.js');
self.onmessage=async({data:{source,count,timeout}})=>{
  try{
    const bars=Array.from({length:count},(_,i)=>{
      const open=100+Math.sin(i/3),openTime=1700000000000+i*60000;
      return {open,high:open+2,low:open-2,close:open,volume:i,openTime,closeTime:openTime+60000};
    });
    const info={mintick:1,minmove:1,pricescale:1,pointvalue:10,mincontract:null,timezone:'Asia/Shanghai',type:'futures',currency:'CNY',prefix:'SHFE',ticker:'rb',tickerid:'SHFE:rb',description:'rb'};
    const provider={async getMarketData(sym,tf,limit,start,end){
      if(sym!=='SHFE:rb'||tf!=='1')throw Error('Unexpected secondary data');
      return bars.filter(b=>(start==null||b.openTime>=start)&&(end==null||b.openTime<=end));
    },async getSymbolInfo(){return {...info};}};
    const start=performance.now(),indicator=new PineTSLib.Indicator(source);
    indicator.prepare({sourceMode:'nativePine'});
    const prepared=performance.now();
    const engine=new PineTSLib.PineTS(provider,'SHFE:rb','1',count);
    engine.setExecutionTimeout(timeout);engine.setMaxLoops(500000);
    const result=await engine.run(indicator,undefined,undefined,{sourceMode:'nativePine'});
    const calculated=performance.now();
    const frame={entries:Object.entries(result.plots).map(([id,payload])=>({id,payload})),metadata:{title:result.indicator.title,overlay:result.indicator.overlay===true}};
    const model=QihuiProject(frame,bars),projected=performance.now();
    // Record shapes rather than megabytes of raw plots. These schemas identify
    // missing presentation adapters without guessing how Pine encodes objects.
    const schema=frame.entries.map(({id,payload:p})=>{
      const d=p.data||[],sample=d.find(x=>x.value!==null&&x.value!==undefined&&!(typeof x.value==='number'&&!Number.isFinite(x.value)));
      const live=id.startsWith('__')&&Array.isArray(d.at(-1)?.value)?d.at(-1).value.filter(o=>o?._deleted!==true):[];
      return {id,title:p.title,style:p.options?.style,options:p.options,points:d.length,
        sample:sample?{time:sample.time,value:id.startsWith('__')?undefined:sample.value,options:sample.options}:null,
        liveCount:live.length,liveSample:live[0]};
    });
    const bytes=o=>new TextEncoder().encode(JSON.stringify(o)).byteLength;
    postMessage({kind:'ok',count,timeout,prepareMs:prepared-start,computeMs:calculated-prepared,projectMs:projected-calculated,
      rawBytes:bytes(frame),projectedBytes:bytes(model),unsupported:model.unsupported,
      series:model.series.map(s=>({id:s.id,points:s.data.length})),fills:model.fills.map(f=>({id:f.id,samples:f.samples.length})),
      markers:model.markers.length,paints:model.paints.length,schema});
  }catch(e){postMessage({kind:'error',count,timeout,error:String(e)});}
};
