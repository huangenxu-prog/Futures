// Experimental browser-only adapter. Official PineTS and formula source are unchanged.
importScripts('./PineRuntime/offline-runtime.js','./PineRuntime/pinets.js','./PineRuntime/lightweight-session-runtime.js','./vela-objects.js','./projection.js','./model-delta.js');
let snapshot=null,chain=Promise.resolve(),sequence=0;
const baselines=new Map();
const keys=['openTime','closeTime','open','high','low','close','volume'];
function install(message){
  if(message.kind==='full'){
    qihuiLWInstall(message.market);
    snapshot=message.market;
    return;
  }
  if(!snapshot||snapshot.epoch!==message.epoch||snapshot.revision!==message.base||
     !Array.isArray(message.bars)||!message.bars.length)throw Error('MARKET_RESYNC_REQUIRED');
  const n=snapshot.bars.length;
  if(message.bars[0].openTime!==snapshot.bars[n-1].openTime)throw Error('MARKET_RESYNC_REQUIRED');
  // The caller supplies the authoritative replacement of the old last bar
  // followed by any appended bars. No invented values or history truncation.
  const next={...snapshot,revision:message.revision,bars:snapshot.bars.slice(0,-1).concat(message.bars)};
  if(next.bars.length>8964)throw Error('MARKET_RESYNC_REQUIRED');
  qihuiLWInstall(next);
  snapshot=next;
}
self.onmessage=({data:m})=>{
  // Exactly one ordered execution queue per chart. A failed job does not poison it.
  chain=chain.then(async()=>{
    const id=m.id;
    try{
      if(m.kind!=='full'&&m.kind!=='tail')throw Error('Unknown message');
      install(m);
      postMessage({kind:'installed',id,epoch:snapshot.epoch,revision:snapshot.revision});
      const started=performance.now();
      const jobs=[...m.studies].sort((a,b)=>Number(b.cacheable===true)-Number(a.cacheable===true));
      for(const study of jobs){
        const t=performance.now();
        try{
          // Production safety policy retained: only existing host-built-in
          // formulas use native tail reuse; arbitrary Pine gets exact replay.
          const raw=await qihuiLWEvaluate(study,true);
          const calculated=performance.now();
          const model=QihuiProject(raw,snapshot.bars);
          if(study.placement==='pane'&&!model.series.some(s=>!s.overlay)&&
              ['markers','labels','tables','drawings','fills'].some(k=>model[k].some(v=>!v.overlay))){
            // No price-bearing pane: do not manufacture a series or draw at
            // the main instrument's price. Expose the actual support boundary.
            model.unsupported.push('pane without series anchor');
          }
          // Compact, structured-clone visual output only. Never send the
          // original multi-megabyte frame through the browser main thread.
          const projected=performance.now();
          const key=JSON.stringify([snapshot.epoch,snapshot.symbol,snapshot.timeframe,snapshot.symbolInfo,study.id,study.source,study.inputJSON??null]);
          const prior=baselines.get(key);
          const base=prior&&m.modelAcks?.[study.id]===prior.token?prior:null;
          const packet=QihuiModelDelta.pack(base,model,String(++sequence));
          const encodeMs=performance.now()-projected;
          // Size estimate measured off the UI thread, only when test requested.
          const wireChars=m.measureModelWire?JSON.stringify(packet).length:undefined;
          postMessage({kind:'model',id,studyId:study.id,epoch:snapshot.epoch,revision:snapshot.revision,
            packet,wireChars,computeMs:calculated-t,projectMs:projected-calculated,encodeMs});
          baselines.delete(key);baselines.set(key,{token:packet.token,model});
          while(baselines.size>8)baselines.delete(baselines.keys().next().value);
        }catch(e){
          postMessage({kind:'studyError',id,studyId:study.id,epoch:snapshot.epoch,revision:snapshot.revision,error:String(e)});
        }
      }
      postMessage({kind:'done',id,epoch:snapshot.epoch,revision:snapshot.revision,ms:performance.now()-started,stats:qihuiLWStats()});
    }catch(e){postMessage({kind:'failed',id,error:String(e)});}
  }).catch(e=>postMessage({kind:'failed',id:m.id,error:String(e)}));
};
