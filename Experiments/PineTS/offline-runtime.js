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
  // Array-backed local provider: supply only verified metadata, without enabling remote requests.
  const input=bars.slice();
  if(request.symbolInfo!==undefined){
    const m=request.symbolInfo;
    if(!m||!Number.isFinite(m.mintick)||m.mintick<=0||typeof m.timezone!=='string'||!m.timezone)
      throw new Error('Invalid symbol metadata');
    Object.defineProperty(input,'getSymbolInfo',{value:async()=>({...m,tickerid:request.symbol})});
  }
  const pine=new PineTSLib.PineTS(input,request.symbol,request.timeframe);
  pine.setExecutionTimeout(5000);
  pine.setMaxLoops(500000);
  const ctx=await pine.run(request.source,undefined,undefined,{sourceMode:'nativePine'});
  if(!ctx||!ctx.plots)throw new Error('Missing plots');
  return ctx.plots;
};
