// UTF-8 implementation for bare JSCore; replacement of unpaired surrogates
// matches WHATWG TextEncoder. No native callbacks or browser/network access.
if(typeof globalThis.TextEncoder==='undefined'){
  globalThis.TextEncoder=class {
    get encoding(){return 'utf-8';}
    encode(input=''){
      const out=[];
      for(const ch of String(input)){
        let n=ch.codePointAt(0);
        if(n>=0xd800&&n<=0xdfff)n=0xfffd;
        if(n<0x80)out.push(n);
        else if(n<0x800)out.push(0xc0|(n>>6),0x80|(n&63));
        else if(n<0x10000)out.push(0xe0|(n>>12),0x80|((n>>6)&63),0x80|(n&63));
        else out.push(0xf0|(n>>18),0x80|((n>>12)&63),0x80|((n>>6)&63),0x80|(n&63));
      }
      return Uint8Array.from(out);
    }
  };
}
// Host adapter for bare JavaScriptCore. This is a compatibility shim, not a complete sandbox.
// No network provider or native application objects are supplied.
if (typeof globalThis.AbortController === 'undefined') {
  class OfflineAbortSignal {
    constructor() { this.aborted=false; this.reason=undefined; this.listeners=new Map(); }
    addEventListener(type, listener, options) {
      if(type==='abort' && typeof listener==='function' && !this.listeners.has(listener))
        this.listeners.set(listener,!!(options&&options.once));
    }
    removeEventListener(type, listener) { if(type==='abort')this.listeners.delete(listener); }
    throwIfAborted() { if(this.aborted)throw this.reason; }
  }
  globalThis.AbortController=class {
    constructor(){this.signal=new OfflineAbortSignal();}
    abort(reason){
      const s=this.signal;
      if(s.aborted)return;
      s.aborted=true;s.reason=reason===undefined?new Error('Aborted'):reason;
      for(const [fn,once] of [...s.listeners]){
        if(!s.listeners.has(fn))continue;
        if(once)s.listeners.delete(fn);
        fn.call(s,{type:'abort',target:s});
      }
    }
  };
}
if(typeof globalThis.console==='undefined')globalThis.console={log(){},warn(){},error(){},debug(){},info(){}};
// Each worker owns a single chart session. Keep the verified Indicator instance
// across history corrections so PineTS can reuse its compiled program.
let pineSession;
let compiledIndicator;
let compiledKey;
const barFields = ['openTime','closeTime','open','high','low','close','volume'];
globalThis.qihuiRunPine = async function(request) {
  if(!request || typeof request.source!=='string' || request.source.length>65536 ||
     !/^\s*(?:(?:\/\/[^\r\n]*)(?:\r?\n|\r)\s*)*\/\/@version\s*=\s*[56]\b/.test(request.source)) throw new Error('Versioned Pine v5/v6 source required');
  const bars=request.bars;
  if(!Array.isArray(bars)||!bars.length||bars.length>8964)throw new Error('Invalid bar count');
  let previous=-Infinity;
  for(const b of bars){
    if(!b||!['open','high','low','close','volume','openTime','closeTime'].every(k=>Number.isFinite(b[k]))||
       b.openTime<=previous||b.closeTime<b.openTime||b.high<Math.max(b.open,b.close,b.low)||b.low>Math.min(b.open,b.close)||b.volume<0)
      throw new Error('Invalid OHLCV or time ordering');
    previous=b.openTime;
  }
  if(typeof request.symbol!=='string'||!request.symbol||typeof request.timeframe!=='string'||!request.timeframe)
    throw new Error('Symbol and timeframe required');
  const metadata = request.symbolInfo;
  if (metadata && (!Number.isFinite(metadata.mintick) || metadata.mintick <= 0 ||
      typeof metadata.timezone !== 'string' || !metadata.timezone)) throw new Error('Invalid symbol metadata');
  if (request.inputJSON) request.inputs = JSON.parse(request.inputJSON);
  const inputKey = JSON.stringify([request.source, request.inputs || {}]);
  const sessionKey = JSON.stringify([inputKey,request.symbol,request.timeframe,metadata]);
  try {
    if (compiledKey !== inputKey) {
      const indicator = new PineTSLib.Indicator(request.source);
      for (const [key, value] of Object.entries(request.inputs || {})) indicator.input[key] = value;
      compiledIndicator = indicator;
      compiledKey = inputKey;
    }
    const previous = pineSession;
    if (previous && previous.key === sessionKey && previous.bars.length > 1 && previous.updates < 32 &&
        bars.length >= previous.bars.length &&
        bars[previous.bars.length-1].openTime === previous.bars.at(-1).openTime &&
        previous.bars.every((bar, i) => i === previous.bars.length-1 ||
          barFields.every(k => bar[k] === bars[i][k]))) {
      // updateTail rolls back script state and drawing objects, but 0.14.0
      // appends ordinary plot samples when it re-executes the old last bar.
      const from = previous.bars.at(-1).openTime;
      for (const [id,plot] of Object.entries(previous.ctx.plots)) {
        if (id.startsWith('__') && id.endsWith('__')) continue;
        while (plot.data.length && plot.data.at(-1).time >= from) plot.data.pop();
      }
      previous.updates++;
      previous.bars = bars;
      previous.engine.setExecutionTimeout(5000);
      if (!await previous.engine.updateTail(previous.ctx)) throw new Error('PineTS rejected the tail update');
      return previous.ctx.plots;
    }
    const session = {key:sessionKey,bars,updates:0};
    const provider = {
      async getMarketData(symbol,timeframe,limit,start,end) {
        if (symbol !== request.symbol || timeframe !== request.timeframe)
          throw new Error('该合约或周期缺少真实行情');
        return session.bars.filter(b => (start == null || b.openTime >= start) &&
          (end == null || b.openTime <= end));
      }
    };
    if (metadata) provider.getSymbolInfo = async () => ({...metadata,tickerid:request.symbol});
    const engine = new PineTSLib.PineTS(provider,request.symbol,request.timeframe,bars.length);
    engine.setExecutionTimeout(5000);
    engine.setMaxLoops(500000);
    const ctx = await engine.run(compiledIndicator,undefined,undefined,{sourceMode:'nativePine'});
    if (!ctx || !ctx.plots) throw new Error('Missing plots');
    pineSession = Object.assign(session,{engine,ctx});
    return ctx.plots;
  } catch (error) {
    pineSession = undefined;
    throw error;
  }
};

globalThis.qihuiPineMetadata = function() {
  const declaration = pineSession.ctx.indicator;
  return {title:declaration.title, overlay:declaration.overlay === true,
          inputs:compiledIndicator.getInputsMeta()};
};
