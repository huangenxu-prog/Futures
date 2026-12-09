'use strict';
// The only market-data source is the native authoritative candle stream.
// No gateway credentials, arbitrary URLs or trade commands cross this bridge.
const post=(type,extra={})=>window.webkit.messageHandlers.qihuiVela.postMessage({type,...extra});
let current=null,chart=null,subscribers=new Set(),studies=new Map(),sequence=0,history=new Map();
let generation=0,olderFlight=null,lastDrawingCommand=null,drawingEditOwner=null;
let initialStudyOwner=null;
let openInterestByTime=new Map();
const oiRefresh=new Set();
function updateInterest(rows){
  const value=b=>Number.isFinite(b.closeInterest)&&b.closeInterest>=0?b.closeInterest:null;
  // Preserve identity for identical interest snapshots, including quote-only updates.
  // A changed timestamp or historical correction still invalidates the full OPI series.
  if(openInterestByTime.size===rows.length&&rows.every(b=>openInterestByTime.has(b.time)&&openInterestByTime.get(b.time)===value(b)))return;
  openInterestByTime=new Map(rows.map(b=>[b.time,value(b)]));
}
// OPI is an unmodified market field, not a numerical approximation or a
// second renderer. Use Vela's documented native indicator registration;
// the core owns the pane, legend, axis, updates and all painting.
Vela.registerNativeIndicator({
  type:'qihui.opi',title:'OPI',shortTitle:'OPI',paneHint:'new',overlay:false,
  inputsSchema:()=>[],defaultInputs:()=>({}),create:()=>{
    let ctx=null,lastEmittedInterest=null;
    const compute=()=>{
      if(!ctx)return;
      ctx.emit({series:[{
        id:Vela.stableSeriesId({instanceId:ctx.id,kind:'line',title:'OPI',ordinal:0}),
        title:'OPI',paneId:'',kind:'line',
        points:ctx.bars().map(b=>({time:b.time,value:openInterestByTime.get(b.time)??null})),
        style:{color:'#F18B31',width:1.5,lineStyle:'solid'}
      }]});
      lastEmittedInterest=openInterestByTime;
    };
    // Live onBars is synchronous in the pinned Vela. Keep the existing
    // fallback for interest-only/closed-bar corrections; skip it when the
    // native callback already emitted this snapshot. No new data cache.
    const refresh=()=>{if(lastEmittedInterest!==openInterestByTime)compute()};
    return {start:c=>{ctx=c;oiRefresh.add(refresh);compute()},onBars:compute,
      onViewport(){},setInputs:compute,suspend:()=>oiRefresh.delete(refresh),
      resume:()=>{oiRefresh.add(refresh);compute()},stop:()=>{oiRefresh.delete(refresh);ctx=null;lastEmittedInterest=null}};
  }
});
const tf=x=>({D:'1D',W:'1W',M:'1M','1d':'1D','1w':'1W','1h':'60','2h':'120'}[x]||(/^\d+m$/.test(x)?String(x).slice(0,-1):String(x)));
const allowedTimeframes=new Set(['1','3','5','10','15','30','60','120','1D','1W','1M']);
// Vela's stock calendar pivot is UTC-based. The small adapter below uses
// only authoritative SDK bar opens and completed prior OHLC. It registers
// through Vela's documented native indicator/data ports, not a new renderer
// or market connection. In particular, Friday evening -> Monday is one
// daily bar if that is what the SDK actually supplies.
const pivotColors={pivotColor:'#FDD835',resistanceColor:'#FF5B5B',supportColor:'#23C6C8'};
Vela.registerNativeIndicator({
  type:'qihui.pivot',title:'Pivot Points',shortTitle:'Pivots',paneHint:'price',overlay:true,
  inputsSchema:()=>Object.entries(pivotColors).map(([key,defval])=>({key,title:key,type:'color',defval})),
  defaultInputs:()=>({...pivotColors}),
  create:()=>{
    let ctx=null,inputs={},daily=[],active=false,epoch=0,pending=false,requestedFirst=Infinity,off=null,liveRow=null;
    const intraday=()=>!['1D','1W','1M'].includes(tf(ctx.timeframe));
    const acceptRows=rows=>{
      const all=new Map(daily.map(b=>[b.time,b]));
      for(const b of rows){
        if(['time','open','high','low','close'].every(k=>Number.isFinite(b[k]))&&b.high>=b.low)all.set(b.time,b);
      }
      if(liveRow)all.set(liveRow.time,liveRow);
      daily=[...all.values()].sort((a,b)=>a.time-b.time).slice(-1200);
    };
    const compute=()=>{
      if(!ctx||!active)return;
      const bars=ctx.bars(),minute=intraday(),source=minute?daily:bars;
      const names=['P','R1','R2','R3','S1','S2','S3'];
      const points=names.map(()=>[]);
      let j=-1;
      for(let i=0;i<bars.length;i++){
        const b=bars[i];
        if(minute){while(j+1<source.length&&source[j+1].time<=b.time)j++}
        else j=i;
        const prior=j>0?source[j-1]:null;
        let values=Array(7).fill(null);
        if(prior){
          const {high:h,low:l,close:c}=prior,p=(h+l+c)/3;
          values=[p,2*p-l,p+h-l,h+2*(p-l),2*p-h,p-h+l,l-2*(h-p)];
        }
        for(let k=0;k<names.length;k++)points[k].push({time:b.time,value:Number.isFinite(values[k])?values[k]:null});
      }
      ctx.emit({series:names.map((title,k)=>({
        id:Vela.stableSeriesId({instanceId:ctx.id,kind:'step',title,ordinal:k}),title,paneId:'',kind:'step',
        points:points[k],style:{color:inputs[k===0?'pivotColor':k<4?'resistanceColor':'supportColor']||pivotColors[k===0?'pivotColor':k<4?'resistanceColor':'supportColor'],width:k===0?2:1,lineStyle:'solid'}
      }))});
    };
    const fetchDays=async()=>{
      if(!active||!ctx||!intraday()||pending)return;
      const bars=ctx.bars(),first=bars[0]?.time,last=bars.at(-1)?.time;
      if(!Number.isFinite(first)||!Number.isFinite(last)||first>=requestedFirst)return;
      requestedFirst=first;pending=true;
      const token=epoch,day=86400000,from=Math.max(1,first-35*day);
      ctx.setStatus('loading');
      try{
        if(!ctx.fetchSeries)throw new Error('日线行情接口不可用');
        const rows=await ctx.fetchSeries(ctx.symbol,'1D',{from,to:last,limit:Math.min(1200,Math.max(5,Math.ceil((last-from)/day)+2))});
        if(!active||token!==epoch)return;
        acceptRows(rows);compute();
        ctx.setStatus(ctx.live?'live':'idle');
      }catch(e){
        if(active&&token===epoch){ctx.setStatus('idle');post('error',{message:'Pivot Points：'+String(e?.message||e)})}
      }finally{
        if(active&&token===epoch){pending=false;void fetchDays()}
      }
    };
    const resume=()=>{
      if(!ctx||active)return;
      active=true;epoch++;requestedFirst=Infinity;
      if(intraday()){
        off=ctx.subscribeSeries?.(ctx.symbol,'1D',b=>{
          if(!active)return;
          liveRow=b;acceptRows([b]);compute();
        })||null;
      }
      compute();void fetchDays();
    };
    const suspend=()=>{
      active=false;epoch++;pending=false;off?.();off=null;daily=[];liveRow=null;requestedFirst=Infinity;
    };
    return {start:(c,i)=>{ctx=c;inputs=i||{};resume()},onBars:()=>{compute();void fetchDays()},onViewport(){},
      setInputs:i=>{inputs=i||{};compute()},suspend,resume,stop:()=>{suspend();ctx=null}};
  }
});

const secondary=new Map(),secondaryFlights=new Map();
const liveSecondary=new Map(),liveByID=new Map();
function startSecondaryStream(entry){
  if(entry.id!=null||!current?.secondaryHistory||entry.symbol!==current.symbol)return;
  entry.id=++sequence;liveByID.set(entry.id,entry);
  post('secondarySubscribe',{id:entry.id,symbol:entry.symbol,timeframe:entry.timeframe});
}
function stopSecondaryStream(entry){
  if(entry.id==null)return;
  const id=entry.id;entry.id=null;liveByID.delete(id);post('secondaryUnsubscribe',{id});
}
function stopSecondaryStreams(clear){
  for(const entry of liveSecondary.values())stopSecondaryStream(entry);
  if(clear)liveSecondary.clear();
}
window.qihuiSecondaryBars=(id,rows)=>{
  const entry=liveByID.get(id);
  if(!entry||entry.symbol!==current?.symbol||!current.secondaryHistory||!Array.isArray(rows))return;
  if(rows.some((b,i)=>!Number.isFinite(b.time)||(i>0&&rows[i-1].time>=b.time)))return;
  for(const b of rows)for(const callback of [...entry.callbacks])callback(b);
};
function subscribeSecondary(ticker,timeframe,onBar){
  const period=tf(timeframe);
  if(ticker!==current?.symbol||!allowedTimeframes.has(period))return ()=>{};
  const key=JSON.stringify([ticker,period]);
  let entry=liveSecondary.get(key);
  if(!entry){
    if(liveSecondary.size>=4){post('error',{message:'跨周期实时订阅超出上限'});return ()=>{}}
    entry={symbol:ticker,timeframe:period,id:null,callbacks:new Set()};liveSecondary.set(key,entry);
  }
  entry.callbacks.add(onBar);startSecondaryStream(entry);
  return ()=>{
    if(liveSecondary.get(key)!==entry)return;
    entry.callbacks.delete(onBar);
    if(!entry.callbacks.size){stopSecondaryStream(entry);liveSecondary.delete(key)}
  };
}
function cancelSecondary(){
  for(const item of secondary.values()){clearTimeout(item.timer);item.reject(new Error('跨周期请求已失效'))}
  secondary.clear();secondaryFlights.clear();
}
window.qihuiSecondaryHistory=(id,rows,failed)=>{
  const item=secondary.get(id);if(!item)return;
  clearTimeout(item.timer);secondary.delete(id);
  if(failed)item.reject(new Error('跨周期行情暂不可用'));else item.resolve(rows);
};
async function getSecondary(ticker,timeframe,range){
  const period=tf(timeframe),epoch=generation;
  if(!current?.secondaryHistory||ticker!==current.symbol||!allowedTimeframes.has(period))
    throw new Error('仅支持当前合约的已接入周期历史行情');
  const count=Math.max(1,Math.min(1200,Math.trunc(range.limit||500)));
  const from=Number.isFinite(range.from)?Math.trunc(range.from):null;
  const to=Number.isFinite(range.to)?Math.trunc(range.to):null;
  const key=JSON.stringify([ticker,period,from,to,count]);
  if(secondaryFlights.has(key))return secondaryFlights.get(key);
  if(secondary.size>=4)throw new Error('跨周期请求过多');
  const flight=new Promise((resolve,reject)=>{
    const id=++sequence;
    const timer=setTimeout(()=>{secondary.delete(id);reject(new Error('跨周期行情查询超时'))},60000);
    secondary.set(id,{resolve,reject,timer});
    post('secondaryHistory',{id,symbol:ticker,timeframe:period,from,to,count});
  }).then(rows=>{
    if(epoch!==generation)throw new Error('跨周期请求已失效');
    if(!Array.isArray(rows)||rows.some((b,i)=>!Number.isFinite(b.time)||(i>0&&rows[i-1].time>=b.time)))
      throw new Error('跨周期时间序列无效');
    return selectBars(rows,range);
  }).finally(()=>{if(secondaryFlights.get(key)===flight)secondaryFlights.delete(key)});
  secondaryFlights.set(key,flight);return flight;
}
const equal=(a,b)=>a&&b&&a.time===b.time&&a.open===b.open&&a.high===b.high&&a.low===b.low&&a.close===b.close&&a.volume===b.volume;
function belongs(ticker,timeframe){return current && ticker===current.symbol && tf(timeframe)===tf(current.timeframe)}
function requestOlder(before,count){
  return new Promise((resolve,reject)=>{
    const id=++sequence;
    // The existing native HTTP history request has a 35-second timeout.
    const timer=setTimeout(()=>{history.delete(id);reject(new Error('历史查询超时'))},40000);
    history.set(id,{resolve,reject,timer});
    post('history',{id,before,count});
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
// Request from the actual native window boundary, never from an arbitrary
// range.to that might skip intervening pages. All simultaneous requests for
// this chart share one native page; native history remains authoritative.
async function extendOlder(epoch,before,count){
  if(olderFlight?.epoch===epoch)return olderFlight.promise;
  const flight={epoch,promise:null};
  flight.promise=(async()=>{
    const rows=await requestOlder(before,count);
    if(epoch!==generation)throw new Error('历史请求已失效：合约或周期已切换');
    if(!Array.isArray(rows)||rows.some((b,i)=>!Number.isFinite(b.time)||b.time>=before||(i>0&&rows[i-1].time>=b.time)))
      throw new Error('历史行情时间序列无效');
    // Native may publish its expanded snapshot before replying to this
    // request. Deduplicate, keeping the current authoritative live values.
    if(rows.length){
      const merged=new Map(rows.map(b=>[b.time,b]));
      for(const b of current.bars)merged.set(b.time,b);
      current={...current,bars:[...merged.values()].sort((a,b)=>a.time-b.time)};
      updateInterest(current.bars);
    }
    return rows;
  })().finally(()=>{if(olderFlight===flight)olderFlight=null});
  olderFlight=flight;
  return flight.promise;
}
const provider={
  async getBars(ticker,timeframe,range={}){
    if(!belongs(ticker,timeframe))return getSecondary(ticker,timeframe,range);
    const epoch=generation;
    // Explicit ranges can overlap the existing window or lie wholly before
    // it. Initial limit-only loads must not trigger extra historical fetches.
    for(let page=0;page<50;page++){
      if(epoch!==generation||!belongs(ticker,timeframe))throw new Error('历史请求已失效：合约或周期已切换');
      const selected=selectBars(current.bars,range);
      const first=current.bars[0]?.time;
      if(first==null)return selected;
      const countShort=range.limit!=null&&selected.length<Math.max(1,range.limit);
      const beforeWindow=(range.from!=null&&range.from<first)||
        (range.to!=null&&(range.to<first||(countShort&&(range.from==null||range.from<first))));
      if(!beforeWindow||(range.limit!=null&&selected.length>=Math.max(1,range.limit)))return selected;
      const rows=await extendOlder(epoch,first,100);
      if(epoch!==generation)throw new Error('历史请求已失效：合约或周期已切换');
      if(!rows.length||current.bars[0]?.time>=first)break;
    }
    return selectBars(current.bars,range);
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
    if(!belongs(ticker,timeframe))return subscribeSecondary(ticker,timeframe,onBar);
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
  if(p.hostAttribution)chart.renderer.set('attribution',false);
  document.body.style.background=p.background;
}
// Swift JSONEncoder does not promise object key order. Compare only the
// study's actual transport fields so identical studies survive every tick.
const studyKey=s=>JSON.stringify([s.id,s.title,s.source,s.placement,s.inputJSON??null,s.nativeType??null]);
const studyListKey=list=>JSON.stringify(list.map(studyKey));
function syncStudies(list){
  // The attached-study scale policy belongs to indicator changes, not a
  // complete renderer config re-application. Keep the viewport and handles.
  chart.renderer.set('scalePriceOnly',list.some(s=>s.placement==='attached'));
  const next=new Map(list.map(s=>[s.id,s]));
  for(const [id,old] of studies){
    const n=next.get(id);
    if(!n||studyKey(n)!==old.key){old.handle.remove();studies.delete(id)}
  }
  for(const s of list){
    if(studies.has(s.id))continue;
    try{
      const handle=s.nativeType
        ?chart.addNativeIndicator(s.nativeType,s.inputJSON?{inputs:JSON.parse(s.inputJSON)}:undefined)
        :chart.addIndicator(s.source,{id:s.id,title:s.title,overlay:s.placement!=='pane',
          ...(s.placement==='pane'?{pane:'new'}:{}),...(s.inputJSON?{inputs:JSON.parse(s.inputJSON)}:{})});
      studies.set(s.id,{key:studyKey(s),handle});
      handle.on('error',({error})=>post('error',{message:s.title+'：'+String(error?.message||error)}));
    }catch(e){post('error',{message:s.title+'：'+String(e)})}
  }
  // Volume is explicitly managed by the existing bottom toolbar. Do not
  // allow an auto-added volume pane to duplicate the selected VOL study.
  for(const h of chart.indicators()){
    if(h.nativeType==='volume'&&![...studies.values()].some(s=>s.handle.id===h.id))h.remove();
  }
}
// Host policy only: ask the official Vela depth-only API for one more page
// when the user pans near the oldest loaded candles. No duplicate renderer,
// manual series splice, extra initial request or dependency change.
function drawingOwnsGesture(owner){
  return !!owner&&(!!owner.drawings.getTool()||!!owner.drawings.getMode?.()||drawingEditOwner===owner);
}
function browseDrawings(owner){
  if(owner!==chart)return;
  drawingEditOwner=null;
  const d=owner.drawings;
  if(d.getTool())d.setTool(null);
  d.setMode(null);
  // The official native renderer lets drawings remain visible but stops them
  // claiming the first touch of a pinch. No document mutation or rebuild.
  owner.renderer.set('drawingsInteractive',false);
  post('drawingInput',{active:false});
}
function installImmersiveDrawingPolicy(owner){
  browseDrawings(owner);
  owner.on('drawing:created',()=>{
    // Let Vela finish the current pointer-up/placement transaction first.
    Promise.resolve().then(()=>{
      if(owner===chart&&current?.immersiveNavigation)browseDrawings(owner);
    });
  });
}
function installHistoryPaging(owner,initial){
  if(typeof owner.setMarket!=='function'||typeof owner.historyComplete!=='function')return;
  let loaded=initial.bars.length,oldest=initial.bars[0]?.time,
      newest=initial.bars.at(-1)?.time,busy=false,lastFrom=owner.getVisibleRange()?.from,
      retryAfter=0;
  const budget=()=>chart===owner?Math.max(0,Math.min(5000,current?.historyLimit||0)):0;
  const update=({barsLoaded,oldestTime,reason})=>{
    if(chart!==owner)return;
    if(Number.isFinite(barsLoaded))loaded=barsLoaded;
    if(Number.isFinite(oldestTime)&&oldestTime>0)oldest=oldestTime;
    if(reason!=='depth')retryAfter=performance.now()+2000;
    post('historyStatus',{symbol:initial.symbol,timeframe:initial.timeframe,barsLoaded:loaded,oldestTime:oldest,reason});
  };
  owner.on('history:complete',update);
  const trim=async()=>{
    const cap=budget();
    if(!cap||busy||loaded<=cap)return;
    busy=true;
    try{
      // Same requested depth is a no-op in Vela. When already at 5000,
      // trim one extra oldest bar using the supported depth-only API.
      const target=owner.market.bars===cap?cap-1:cap;
      await owner.setMarket({bars:target});
      await owner.historyComplete();
    }catch(e){if(chart===owner)post('error',{message:'历史容量调整：'+String(e?.message||e)})}
    finally{busy=false}
  };
  owner.on('bar',bar=>{
    if(chart!==owner||!Number.isFinite(bar?.time))return;
    if(bar.time>newest){newest=bar.time;loaded++;if(!busy&&budget()>0&&loaded>budget())void Promise.resolve().then(trim)}
  });
  owner.on('viewport:changed',({from,to})=>{
    const previous=lastFrom;lastFrom=from;
    const cap=budget();
    if(!cap||busy||loaded>=cap||!Number.isFinite(from)||!Number.isFinite(to)||
       from>=to||!Number.isFinite(oldest)||!Number.isFinite(previous)||from>=previous||
       performance.now()<retryAfter||drawingOwnsGesture(owner))return;
    // Use actual candle slots, not elapsed wall time (night/weekend gaps).
    const rows=current.bars,index=rows.findIndex(b=>b.time>=oldest);
    if(index<0||from>rows[Math.min(index+19,rows.length-1)].time)return;
    busy=true;
    const target=Math.min(cap,loaded+100);
    void (async()=>{
      try{
        // If the prior request was incomplete, reset only the requested
        // depth to the number actually held, then retry on this user pan.
        if(owner.market.bars===target&&loaded<target){
          await owner.setMarket({bars:loaded});
          await owner.historyComplete();
        }
        if(chart!==owner||!budget())return;
        await owner.setMarket({bars:target});
        await owner.historyComplete();
      }catch(e){
        retryAfter=performance.now()+2000;
        if(chart===owner)post('error',{message:'历史行情：'+String(e?.message||e)});
      }finally{
        busy=false;
        if(chart===owner&&budget()>0&&loaded>budget())void trim();
      }
    })();
  });
}
async function build(p,restoreRange=null,restoreDrawings=null){
  hideDetailOHLC();detailPointerX=null;
  paneContact=null;panePointers.clear();start=null;panContact=null;panPointers.clear();
  post('drawingInput',{active:false});
  if(chart){chart.destroy();chart=null}
  drawingEditOwner=null;
  subscribers.clear();studies.clear();
  // Establish the host geometry before Vela mounts, so hiding the time strip
  // does not cause a second resize or viewport jump after initial paint.
  document.body.className=p.compactDetail?'qihui-detail':'';
  const initial=p.bars.slice(-100);
  chart=new Vela.Vela('#chart',{symbol:'TQ:'+p.symbol,timeframe:p.timeframe,bars:p.bars.length,live:true,
    theme:detailTheme(p),formatters:{price:detailPrice},upColor:p.up,downColor:p.down,animations:{intro:false,liveBar:false},
    ...(restoreRange?{visibleRange:restoreRange}:initial.length?{visibleRange:{from:initial[0].time,to:initial.at(-1).time}}:{}),
    drawings:{toolbar:p.drawingToolbar!==false,clearOnSymbolChange:true}},
    // Native already holds the authoritative complete snapshot. A shared
    // upstream closed-bar cache survives chart destruction and can omit the
    // forming tail when its time-based refresh fails. Use the public SDK
    // feed/store per chart owner, retaining all normal incremental/live and
    // ranged caching inside that owner without reusing a prior snapshot.
    {dataFeed:new Vela.MultiProviderFeed(new Vela.BarStore())});
  chart.renderer.onCrosshairMove(e=>{renderDetailOHLC(e);post('crosshair',{time:e.time??null})});
  if(p.viewportProbe)chart.on('viewport:changed',({from,to})=>{
    if(Number.isFinite(from)&&Number.isFinite(to)&&from<to)post('viewport',{from,to});
  });
  chart.on('indicator:error',({error})=>post('error',{message:String(error?.message||error)}));
  chart.data.registerProvider('TQ',provider);
  await chart.ready();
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
      studyOwner.registerEngine('pine',new VelaPinets.PineWorkerEngine());
      syncStudies(current.studies);
    }catch(e){post('error',{message:'指标初始化：'+String(e?.message||e)})}
  }));
  // Immersive touch resizing is direction- and hold-gated by the host.
  // Disable immediate separator dragging only here, avoiding double ownership.
  if(p.immersiveNavigation)chart.renderer.set('paneResize',false);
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
    for(const event of ['drawing:created','drawing:edited','drawing:removed','drawing:history','drawing:replaced'])owner.on(event,save);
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
      drawingEditOwner=chart;
      post('drawingInput',{active:true});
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
async function apply(p){
  const old=current;
  const changed=!old||old.symbol!==p.symbol||old.timeframe!==p.timeframe;
  const validMeta=v=>Number.isFinite(v)&&v>0;
  // Retain known exact-symbol metadata through temporary nil updates.
  if(!changed)p={...p,tick:validMeta(p.tick)?p.tick:old.tick,
    multiplier:validMeta(p.multiplier)?p.multiplier:old.multiplier};
  const metadataChanged=!!chart&&!changed&&(
    (validMeta(p.tick)&&p.tick!==old.tick)||
    (validMeta(p.multiplier)&&p.multiplier!==old.multiplier));
  const restoreRange=metadataChanged?chart.getVisibleRange():null;
  const restoreDrawings=metadataChanged&&p.drawingPersistence?chart.drawings.toJSON():null;
  if(changed||metadataChanged){
    hideDetailOHLC();detailPointerX=null;
    generation++;
    cancelSecondary();
    stopSecondaryStreams(true);
    olderFlight=null;
    if(chart){chart.destroy();chart=null}
    subscribers.clear();studies.clear();
  }
  if(old?.secondaryHistory&&!p.secondaryHistory){cancelSecondary();stopSecondaryStreams(false)}
  current=p;
  if(p.secondaryHistory&&!old?.secondaryHistory)for(const entry of liveSecondary.values())startSecondaryStream(entry);
  updateInterest(p.bars);
  if(!p.bars.length)return;
  if(!chart||changed||metadataChanged){await build(p,restoreRange,restoreDrawings);return}
  // Ordinary live updates retain the timestamp prefix. Avoid allocating a
  // full historical index on every tick; fall back for prepend/trim/reordering.
  const aligned=p.bars.length>=old.bars.length&&old.bars.every((b,i)=>b.time===p.bars[i].time);
  const existing=aligned?null:new Map(old.bars.map(b=>[b.time,b]));
  const oldTail=old.bars.at(-1)?.time??-Infinity;
  // A corrected closed bar, updated forming bar or new bar is passed to the
  // official live subscription. A history prepend belongs to getBars, not
  // to the live stream. Never derive candle values from quotes.
  for(let i=0;i<p.bars.length;i++){
    const b=p.bars[i];
    const prior=aligned?old.bars[i]:existing.get(b.time);
    if((prior&&!equal(prior,b))||(!prior&&b.time>oldTail)){
      for(const callback of subscribers)callback(b);
    }
  }
  // A correction may affect only open interest; OHLCV deduplication in
  // Vela must not prevent this field from repainting.
  for(const refresh of oiRefresh)refresh();
  if(old.dark!==p.dark||old.hollow!==p.hollow||old.downHollow!==p.downHollow||old.up!==p.up||old.down!==p.down||old.background!==p.background||old.appearanceMode!==p.appearanceMode||old.compactDetail!==p.compactDetail)settings(p);
  if(initialStudyOwner!==chart&&studyListKey(old.studies)!==studyListKey(p.studies))syncStudies(p.studies);
}
// One application at a time; native waits for the tagged completion message.
window.qihuiUpdate=async p=>{
  try{await apply(p);applyDrawingCommand(p);return true}
  catch(e){
    hideDetailOHLC();
    if(chart){chart.destroy();chart=null}
    current=null;subscribers.clear();studies.clear();
    post('error',{message:'Vela：'+String(e?.message||e)});throw e
  }
};
// Plain WebKit evaluateJavaScript returns immediately; completion is an
// explicit identity-tagged message, independent of Promise result bridging.
window.qihuiAccept=(p,id)=>{
  window.qihuiUpdate(p).then(()=>post('applied',{id,ok:true}),e=>post('applied',{id,ok:false,message:String(e?.message||e)}));
  return true;
};

 // Acknowledged forming-bar update, independent of historical window size.
 // The full path still owns all metadata changes, historical corrections,
 // rollover and initialization. Never construct a candle from quotes.
window.qihuiAcceptTail=(identity,bar,id)=>{
  try{
    if(!chart||!current||identity[0]!==current.symbol||identity[1]!==current.timeframe||
       !bar||bar.time!==current.bars.at(-1)?.time)throw new Error('K线增量基准失效');
    const prior=current.bars.at(-1);
    const value=Number.isFinite(bar.closeInterest)&&bar.closeInterest>=0?bar.closeInterest:null;
    if(openInterestByTime.get(bar.time)!==value){
      openInterestByTime=new Map(openInterestByTime);
      openInterestByTime.set(bar.time,value);
    }
    current={...current,bars:[...current.bars.slice(0,-1),bar]};
    if(!equal(prior,bar))for(const callback of subscribers)callback(bar);
    for(const refresh of oiRefresh)refresh();
    post('applied',{id,ok:true});
  }catch(e){post('applied',{id,ok:false,message:String(e?.message||e)})}
  return true;
};

let start=null;
const element=document.getElementById('chart');
// Capture coordinates before Vela handles the same gesture. No interception.
for(const type of ['pointerdown','pointermove'])element.addEventListener(type,e=>{detailPointerX=e.clientX},{passive:true,capture:true});
for(const type of ['touchstart','touchmove'])element.addEventListener(type,e=>{if(e.touches.length===1)detailPointerX=e.touches[0].clientX},{passive:true,capture:true});
// A single touch locks direction at the first meaningful movement.
// A diagonal/horizontal start can never become a page turn on release.
function trackPageTouch(a,touch,stamp){
  const dx=touch.clientX-a.x,dy=touch.clientY-a.y;
  a.maxX=Math.max(a.maxX,Math.abs(dx));
  if(a.axis===null&&Math.max(Math.abs(dx),Math.abs(dy))>=12){
    a.movedAt=stamp-a.t;
    a.axis=Math.abs(dy)>Math.abs(dx)*2.5?'vertical':'rejected';
  }
  return dy;
}
element.addEventListener('touchstart',e=>{
  const t=e.touches[0];
  start=e.touches.length===1&&chart&&!drawingOwnsGesture(chart)
    ?{id:t.identifier,x:t.clientX,y:t.clientY,t:e.timeStamp,axis:null,maxX:0,movedAt:null}:null;
},{passive:true,capture:true});
element.addEventListener('touchmove',e=>{
  if(!start)return;
  if(e.touches.length!==1||e.touches[0].identifier!==start.id||drawingOwnsGesture(chart)){start=null;return}
  trackPageTouch(start,e.touches[0],e.timeStamp);
},{passive:true,capture:true});
element.addEventListener('touchcancel',()=>{
  if(current?.viewportProbe&&start)post('pageSwipeProbe',{symbol:current.symbol,reason:'cancel'});
  start=null;
},{passive:true,capture:true});
element.addEventListener('touchend',e=>{
  const a=start;start=null;
  if(!a||e.touches.length||!chart||drawingOwnsGesture(chart))return;
  const touch=Array.from(e.changedTouches).find(t=>t.identifier===a.id);
  if(!touch)return;
  // Input event timestamps, not callback execution time, define the gesture.
  // A busy WebKit main thread may dispatch touchend later than it occurred.
  const dy=trackPageTouch(a,touch,e.timeStamp),elapsed=e.timeStamp-a.t;
  const accepted=a.axis==='vertical'&&(!current?.immersiveNavigation||a.movedAt<250)&&elapsed>=0&&elapsed<700&&Math.abs(dy)>=100&&Math.abs(dy)>a.maxX*2.5;
  if(current?.viewportProbe)post('pageSwipeProbe',{symbol:current.symbol,accepted,elapsed,dy,maxX:a.maxX,axis:a.axis,movedAt:a.movedAt});
  if(accepted)post('swipe',{direction:dy<0?1:-1});
},{passive:true,capture:true});
// Native UIKit owns back navigation. Buffer only tiny, quick horizontal
// touch motion in browse mode; once past 12px forward normal renderer events.
// Pinch, held crosshair, vertical motion and drawing input are not buffered.
let panContact=null,panPointers=new Set();
element.addEventListener('pointerdown',e=>{
  if(!current?.immersiveNavigation||e.pointerType!=='touch')return;
  panPointers.add(e.pointerId);
  if(panPointers.size!==1||drawingOwnsGesture(chart)||e.target?.tagName!=='CANVAS'||e.target.style.touchAction!=='none'){
    panContact=null;return;
  }
  panContact={id:e.pointerId,x:e.clientX,y:e.clientY,t:performance.now()};
},{capture:true});
element.addEventListener('pointermove',e=>{
  const a=panContact;
  if(!a||e.pointerId!==a.id)return;
  const dx=Math.abs(e.clientX-a.x),dy=Math.abs(e.clientY-a.y);
  if(panPointers.size!==1||drawingOwnsGesture(chart)||performance.now()-a.t>=250||dx>=12||dy>=dx){
    panContact=null;return;
  }
  e.preventDefault();e.stopImmediatePropagation();
},{capture:true});
function finishPanContact(e){
  if(e.pointerType!=='touch')return;
  panPointers.delete(e.pointerId);
  if(panContact?.id===e.pointerId)panContact=null;
}
element.addEventListener('pointerup',finishPanContact,{capture:true});
element.addEventListener('pointercancel',finishPanContact,{capture:true});
window.addEventListener('blur',()=>{panContact=null;panPointers.clear()});
// Immersive held vertical drag. Use the public pane control surface; no
// vendor patch, indicator rebuild, new chart, or data/price scale mutation.
const paneHoldMS=250,paneMoveSlop=12,paneMinHeight=40;
let paneContact=null,panePointers=new Set(),paneCancelling=false;
function paneResizeSnapshot(owner,x,y,surface){
  if(!owner?.panes?.supported)return null;
  const rect=surface.getBoundingClientRect();
  const hostStyle=getComputedStyle(element);
  const gutter=parseFloat(hostStyle.getPropertyValue('--vela-scale-gutter'));
  const height=rect.height-22;
  if(!Number.isFinite(gutter)||height<=0||x<rect.left||x>=rect.right-gutter||
     y<rect.top||y>=rect.top+height)return null;
  const panes=owner.panes.list().slice().sort((a,b)=>a.order-b.order);
  if(panes.length<2||panes.some(p=>p.maximized))return null;
  const expanded=panes.filter(p=>!p.collapsed);
  if(expanded.length<2||expanded.some(p=>!Number.isFinite(p.heightWeight)||p.heightWeight<=0))return null;
  const flexible=height-(panes.length-expanded.length)*26;
  const weight=expanded.reduce((sum,p)=>sum+p.heightWeight,0);
  if(flexible<=0||weight<=0)return null;
  const entries=[];let top=rect.top;
  for(const p of panes){
    const h=p.collapsed?26:flexible*p.heightWeight/weight;
    entries.push({...p,top,height:h});top+=h;
  }
  const at=entries.findIndex(p=>y>=p.top&&y<p.top+p.height&&!p.collapsed);
  if(at<0)return null;
  // Touch the main pane to resize against the first expanded study.
  // Touch a study to resize it against its preceding expanded neighbor.
  let upper=entries.slice(0,at).reverse().find(p=>!p.collapsed);
  let lower=entries[at];
  if(!upper){upper=lower;lower=entries.slice(at+1).find(p=>!p.collapsed)}
  if(!upper||!lower||upper.id===lower.id)return null;
  const span=upper.height+lower.height,total=upper.heightWeight+lower.heightWeight;
  if(span<2*paneMinHeight)return null;
  return {upper:upper.id,lower:lower.id,span,total,initial:upper.height,
    signature:panes.map(p=>[p.id,p.collapsed,p.maximized].join(':')).join('|')};
}
function movePaneContact(a,y){
  if(chart!==a.owner||!a.split)return;
  const s=a.split,signature=a.owner.panes.list().slice().sort((x,y)=>x.order-y.order)
    .map(p=>[p.id,p.collapsed,p.maximized].join(':')).join('|');
  if(signature!==s.signature)return;
  const next=Math.max(paneMinHeight,Math.min(s.span-paneMinHeight,s.initial+y-a.y));
  if(Math.abs(next-(a.lastHeight??s.initial))<1)return;
  a.lastHeight=next;
  const above=s.total*next/s.span;
  a.owner.panes.setHeightWeight(s.upper,above);
  a.owner.panes.setHeightWeight(s.lower,s.total-above);
}
function eatPanePointer(e){e.preventDefault();e.stopImmediatePropagation()}
element.addEventListener('pointerdown',e=>{
  if(!current?.immersiveNavigation||e.pointerType!=='touch')return;
  // Menus, indicator legends and other DOM controls keep their own input.
  if(paneContact?.locked){panePointers.add(e.pointerId);eatPanePointer(e);return}
  if(e.target?.tagName!=='CANVAS'||e.target.style.touchAction!=='none')return;
  panePointers.add(e.pointerId);
  if(panePointers.size!==1||drawingOwnsGesture(chart)){paneContact=null;return}
  const split=paneResizeSnapshot(chart,e.clientX,e.clientY,e.target);
  paneContact=split?{owner:chart,surface:e.target,id:e.pointerId,x:e.clientX,y:e.clientY,
    t:performance.now(),split,axis:null,locked:false}:null;
},{capture:true});
element.addEventListener('pointermove',e=>{
  const a=paneContact;
  if(!a)return;
  if(a.locked&&e.pointerId!==a.id){eatPanePointer(e);return}
  if(e.pointerId!==a.id||chart!==a.owner)return;
  if(!a.locked){
    if(panePointers.size!==1||drawingOwnsGesture(chart)){paneContact=null;return}
    const dx=e.clientX-a.x,dy=e.clientY-a.y;
    if(Math.max(Math.abs(dx),Math.abs(dy))<paneMoveSlop)return;
    if(performance.now()-a.t<paneHoldMS||Math.abs(dy)<=Math.abs(dx)*2.5){
      // First meaningful motion irrevocably belongs to the normal renderer.
      paneContact=null;return;
    }
    a.locked=true;start=null;
    // End the renderer's pending pan/crosshair once, then retain this pointer
    // for the host resize. Real multi-touch before this decision stays native.
    paneCancelling=true;
    try{
      a.surface.dispatchEvent(new PointerEvent('pointercancel',{pointerId:e.pointerId,
        pointerType:'touch',isPrimary:e.isPrimary,clientX:e.clientX,clientY:e.clientY,bubbles:true}));
      try{a.surface.setPointerCapture(e.pointerId)}catch{}
    }finally{paneCancelling=false}
    hideDetailOHLC();
    post('crosshair',{time:null});
  }
  eatPanePointer(e);movePaneContact(a,e.clientY);
},{capture:true});
function finishPanePointer(e){
  if(paneCancelling)return;
  if(e.pointerType!=='touch')return;
  panePointers.delete(e.pointerId);
  const a=paneContact;
  if(!a)return;
  if(a.locked){
    eatPanePointer(e);
    if(e.type==='pointerup'&&e.pointerId===a.id)movePaneContact(a,e.clientY);
    if(e.pointerId===a.id){
      try{a.surface.releasePointerCapture(e.pointerId)}catch{}
      a.finished=true;
    }
    if(panePointers.size===0)paneContact=null;
  }else if(e.pointerId===a.id)paneContact=null;
}
element.addEventListener('pointerup',finishPanePointer,{capture:true});
element.addEventListener('pointercancel',finishPanePointer,{capture:true});
window.addEventListener('blur',()=>{paneContact=null;panePointers.clear();start=null});
window.addEventListener('unhandledrejection',e=>post('error',{message:String(e.reason)}));
