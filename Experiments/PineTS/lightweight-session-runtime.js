// Qihui-owned Lightweight adapter; official pinets.js remains byte-for-byte pinned.
// Single JSContext, one immutable market snapshot per batch, independent Pine state.
(() => {
  let market, identity;
  const sessions = new Map();
  const stats = {installs:0, compiled:0, full:0, tail:0, hits:0, fallback:0};
  const fields = ['openTime','closeTime','open','high','low','close','volume'];
  const equalBar = (a,b) => fields.every(k => a[k] === b[k]);
  const sameBars = (a,b) => a.length === b.length && a.every((v,i)=>equalBar(v,b[i]));
  const limit = 8; // cache capacity only, not a limit on enabled studies
  globalThis.qihuiLWInstall = function(next) {
    if (!next || !next.epoch || typeof next.revision !== 'string' ||
        !next.symbol || !next.timeframe || !Array.isArray(next.bars) ||
        !next.bars.length || next.bars.length > 8964) throw Error('Invalid market snapshot');
    let previous = -Infinity;
    for (const b of next.bars) {
      if (!fields.every(k=>Number.isFinite(b[k])) || b.openTime<=previous ||
          b.closeTime<b.openTime || b.high<Math.max(b.open,b.close,b.low) ||
          b.low>Math.min(b.open,b.close) || b.volume<0) throw Error('Invalid OHLCV or order');
      previous=b.openTime;
    }
    const metadata=next.symbolInfo;
    if (!metadata || !Number.isFinite(metadata.mintick) || metadata.mintick<=0 ||
        typeof metadata.timezone!=='string' || !metadata.timezone) throw Error('Invalid symbol metadata');
    const key=JSON.stringify([next.epoch,next.symbol,next.timeframe,metadata]);
    if (identity!==key) { sessions.clear(); identity=key; }
    if (market && market.revision===next.revision && !sameBars(market.bars,next.bars)) sessions.clear();
    market=next; stats.installs++;
  };
  function eligible(s,bars) {
    const old=s.bars,n=old.length;
    return n>1 && s.updates<32 && bars.length>=n &&
      old[n-1].openTime===bars[n-1].openTime &&
      old.every((b,i)=>i===n-1 || equalBar(b,bars[i]));
  }
  function rollback(s) {
    const from=s.bars.at(-1).openTime;
    for (const [id,plot] of Object.entries(s.ctx.plots)) {
      if (id.startsWith('__') && id.endsWith('__')) continue;
      while (plot.data.length && plot.data.at(-1).time>=from) plot.data.pop();
    }
  }
  function compiled(study) {
    const indicator=new PineTSLib.Indicator(study.source);
    for (const [k,v] of Object.entries(study.inputs || {})) indicator.input[k]=v;
    stats.compiled++;
    return indicator;
  }
  async function full(study,snapshot,indicator) {
    // Provider closes over this particular study's mutable state, not global market.
    const s={indicator,bars:snapshot.bars,updates:0};
    const {symbol,timeframe,symbolInfo}=snapshot;
    const provider={
      async getMarketData(sym,tf,limit,start,end) {
        if(sym!==symbol || tf!==timeframe) throw Error('该合约或周期缺少真实行情');
        return s.bars.filter(b=>(start==null||b.openTime>=start)&&(end==null||b.openTime<=end));
      },
      async getSymbolInfo(){return {...symbolInfo,tickerid:symbol};}
    };
    s.engine=new PineTSLib.PineTS(provider,symbol,timeframe,s.bars.length);
    s.engine.setExecutionTimeout(5000);s.engine.setMaxLoops(500000);
    s.ctx=await s.engine.run(indicator,undefined,undefined,{sourceMode:'nativePine'});
    if(!s.ctx || !s.ctx.plots)throw Error('Missing plots');
    stats.full++;
    return s;
  }
  globalThis.qihuiLWEvaluate = async function(study) {
    if (!market || !study || typeof study.source!=='string' || study.source.length>65536 ||
        !/^\s*(?:(?:\/\/[^\r\n]*)(?:\r?\n|\r)\s*)*\/\/@version\s*=\s*[56]\b/.test(study.source)) throw Error('Versioned Pine v5/v6 source required');
    const snapshot=market;
    const inputs=study.inputJSON ? JSON.parse(study.inputJSON) : {};
    study={...study,inputs};
    const key=JSON.stringify([study.id,study.source,inputs]);
    // Parameter/source changes invalidate only the corresponding study.
    for(const [k,v] of sessions) if(v.id===study.id && k!==key)sessions.delete(k);
    let s=sessions.get(key);
    try {
      if(s && study.cacheable && s.revision===snapshot.revision && sameBars(s.bars,snapshot.bars)) {
        sessions.delete(key);sessions.set(key,s);stats.hits++;
        return s.result;
      }
      let indicator=s?.indicator;
      if(s && eligible(s,snapshot.bars)) {
        try {
          rollback(s);s.bars=snapshot.bars;
          s.engine.setExecutionTimeout(5000);
          if(!await s.engine.updateTail(s.ctx))throw Error('PineTS rejected tail');
          s.updates++;stats.tail++;
        } catch(error) {
          // Discard all mutated state from this study before fallback.
          sessions.delete(key);s=null;indicator=null;stats.fallback++;
        }
      } else {s=null;}
      if(!s)s=await full(study,snapshot,indicator || compiled(study));
      const declaration=s.ctx.indicator;
      const result=JSON.stringify({entries:Object.entries(s.ctx.plots).map(([id,payload])=>({id,payload})),
        metadata:{title:declaration.title,overlay:declaration.overlay===true,inputs:s.indicator.getInputsMeta()}});
      s.id=study.id;s.revision=snapshot.revision;s.result=result;
      sessions.delete(key);sessions.set(key,s);
      while(sessions.size>limit)sessions.delete(sessions.keys().next().value);
      return result;
    } catch(error) {sessions.delete(key);throw error;}
  };
  globalThis.qihuiLWStats=()=>({...stats,sessions:sessions.size});
})();
