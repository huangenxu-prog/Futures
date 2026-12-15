'use strict';
// The only market-data source is the native authoritative candle stream.
// No gateway credentials, arbitrary URLs or trade commands cross this bridge.
const post=(type,extra={})=>window.webkit.messageHandlers.qihuiVela.postMessage({type,...extra});
let current=null,chart=null,subscribers=new Set(),studies=new Map(),sequence=0,history=new Map();
let generation=0,lastDrawingCommand=null;
let initialStudyOwner=null,chartMarket=null,barStore=null,marketFeed=null;
let marketListeners=[];
function onMarket(owner,event,callback){marketListeners.push(owner.on(event,callback))}
function detachMarket(){
  for(const unsubscribe of marketListeners)if(typeof unsubscribe==='function')unsubscribe();
  marketListeners=[];
}
let pineLoad=null;
const pineOwners=new WeakSet();
function loadPineAddon(){
  if(typeof VelaPinets!=='undefined')return Promise.resolve();
  if(!pineLoad){
    pineLoad=new Promise((resolve,reject)=>{
      const script=document.createElement('script');
      script.src='vela-pinets.global.min.js';
      script.onload=()=>resolve();
      script.onerror=()=>{script.remove();reject(new Error('PineTS 加载失败'))};
      document.head.appendChild(script);
    }).catch(error=>{pineLoad=null;throw error});
  }
  return pineLoad;
}
function ensurePine(owner){
  if(pineOwners.has(owner))return true;
  if(typeof VelaPinets==='undefined')return false;
  owner.registerEngine('pine',new VelaPinets.PineWorkerEngine());
  pineOwners.add(owner);return true;
}
const tf=x=>({D:'1D',W:'1W',M:'1M','1d':'1D','1w':'1W','1h':'60','2h':'120'}[x]||(/^\d+m$/.test(x)?String(x).slice(0,-1):String(x)));
function belongs(ticker,timeframe){return current && ticker===current.symbol && tf(timeframe)===tf(current.timeframe)}
function requestOlder(before,count){
  return new Promise((resolve,reject)=>{
    const id=++sequence;
    // The existing native HTTP history request has a 35-second timeout.
    const timer=setTimeout(()=>{history.delete(id);reject(new Error('历史查询超时'))},40000);
    history.set(id,{resolve,reject,timer});
    post('history',{id,before,count,symbol:current?.symbol,timeframe:current?.timeframe,sourceKey:current?.sourceKey??null});
  });
}
window.qihuiHistory=(id,rows,failed)=>{
  const item=history.get(id);if(!item)return;
  clearTimeout(item.timer);history.delete(id);
  if(failed)item.reject(new Error('历史行情暂不可用'));else item.resolve(rows);
};
function selectBars(rows,range){
  const selected=rows.filter(b=>(range.from==null||b.time>=range.from)&&(range.to==null||b.time<=range.to));
  return range.limit==null?selected:selected.slice(-Math.max(1,range.limit));
}
// The official Vela CachingDataFeed and EngineOrchestrator own range
// caching, backwards pagination and canonical-bar merging. The provider
// returns one source answer; it never grows a second OHLCV history window.
const provider={
  async getBars(ticker,timeframe,range={}){
    if(!belongs(ticker,timeframe))throw new Error('仅支持当前合约及当前周期行情');
    const epoch=generation;
    const live=current.bars,first=live[0]?.time;
    const selected=selectBars(live,range);
    if(first==null||!current.historyLimit)return selected;
    // Gateway limits a single source request, not chart history depth.
    const limit=range.limit??selected.length;
    if(!Number.isSafeInteger(limit)||limit<=0)return selected;
    const needsHead=(range.from!=null&&range.from<first)||
      (range.to!=null&&range.to<=first)||
      (range.to!=null&&selected.length<limit&&(range.from==null||range.from<first));
    if(!needsHead||selected.length>=limit)return selected;
    // Source API is exclusive in whole seconds; Vela's range.to is inclusive
    // in milliseconds. Request the missing part without inventing bars.
    const before=Math.min(first,range.to==null?first:(Math.floor(range.to/1000)+1)*1000);
    // [SDK原生] TqSdk 3.10.6 get_kline_serial 单序列10000；非图表总容量。
    // https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py
    const rows=await requestOlder(before,Math.min(10000,limit-selected.length));
    if(epoch!==generation||!belongs(ticker,timeframe))throw new Error('历史请求已失效：合约或周期已切换');
    if(!Array.isArray(rows)||rows.some((b,i)=>!Number.isFinite(b.time)||b.time>=before||(i>0&&rows[i-1].time>=b.time)))
      throw new Error('历史行情时间序列无效');
    // Historical and live segments are disjoint by the request boundary.
    // Re-read the current live tail after awaiting transport.
    if(range.to!=null&&range.to<first)return selectBars(rows,range);
    return selectBars([...rows,...current.bars],range);
  },
  async getSymbolInfo(ticker){
    if(ticker!==current.symbol)throw new Error('未知合约');
    const [prefix,...rest]=ticker.split('.');
    const tick=current.tick;
    const digits=tick>0?Math.min(6,Math.max(0,Array.from({length:7},(_,i)=>i).find(i=>Math.abs(tick*10**i-Math.round(tick*10**i))<1e-7)??6)):2;
    return {ticker,description:rest.join('.')||ticker,prefix,timezone:'Asia/Shanghai',currency:'CNY',type:'futures',
      ...(tick>0?{mintick:tick,pricescale:10**digits,minmove:Math.round(tick*10**digits)}:{}),
      ...(current.multiplier>0?{pointvalue:current.multiplier}:{})};
  },
  subscribe(ticker,timeframe,onBar){
    if(!belongs(ticker,timeframe))return ()=>{};
    subscribers.add(onBar);return ()=>subscribers.delete(onBar);
  }
};
// Visual-only detail theme: the host's exact surface also drives native canvas
// chrome, not just the surrounding HTML. Keep the pinned Vela renderer.
function mixSurface(hex, toward, amount){
  if(!/^#[0-9a-f]{6}$/i.test(hex))return hex;
  const channels=[1,3,5].map(i=>Math.round(parseInt(hex.slice(i,i+2),16)*(1-amount)+toward*amount));
  return '#'+channels.map(v=>v.toString(16).padStart(2,'0')).join('');
}
function detailTheme(p){
  if(!p.compactDetail)return p.dark?'dark':'light';
  const toward=p.dark?255:0;
  const wenhua=p.appearanceMode==='wenhua',light=p.appearanceMode==='light';
  return {background:p.background,textColor:wenhua?'#aaaaaa':light?'#7d7d7d':p.dark?'#aab4c3':'#526074',
    gridColor:wenhua?'#431616':light?'#d0d0d0':mixSurface(p.background,toward,p.dark?0.035:0.06),
    borderColor:mixSurface(p.background,toward,p.dark?0.025:0.045),
    upColor:p.up,downColor:p.down,fontFamily:'-apple-system, BlinkMacSystemFont, sans-serif'};
}
// Strip ONLY trailing fractional zeroes in price-axis labels. Do not round
// fractional exchange ticks or indicator values, and leave percent mode intact.
function detailPrice(value,ctx){
  const fallback=ctx.fallback();
  if(!current?.compactDetail||ctx.mode!=='price'||!['priceAxis','lastPrice','crosshair'].includes(ctx.surface))return fallback;
  return fallback.replace(/(\.\d*?[1-9])0+$|\.0+$/,'$1');
}
// Present the renderer's own crosshair OHLC, including older bars fetched
// into its history. The inspector is pure host chrome, never a chart series.
let detailPointerX=null;
const inspectorPrice=new Intl.NumberFormat('en-US',{useGrouping:false,maximumFractionDigits:6});
const inspectorDate=new Intl.DateTimeFormat('en-GB',{timeZone:'Asia/Shanghai',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'});
const inspectorDaily=new Intl.DateTimeFormat('en-GB',{timeZone:'UTC',month:'2-digit',day:'2-digit'});
function detailDate(ms,frame){
  const daily=['1D','1W','1M'].includes(tf(frame));
  const parts=Object.fromEntries((daily?inspectorDaily:inspectorDate).formatToParts(ms).map(x=>[x.type,x.value]));
  return parts.month+'/'+parts.day+(daily?'':' '+parts.hour+':'+parts.minute);
}
function hideDetailOHLC(){
  const panel=document.getElementById('qihui-ohlc');
  if(panel)panel.hidden=true;
}
function renderDetailOHLC(event){
  const panel=document.getElementById('qihui-ohlc');
  const bar=event?.ohlc;
  if(!panel)return;
  if(!current?.compactDetail||!event?.paneKind||!bar||!Number.isFinite(bar.time)||!['open','high','low','close'].every(k=>Number.isFinite(bar[k]))){
    panel.hidden=true;return;
  }
  panel.querySelector('time').textContent=detailDate(bar.time,current.timeframe);
  for(const key of ['open','high','low','close'])panel.querySelector('[data-value="'+key+'"]').textContent=inspectorPrice.format(bar[key]);
  const host=document.getElementById('chart'),bounds=host.getBoundingClientRect();
  const legend=host.querySelector('[data-vela-pane-at-top]');
  const legendBounds=legend?.getBoundingClientRect();
  const visibleLegend=legendBounds&&legendBounds.width>0&&legendBounds.height>0;
  const rightInset=visibleLegend?Math.max(72,Math.ceil(bounds.right-legendBounds.right)):72;
  const onLeft=Number.isFinite(detailPointerX)&&detailPointerX-bounds.left<bounds.width/2;
  panel.style.left=onLeft?'auto':'8px';
  panel.style.right=onLeft?rightInset+'px':'auto';
  panel.style.top=Math.max(28,visibleLegend?Math.ceil(legendBounds.bottom-bounds.top)+5:28)+'px';
  const extra=panel.querySelector('[data-indicators]');
  if(extra){
    extra.replaceChildren();
    const seen=new Set();
    for(const point of event.qihuiPlots??[]){
      if(!Number.isFinite(point.value))continue;
      const raw=point.title||point.indicatorTitle;
      if(!raw)continue;
      const label=['Center Line','Band Center','趋势基线'].includes(raw)?'趋势基线':raw;
      const key=point.indicatorTitle+'/'+label+'/'+point.value;
      if(seen.has(key))continue;seen.add(key);
      const name=document.createElement('span');name.className='key';name.textContent=label;
      const value=document.createElement('span');value.className='study-value';value.textContent=inspectorPrice.format(point.value);
      if(typeof point.color==='string')value.style.color=point.color;
      extra.append(name,value);
    }
  }
  panel.style.background=current.dark?'rgba(39,43,51,.85)':'rgba(255,255,255,.90)';
  panel.style.color=current.dark?'#e0e4ea':'#252b35';
  panel.style.setProperty('--ohlc-muted',current.dark?'#aab3c1':'#596575');
  panel.hidden=false;
}
function candleCosmetics(p){
  const upHollow=!!p.hollow,downHollow=p.downHollow??upHollow;
  return {bodyVisible:!(upHollow&&downHollow),bodyUpVisible:!upHollow,bodyDownVisible:!downHollow,
    borderVisible:upHollow||downHollow,borderUpColor:p.up,borderDownColor:p.down,wickUpColor:p.up,wickDownColor:p.down};
}
function settings(p){
  chart.setTheme(detailTheme(p));
  chart.renderer.set({upColor:p.up,downColor:p.down,timezone:'Asia/Shanghai',animLiveBar:0});
  // Directional body visibility is the pinned Vela source patch; retain opaque
  // direction colors for the real candle wicks, borders and last-price label.
  const cosmetics={candles:candleCosmetics(p)};
  if(p.compactDetail){
    const theme=detailTheme(p);
    Object.assign(cosmetics,{
      layout:{background:theme.background,textColor:theme.textColor,fontFamily:theme.fontFamily,fontSize:11},
      grid:{vertLines:{visible:false,color:theme.gridColor},horzLines:{visible:true,color:theme.gridColor}},
      // One last-price label only; all standard study value/name chips are off.
      priceScale:{borderColor:p.background,indicatorValueLabels:false,indicatorNameLabels:false,priceLabel:true,currentPriceLine:true},
      panes:{separatorColor:theme.borderColor}
    });
  }
  chart.renderer.applyConfig(cosmetics);
  document.body.className=p.compactDetail?'qihui-detail':'';
  if(p.compactDetail)chart.renderer.set('crosshairOverride',{qihuiSeriesPoints:true});
  if(p.hostAttribution)chart.renderer.set('attribution',false);
  document.body.style.background=p.background;
}
// Swift JSONEncoder does not promise object key order. Compare only the
// study's actual transport fields so identical studies survive every tick.
const studyKey=s=>JSON.stringify([s.id,s.title,s.source,s.placement,s.inputJSON??null,s.nativeType??null]);
// VelaStudy transports four required strings and two optional strings.
// Compare in list order without serializing either full list on every frame.
function sameStudyList(a,b){
  return a.length===b.length&&a.every((s,i)=>{
    const t=b[i];
    return s.id===t.id&&s.title===t.title&&s.source===t.source&&s.placement===t.placement&&
      (s.inputJSON??null)===(t.inputJSON??null)&&(s.nativeType??null)===(t.nativeType??null);
  });
}
function removeStaleStudies(list){
  const next=new Map(list.map(s=>[s.id,s]));
  for(const [id,old] of studies){
    const n=next.get(id);
    if(!n||studyKey(n)!==old.key){old.handle.remove();studies.delete(id)}
  }
}
function syncStudies(list){
  // The attached-study scale policy belongs to indicator changes, not a
  // complete renderer config re-application. Keep the viewport and handles.
  chart.renderer.set('scalePriceOnly',list.some(s=>s.placement==='attached'));
  removeStaleStudies(list);
  const owner=chart;
  const wantsPine=list.some(s=>!s.nativeType);
  const readyPine=!wantsPine||ensurePine(owner);
  if(!readyPine){
    void loadPineAddon().then(()=>{
      if(chart===owner&&current?.studies.some(s=>!s.nativeType)){
        syncStudies(current.studies);restorePaneWeights(owner,current.paneWeights);
      }
    }).catch(e=>{if(chart===owner)post('error',{message:String(e?.message||e)})});
  }
  for(const s of list){
    if(studies.has(s.id)||(!s.nativeType&&!readyPine))continue;
    try{
      const handle=s.nativeType
        ?chart.addNativeIndicator(s.nativeType,s.inputJSON?{inputs:JSON.parse(s.inputJSON)}:undefined)
        :chart.addIndicator(s.source,{id:s.id,title:s.title,overlay:s.placement!=='pane',
          ...(s.placement==='pane'?{pane:'new'}:{}),...(s.inputJSON?{inputs:JSON.parse(s.inputJSON)}:{})});
      studies.set(s.id,{key:studyKey(s),handle});
      handle.on('error',({error})=>post('error',{message:s.title+'：'+String(error?.message||error)}));
    }catch(e){post('error',{message:s.title+'：'+String(e)})}
  }
}
// Host policy only: ask the official Vela depth-only API for one more page
// when the user pans near the oldest loaded candles. No duplicate renderer,
// manual series splice, extra initial request or dependency change.
function drawingOwnsGesture(owner){
  return !!owner&&(!!owner.drawings.getTool()||!!owner.drawings.getMode?.()||
    (!!current?.immersiveNavigation&&!!current?.drawingPersistence&&owner.renderer.get('drawingsInteractive')===true));
}
function browseDrawings(owner){
  if(owner!==chart)return;
  const d=owner.drawings;
  if(d.getTool())d.setTool(null);
  d.setMode(null);
  // The official native renderer lets drawings remain visible but stops them
  // claiming the first touch of a pinch. No document mutation or rebuild.
  owner.renderer.set('drawingsInteractive',false);
}
function installImmersiveDrawingPolicy(owner){
  browseDrawings(owner);
  onMarket(owner,'drawing:created',()=>{
    // Let Vela finish the current pointer-up/placement transaction first.
    Promise.resolve().then(()=>{
      if(owner===chart&&current?.immersiveNavigation)browseDrawings(owner);
    });
  });
}
// Vela owns backfill, range caching, merging and exhaustion. Its pinned
// ordinary candle viewport does not request more depth on left-edge pans;
// this host hook supplies only the next desired depth, not a page size.
function installHistoryPaging(owner,initial){
  if(typeof owner.setMarket!=='function'||typeof owner.historyComplete!=='function')return;
  let loaded=initial.bars.length,oldest=initial.bars[0]?.time,
      busy=false,exhausted=false,lastFrom=owner.getVisibleRange()?.from;
  const epoch=generation;
  const active=()=>chart===owner&&generation===epoch;
  onMarket(owner,'history:complete',({barsLoaded,oldestTime,reason})=>{
    if(!active())return;
    if(Number.isFinite(barsLoaded))loaded=barsLoaded;
    if(Number.isFinite(oldestTime)&&oldestTime>0)oldest=oldestTime;
    exhausted=reason==='genesis';
    post('historyStatus',{symbol:initial.symbol,timeframe:initial.timeframe,barsLoaded,oldestTime,reason});
  });
  onMarket(owner,'viewport:changed',({from,to})=>{
    const previous=lastFrom;lastFrom=from;
    if(!active()||!current?.historyLimit||busy||exhausted||
       !Number.isFinite(from)||!Number.isFinite(to)||from>=to||
       !Number.isFinite(oldest)||!Number.isFinite(previous)||from>=previous||
       from>oldest||drawingOwnsGesture(owner))return;
    // [期汇策略·待审计] 倍增的是Vela总目标深度，不是单页大小。
    // 小Q 1.19.9 原始实现为viewWidth+=100：
    // https://github.com/rongkai878/shinny-futures-ios/blob/f43809c8779d39ad92a458cc90713f5d55f44b2b/shinnyfutures/Controller/KlineViewController.swift#L165-L173
    // 协议不同，不照搬+100；减少往返是设计理由，尚无实测最优依据。
    const target=Math.max(loaded,owner.market.bars??0)*2;
    if(!Number.isSafeInteger(target)||target<=0)return;
    busy=true;
    void (async()=>{
      try{
        await owner.setMarket({bars:target});
        await owner.historyComplete();
      }catch(e){
        if(active())post('error',{message:'历史行情：'+String(e?.message||e)});
      }finally{busy=false}
    })();
  });
}
function resetMarketInput(){
  hideDetailOHLC();detailPointerX=null;
}
function visibleRange(p){
  const first=p.bars[Math.max(0,p.bars.length-100)]?.time,last=p.bars.at(-1)?.time;
  return first<last?{from:first,to:last}:undefined;
}
async function build(p,restoreRange=null,restoreDrawings=null){
  resetMarketInput();
  detachMarket();
  subscribers.clear();studies.clear();
  // Establish the host geometry before Vela mounts, so hiding the time strip
  // does not cause a second resize or viewport jump after initial paint.
  document.body.className=p.compactDetail?'qihui-detail':'';
  barStore=new Vela.BarStore();
  marketFeed=new Vela.MultiProviderFeed(barStore);
  chart=new Vela.Vela('#chart',{symbol:'TQ:'+p.symbol,timeframe:p.timeframe,bars:p.bars.length,live:true,
    theme:detailTheme(p),formatters:{price:detailPrice},upColor:p.up,downColor:p.down,animations:{intro:false,liveBar:false,pan:true,scroll:true},
    visibleRange:restoreRange??visibleRange(p),
    // [官方·Vela 0.11.2] The existing indicator selection owns whether VOL
    // is requested; opt out of automatic creation via the public option.
    // https://github.com/LuxAlgo/Vela/blob/3f2e31d42d96a87a064eacecf33cca4c881669ad/src/core/options.ts#L175-L178
    volume:false,
    drawings:{toolbar:p.drawingToolbar!==false,clearOnSymbolChange:true}},
    {dataFeed:marketFeed});
  chart.renderer.onCrosshairMove(e=>{renderDetailOHLC(e);post('crosshair',{time:e.time??null})});
  // Native Vela click is a tap on touch devices; never install a gesture recognizer.
  chart.renderer.onClick(e=>{if(current?.linkedSelection)post('crosshair',{time:e.time??null})});
  chart.on('indicator:error',({error})=>post('error',{message:String(error?.message||error)}));
  chart.data.registerProvider('TQ',provider);
  await chart.ready();
  activateMarket(p,restoreDrawings);
}
function activateMarket(p,restoreDrawings){
  const {symbol,tick,multiplier,drawingToolbar,compactDetail}=p;
  chartMarket={symbol,tick,multiplier,drawingToolbar,compactDetail};
  if(p.viewportProbe)onMarket(chart,'viewport:changed',({from,to})=>{
    if(Number.isFinite(from)&&Number.isFinite(to)&&from<to)post('viewport',{from,to});
  });
  // Verify actual chart data was accepted, not merely that ready() resolved.
  if(typeof chart.getVisibleRange==='function'&&!chart.getVisibleRange())throw new Error('Vela 未收到有效K线');
  settings(p);
  // The first candle acknowledgement must not depend on study initialization.
  // Two animation frames give the browser a paint opportunity before studies.
  // Read current studies at execution, not the potentially obsolete initial list.
  const studyOwner=chart;
  initialStudyOwner=studyOwner;
  requestAnimationFrame(()=>requestAnimationFrame(()=>{
    if(chart!==studyOwner||initialStudyOwner!==studyOwner)return;
    initialStudyOwner=null;
    try{
      syncStudies(current.studies);
      restorePaneWeights(studyOwner,current.paneWeights);
    }catch(e){post('error',{message:'指标初始化：'+String(e?.message||e)})}
  }));
  // Native Vela owns separator hit-testing, dragging and height distribution.
  chart.renderer.set('paneResize',p.paneResizeEnabled!==false);
  if(p.immersiveNavigation){
    const owner=chart,symbol=p.symbol;
    let previous=orderedPanes(owner).map(p=>({...p}));
    onMarket(owner,'pane:changed',()=>{
      if(chart!==owner||current?.symbol!==symbol)return;
      const before=previous;
      const panes=orderedPanes(owner).map(p=>({...p}));
      previous=panes;
      const weights=panes.map(p=>p.heightWeight);
      // Persist official height changes only, not pane creation, collapse,
      // reordering or our own restoration. Never observe input contacts.
      if(restoringPaneWeights||current.paneResizeEnabled===false||
        panes.length!==before.length||panes.length<2||
        panes.some((p,i)=>p.id!==before[i].id||p.collapsed||p.maximized||
          before[i].collapsed||before[i].maximized)||
        weights.some(w=>!Number.isFinite(w)||w<=0)||
        weights.every((w,i)=>w===before[i].heightWeight))return;
      post('paneWeights',{symbol,weights});
    });
  }
  installHistoryPaging(chart,p);
  // Restore the official document before listening for user edits. Every
  // closure is bound to its chart and symbol, never the mutable global symbol.
  if(p.drawingPersistence){
    const owner=chart,symbol=p.symbol;
    if(restoreDrawings||p.drawingDocument){
      try{owner.drawings.fromJSON(restoreDrawings||JSON.parse(p.drawingDocument))}
      catch(e){post('error',{message:'画线恢复失败：'+String(e?.message||e)})}
    }
    const save=()=>{
      if(chart!==owner||current?.symbol!==symbol)return;
      try{post('drawings',{symbol,document:JSON.stringify(owner.drawings.toJSON())})}
      catch(e){post('error',{message:'画线保存失败：'+String(e?.message||e)})}
    };
    for(const event of ['drawing:created','drawing:edited','drawing:removed','drawing:history','drawing:replaced'])onMarket(owner,event,save);
    if(p.immersiveNavigation)installImmersiveDrawingPolicy(owner);
  }
  // XCTest's opt-in probe reports the actual initial renderer range even
  // when the initial viewport event preceded listener registration or
  // was coalesced by the renderer. This neither sets nor changes the range.
  if(p.viewportProbe){
    const range=chart.getVisibleRange();
    if(range&&Number.isFinite(range.from)&&Number.isFinite(range.to)&&range.from<range.to)
      post('viewport',{from:range.from,to:range.to,source:'initial'});
  }
}
function applyDrawingCommand(p){
  const cmd=p.drawingCommand;
  if(!chart||!p.drawingPersistence||!cmd||cmd.id===lastDrawingCommand)return;
  lastDrawingCommand=cmd.id;
  const d=chart.drawings;
  const immersive=!!p.immersiveNavigation;
  if(immersive){
    if(['cancel','undo','redo','clear'].includes(cmd.action))browseDrawings(chart);
    else {
      chart.renderer.set('drawingsInteractive',true);
      d.setStayMode?.(false);
    }
  }
  if(cmd.action==='edit'){d.setTool(null);d.setMode(null)}
  else if(cmd.action==='position'){
    // Native position quantities are underlying units, not futures lots.
    const defaults=d.toolDefaults(),prior=defaults.position||{};
    d.setToolDefaults({...defaults,position:{...prior,props:{...prior.props,showLossSize:false,showPrices:true}}});
    d.setTool('position'); // target above entry = long; below = short
  }else if(['hline','trendline','polyline','ray','vline','box','parallelchannel','datepricerange','fibretracement','text'].includes(cmd.action))d.setTool(cmd.action);
  else if(cmd.action==='cancel'){d.setTool(null);d.setMode(null)}
  else if(cmd.action==='eraser')d.setMode('eraser');
  else if(cmd.action==='undo')d.undo();
  else if(cmd.action==='redo')d.redo();
  else if(cmd.action==='clear')d.clear();
}
function apply(p){
  const old=current;
  const changed=!old||old.symbol!==p.symbol||old.timeframe!==p.timeframe||old.sourceKey!==p.sourceKey;
  const mounted=chartMarket;
  const sameSymbol=mounted?.symbol===p.symbol;
  const validMeta=v=>Number.isFinite(v)&&v>0;
  if(sameSymbol)p={...p,tick:validMeta(p.tick)?p.tick:mounted.tick,
    multiplier:validMeta(p.multiplier)?p.multiplier:mounted.multiplier};
  const metadataChanged=sameSymbol&&(p.tick!==mounted.tick||p.multiplier!==mounted.multiplier);
  if(changed||(!p.bars.length&&old?.bars.length))generation++;
  current=p;
  element.setAttribute?.('data-qihui-detail-gestures',p.detailGesturePaging===true?'true':'false');
  if(!p.bars.length)return;
  if(!chart)return build(p);
  // An authoritative older full frame is a source reset, not a rejected
  // tick. Only Vela's official market reload can replace the canonical series.
  const sourceReset=old?.bars.at(-1)?.time>p.bars.at(-1)?.time;
  if(changed||!old.bars.length||metadataChanged||sourceReset){
    const sameMountOptions=(mounted.drawingToolbar!==false)===(p.drawingToolbar!==false)&&
      !!mounted.compactDetail===!!p.compactDetail;
    const symbol='TQ:'+p.symbol;
    const facts=marketFeed.symbolInfo?.({symbol,timeframe:p.timeframe});
    // The official feed caches symbol metadata independently of BarStore.
    // A fresh feed is required when cached facts differ from the source.
    const verified=value=>validMeta(value)?value:undefined;
    const reusableFacts=!facts||
      (verified(facts.mintick)===verified(p.tick)&&verified(facts.pointvalue)===verified(p.multiplier));
    if(sameMountOptions&&!metadataChanged&&reusableFacts){
      resetMarketInput();
      detachMarket();
      generation++;
      initialStudyOwner=null;
      // Retain the chart, registry and store objects. The locked feed can
      // serve closed bars from a prior visit without refreshing corrections,
      // so invalidate cached bars before loading this authoritative window.
      if(typeof barStore.clear==='function')barStore.clear();
      const drawings=sameSymbol&&p.drawingPersistence?chart.drawings.toJSON():null;
      // Vela reruns mounted studies as soon as the new market is loaded.
      // Remove the studies excluded by the incoming settings before that pass.
      removeStaleStudies(p.studies);
      return chart.setMarket({symbol,timeframe:p.timeframe,
        bars:p.bars.length,visibleRange:visibleRange(p),force:true})
        .then(()=>activateMarket(p,drawings));
    }
    const range=metadataChanged&&!changed?chart.getVisibleRange():null;
    const drawings=sameSymbol&&p.drawingPersistence?chart.drawings.toJSON():null;
    detachMarket();
    chart.destroy();chart=null;chartMarket=null;
    return build(p,range,drawings);
  }
  // The upstream provider accepts individual bars. Translate a full wire
  // frame to those callbacks without classifying or filtering its contents.
  // Vela alone owns same/closed/new bar reconciliation.
  for(const bar of p.bars)for(const callback of subscribers)callback(bar);
  if((old.paneResizeEnabled!==false)!==(p.paneResizeEnabled!==false)){
    chart.renderer.set('paneResize',p.paneResizeEnabled!==false);
  }
  if(old.dark!==p.dark||old.hollow!==p.hollow||old.downHollow!==p.downHollow||old.up!==p.up||old.down!==p.down||old.background!==p.background||old.appearanceMode!==p.appearanceMode||old.compactDetail!==p.compactDetail)settings(p);
  if(initialStudyOwner!==chart&&!sameStudyList(old.studies,p.studies)){
    syncStudies(p.studies);restorePaneWeights(chart,p.paneWeights);
  }else if(initialStudyOwner!==chart&&JSON.stringify(old.paneWeights)!==JSON.stringify(p.paneWeights))restorePaneWeights(chart,p.paneWeights);
}
// Only the official ready()/setMarket() transition must finish before
// using its subscription. No application queue on an established market.
let marketTransition=null;
window.qihuiUpdate=async p=>{
  try{
    while(marketTransition)await marketTransition;
    const pending=apply(p);
    if(pending){
      marketTransition=pending;
      try{await pending}finally{marketTransition=null}
    }
    if(p.bars.length)applyDrawingCommand(p);
    return true;
  }catch(e){
    hideDetailOHLC();
    detachMarket();
    if(chart){chart.destroy();chart=null}
    chartMarket=null;current=null;subscribers.clear();studies.clear();
    post('error',{message:'Vela：'+String(e?.message||e)});throw e
  }
};
window.qihuiExternalCrosshair=time=>{
  if(chart&&current?.linkedSelection)chart.renderer.setExternalCrosshair(Number.isFinite(time)?time:null);
  return true;
};
window.qihuiUpdateTail=async(identity,bar)=>{
  while(marketTransition)await marketTransition;
  if(!chart||!current||identity[0]!==current.symbol||identity[1]!==current.timeframe||
     !bar||bar.time!==current.bars.at(-1)?.time)throw new Error('K线增量基准失效');
  current.bars[current.bars.length-1]=bar;
  for(const callback of subscribers)callback(bar);
  return true;
};

const element=document.getElementById('chart');
// Receive only a completed, opt-in intent from Vela's native input controller.
element.addEventListener('qihui:page',e=>{
  if(current?.detailGesturePaging===true&&(e.detail===1||e.detail===-1))
    post('contractPage',{symbol:current.symbol,timeframe:current.timeframe,direction:e.detail});
});
// Capture coordinates before Vela handles the same gesture. No interception.
for(const type of ['pointerdown','pointermove'])element.addEventListener(type,e=>{detailPointerX=e.clientX},{passive:true,capture:true});
for(const type of ['touchstart','touchmove'])element.addEventListener(type,e=>{if(e.touches.length===1)detailPointerX=e.touches[0].clientX},{passive:true,capture:true});
// Read-only pane persistence; no WebKit navigation or input arbitration.
let restoringPaneWeights=false;
function orderedPanes(owner){return owner?.panes?.supported?owner.panes.list().slice().sort((a,b)=>a.order-b.order):[]}
function restorePaneWeights(owner,weights,remaining=3){
  if(chart!==owner||!Array.isArray(weights)||weights.length<2||weights.some(x=>!Number.isFinite(x)||x<=0))return;
  const panes=orderedPanes(owner);
  if(panes.length===weights.length&&panes.every(p=>!p.collapsed&&!p.maximized)){
    restoringPaneWeights=true;
    try{panes.forEach((p,i)=>owner.panes.setHeightWeight(p.id,weights[i]))}
    finally{restoringPaneWeights=false}
  }else if(remaining>0)requestAnimationFrame(()=>restorePaneWeights(owner,weights,remaining-1));
}
window.addEventListener('unhandledrejection',e=>post('error',{message:String(e.reason)}));
