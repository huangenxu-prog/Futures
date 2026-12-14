// Qihui-owned Lightweight adapter; official pinets.js remains byte-for-byte pinned.
// Single JSContext, one immutable market snapshot per batch, independent Pine state.
(() => {
  let market, identity, wire;
  const sessions = new Map();
  const failures = new Map();
  const stats = {installs:0, compiled:0, full:0, tail:0, hits:0, fallback:0, deferred:0, exactReplay:0};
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
    if (identity!==key) { sessions.clear(); failures.clear(); if(wire)wire.reset(); identity=key; }
    if (market && market.revision===next.revision && !sameBars(market.bars,next.bars)) { sessions.clear(); failures.clear(); if(wire)wire.reset(); }
    market=next; stats.installs++;
  };
  // PineTS 0.14.0 updateTail is safe here only for host plots and a
  // deliberately narrow subset of equivalent scalar Pine plots. No user
  // functions, mutable state, drawings, clock expressions or implicit inputs.
  function scalarPlots(study){
    if(study.inputJSON&&study.inputJSON!=='{}')return false;
    const lines=study.source.split(/\r?\n/).map(l=>l.trim()).filter(l=>l&&!l.startsWith('//'));
    return lines.length>1&&/^indicator\(\s*"[^"]*"\s*(?:,\s*overlay\s*=\s*(?:true|false)\s*)?\)$/.test(lines[0])&&
      lines.slice(1).every(l=>/^plot\(\s*ta\.(?:ema|sma|roc)\(\s*close\s*,\s*\d+\s*\)\s*(?:,\s*(?:title\s*=\s*"[^"]*"|color\s*=\s*(?:color\.\w+|#[\da-fA-F]+))\s*)*\)$/.test(l));
  }
  // A custom snapshot may be reused across duplicated transport revisions.
  // Clock/remote reads and live execution state cannot be keyed by OHLCV.
  function reusable(study){
    return !/\b(?:timenow|varip|request|import|strategy|chart|last_bar_time|random)\b|\bbarstate\s*\.\s*(?!isconfirmed\b|islast\b|isfirst\b)/.test(study.source);
  }
  function priceOnly(study){
    // Unknown TA functions can read volume implicitly (e.g. VWAP).
    return !/\b(?:volume|volumetype|import|request|strategy|footprint)\b/i.test(study.source+' '+(study.inputJSON||''))&&
      !/\bta\s*\.\s*(?!(?:atr|ema|change|sma|roc|rsi|stdev|highest|lowest)\b)/.test(study.source);
  }
  function unchanged(s,bars){
    const n=bars.length;
    if(!s.reusable||n!==s.bars.length||s.confirmed!==(bars[n-1].closeTime<=Date.now()))return false;
    if(sameBars(s.bars,bars))return true;
    // Only the forming bar may differ and only in an unused volume field.
    return s.priceOnly&&s.bars.every((b,i)=>i<n-1?equalBar(b,bars[i]):
      fields.every(k=>k==='volume'||b[k]===bars[i][k]));
  }
  function eligible(s,bars) {
    const old=s.bars,n=old.length;
    return n>1 && s.updates<32 && bars.length>=n &&
      old[n-1].openTime===bars[n-1].openTime &&
      old.every((b,i)=>i===n-1 || equalBar(b,bars[i]));
  }
  function isDeadline(error) {return /execution deadline exceeded|execution timed out|execution timeout/i.test(String(error));}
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
  function frame(s) {
    const declaration=s.ctx.indicator;
    return {entries:Object.entries(s.ctx.plots).map(([id,payload])=>({id,payload})),
      metadata:{title:declaration.title,overlay:declaration.overlay===true,inputs:s.indicator.getInputsMeta()}};
  }
  globalThis.qihuiLWEvaluate = async function(study,raw=false,diagnosticTail=false) {
    if (!market || !study || typeof study.source!=='string' || study.source.length>65536 ||
        !/^\s*(?:(?:\/\/[^\r\n]*)(?:\r?\n|\r)\s*)*\/\/@version\s*=\s*[56]\b/.test(study.source)) throw Error('Versioned Pine v5/v6 source required');
    const snapshot=market;
    const inputs=study.inputJSON ? JSON.parse(study.inputJSON) : {};
    study={...study,inputs};
    const key=JSON.stringify([study.id,study.source,inputs]);
    // Parameter/source changes invalidate only the corresponding study.
    for(const [k,v] of sessions) if(v.id===study.id && k!==key)sessions.delete(k);
    for(const [k,v] of failures) if(v.id===study.id && k!==key)failures.delete(k);
    // A changed historical baseline must not inherit a previous window's
    // deadline deferral. Keep the existing 5s execution budget unchanged.
    let previousFailure=failures.get(key);
    if(previousFailure&&(previousFailure.first!==snapshot.bars[0].openTime||previousFailure.size!==snapshot.bars.length)){
      failures.delete(key);previousFailure=null;
    }
    if(previousFailure && Date.now()<previousFailure.retryAt) {
      stats.deferred++;
      throw Error('Pine execution deadline exceeded; retry temporarily deferred');
    }
    let s=sessions.get(key);
    try {
      const confirmed=snapshot.bars.at(-1).closeTime<=Date.now();
      if(s && !diagnosticTail && unchanged(s,snapshot.bars)) {
        sessions.delete(key);sessions.set(key,s);stats.hits++;
        return raw ? frame(s) : (s.result ?? JSON.stringify(frame(s)));
      }
      let indicator=s?.indicator;
      // The 0.14.0 native snapshot retains references to mutable Pine
      // arrays. Independent full-history parity found incorrect TP markers
      // and reproduced the fault with a minimal persistent-array formula.
      // Host-generated built-ins and verified scalar plots use the fast
      // path. Arbitrary custom Pine must use an exact full replay. The
      // diagnostic flag is never passed by qihuiLWStream / Swift.
      const tailAllowed=study.cacheable===true || diagnosticTail===true || (s?.scalar??scalarPlots(study));
      if(s && !tailAllowed)stats.exactReplay++;
      if(s && tailAllowed && eligible(s,snapshot.bars)) {
        try {
          rollback(s);s.bars=snapshot.bars;
          s.engine.setExecutionTimeout(5000);
          if(!await s.engine.updateTail(s.ctx))throw Error('PineTS rejected tail');
          s.updates++;stats.tail++;
        } catch(error) {
          // Discard all mutated state from this study before fallback.
          sessions.delete(key);s=null;indicator=null;stats.fallback++;
          // A timed-out tail must not immediately burn a second full budget.
          // The next permitted attempt rebuilds exactly the same script.
          if(isDeadline(error))throw error;
        }
      } else {s=null;}
      if(!s)s=await full(study,snapshot,indicator || compiled(study));
      const output=frame(s);
      const result=raw ? output : JSON.stringify(output);
      s.id=study.id;s.revision=snapshot.revision;
      s.confirmed=confirmed;
      s.scalar=scalarPlots(study);
      s.reusable=study.cacheable===true||reusable(study);
      s.priceOnly=priceOnly(study);
      // Dynamic custom Pine does not use result caching. Avoid retaining a
      // second large serialized BRT frame in addition to its execution state.
      s.result=study.cacheable && !raw ? result : undefined;
      failures.delete(key);
      sessions.delete(key);sessions.set(key,s);
      while(sessions.size>limit)sessions.delete(sessions.keys().next().value);
      return result;
    } catch(error) {
      sessions.delete(key);
      if(isDeadline(error)) {
        const attempts=Math.min(3,(previousFailure?.attempts ?? 0)+1);
        // Bounded 5/10/20s backoff for the same configuration. New epoch
        // or changed parameters clears this failure state; no fake output.
        failures.delete(key);
        failures.set(key,{id:study.id,first:snapshot.bars[0].openTime,size:snapshot.bars.length,attempts,retryAt:Date.now()+5000*2**(attempts-1)});
        while(failures.size>limit)failures.delete(failures.keys().next().value);
      } else {failures.delete(key);}
      throw error;
    }
  };
  // Send one header and independent entry JSON strings. Do not serialize
  // the entire raw Pine frame on the Swift Worker path. The receiver only
  // acknowledges a token after reconstructing and validating all entries.
  globalThis.qihuiLWStream=async function(study,ack,onEntry) {
    if(!wire)wire=new QihuiWireDelta();
    const result=await qihuiLWEvaluate(study,true);
    const key=JSON.stringify([identity,study.id,study.source,study.inputJSON??null]);
    const packet=wire.encode(key,result,ack);
    for(const entry of packet.entries)onEntry(JSON.stringify(entry));
    return JSON.stringify({base:packet.base,token:packet.token,metadata:packet.metadata,count:packet.entries.length});
  };
  globalThis.qihuiLWStats=()=>({...stats,sessions:sessions.size,failedSessions:failures.size});
})();
