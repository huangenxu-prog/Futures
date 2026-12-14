/* Qihui device preview. TradingView Lightweight Charts v5.4.0, unmodified. */
'use strict';
const L=window.LightweightCharts, root=document.getElementById('chart'), diag=document.getElementById('diagnostic');
const post=(type,extra={})=>window.webkit?.messageHandlers?.qihuiVela?.postMessage({type,...extra});
let chart,candle,current=null,bars=[],studyMap=new Map(),history=null,historyID=0,exhausted=false,lastCommand=null;
let painted=new Map(),pendingDrawing=null,drawings=[],drawingPrimitive=null;
const finite=Number.isFinite, time=b=>b.time/1000;
const identity=p=>[p.symbol,p.timeframe,p.sourceKey].join('|');
const color=(c,fallback='#e5b948')=>{
 if(typeof c!=='string')return fallback;
 if(/^#[\da-f]{8}$/i.test(c))return 'rgba('+parseInt(c.slice(1,3),16)+','+parseInt(c.slice(3,5),16)+','+parseInt(c.slice(5,7),16)+','+parseInt(c.slice(7,9),16)/255+')';
 return c;
};
const valid=b=>b&&Number.isSafeInteger(time(b))&&[b.open,b.high,b.low,b.close,b.volume].every(finite)&&b.high>=Math.max(b.open,b.close,b.low)&&b.low<=Math.min(b.open,b.close,b.high)&&b.volume>=0;
function normalized(input){return [...new Map(input.filter(valid).map(b=>[time(b),b])).values()].sort((a,b)=>a.time-b.time)}
const formatTime=t=>new Intl.DateTimeFormat('zh-CN',{timeZone:'Asia/Shanghai',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).format(new Date(Number(t)*1000));
function tickFormat(t,type){const d=new Date(Number(t)*1000),fmt=new Intl.DateTimeFormat('zh-CN',{timeZone:'Asia/Shanghai',...(type===L.TickMarkType.Year?{year:'numeric'}:type===L.TickMarkType.Month?{month:'2-digit'}:type===L.TickMarkType.DayOfMonth?{month:'2-digit',day:'2-digit'}:{hour:'2-digit',minute:'2-digit',hourCycle:'h23'})});return fmt.format(d)}
function theme(p){
 const ink=p.dark?'#a8adb8':'#666c78',grid=p.dark?'rgba(145,150,165,.13)':'rgba(100,110,125,.12)';
 return {layout:{background:{type:L.ColorType.Solid,color:p.background},textColor:ink,fontSize:10,attributionLogo:true,panes:{separatorColor:grid,separatorHoverColor:ink,enableResize:p.paneResizeEnabled!==false}},grid:{vertLines:{visible:false},horzLines:{color:grid}},rightPriceScale:{borderVisible:false,scaleMargins:{top:.08,bottom:.08}},leftPriceScale:{visible:false},timeScale:{borderVisible:false,timeVisible:true,secondsVisible:false,rightOffset:1,barSpacing:6,minBarSpacing:.5,tickMarkFormatter:tickFormat},crosshair:{mode:L.CrosshairMode.Normal,vertLine:{color:ink,labelBackgroundColor:p.dark?'#363a45':'#687181'},horzLine:{color:ink,labelBackgroundColor:p.dark?'#363a45':'#687181'}},localization:{locale:'zh-CN',timeFormatter:formatTime},handleScroll:{vertTouchDrag:false,horzTouchDrag:true,pressedMouseMove:true},handleScale:{pinch:true,axisPressedMouseMove:true}};
}
function candleOptions(p){
 const t=p.tick;const precision=finite(t)&&t>0?Math.min(10,Math.max(0,Math.ceil(-Math.log10(t)-1e-9))):2;
 return {upColor:p.hollow?'rgba(0,0,0,0)':p.up,downColor:p.down,borderUpColor:p.up,borderDownColor:p.down,wickUpColor:p.up,wickDownColor:p.down,priceFormat:{type:'price',precision,minMove:finite(t)&&t>0?t:.01},priceLineVisible:true,lastValueVisible:true};
}
function item(b){
 const paint=painted.get(time(b)), up=b.close>b.open, neutral=b.close===b.open;
 const tone=neutral?(current.dark?'#eeeeee':'#777777'):up?current.up:current.down;
 return {time:time(b),open:b.open,high:b.high,low:b.low,close:b.close,color:up&&current.hollow?'rgba(0,0,0,0)':color(paint?.bodyColor,tone),borderColor:color(paint?.borderColor,tone),wickColor:color(paint?.wickColor,tone)};
}
function keepRange(fn){const r=chart.timeScale().getVisibleRange(),logical=chart.timeScale().getVisibleLogicalRange();const atRight=logical&&logical.to>=bars.length-2;fn();if(r&&!atRight){try{chart.timeScale().setVisibleRange(r)}catch{}}}
function reportRange(){if(!chart||!current)return;const r=chart.timeScale().getVisibleRange();if(r&&finite(r.from)&&finite(r.to)&&r.from<r.to)post('viewport',{from:r.from*1000,to:r.to*1000})}
function maybeHistory(range){
 reportRange();
 if(!current||!current.historyLimit||history||exhausted||!range||range.from>12||bars.length<2)return;
 history={id:++historyID,key:identity(current),before:bars[0].time};
 post('history',{id:history.id,before:history.before,count:300,symbol:current.symbol,timeframe:current.timeframe,sourceKey:current.sourceKey});
}
function init(p){
 chart=L.createChart(root,{...theme(p),autoSize:true});
 candle=chart.addSeries(L.CandlestickSeries,candleOptions(p));
 chart.subscribeCrosshairMove(param=>post('crosshair',{time:typeof param.time==='number'?param.time*1000:null}));
 chart.timeScale().subscribeVisibleLogicalRangeChange(maybeHistory);
 chart.subscribeClick(param=>{
   if(!pendingDrawing||!param.point||typeof param.time!=='number')return;
   const value=candle.coordinateToPrice(param.point.y);if(!finite(value))return;
   pendingDrawing.points.push({time:param.time,value});
   if(pendingDrawing.points.length>=pendingDrawing.count){drawings.push(pendingDrawing);pendingDrawing=null;drawingPrimitive?.requestUpdate?.()}
 });
 drawingPrimitive=primitive(candle,()=>({times:[],projection:{},drawings}));
 candle.attachPrimitive(drawingPrimitive);
}
function clearStudies(){
 for(const s of studyMap.values())chart.removeSeries(s.series);
 studyMap.clear();
}
function clearChart(p){
 clearStudies();painted.clear();bars=[];history=null;exhausted=false;drawings=[];pendingDrawing=null;lastCommand=null;
 current=p;chart.applyOptions(theme(p));candle.applyOptions(candleOptions(p));candle.setData([]);
}
function command(p){
 const cmd=p.drawingCommand;if(!cmd||cmd.id===lastCommand)return;
 lastCommand=cmd.id;
 if(cmd.action==='clear'){drawings=[];pendingDrawing=null}
 else if(cmd.action==='cancel'||cmd.action==='edit')pendingDrawing=null;
 else if(cmd.action==='undo'||cmd.action==='eraser')drawings.pop();
 else if(['hline','vline','trendline','ray','box'].includes(cmd.action))pendingDrawing={kind:cmd.action,points:[],count:['hline','vline'].includes(cmd.action)?1:2};
 else {diag.textContent='体验版画线暂未支持：'+cmd.action}
 drawingPrimitive?.requestUpdate?.();
}
window.qihuiUpdate=function(p){
 if(!p||!Array.isArray(p.bars))throw Error('Invalid chart payload');
 if(!chart)init(p);
 const switched=!current||identity(p)!==identity(current);
 if(switched)clearChart(p);
 const oldStudyIDs=new Set((p.studies||[]).map(s=>s.id));
 for(const [id,s] of studyMap)if(!oldStudyIDs.has(id)){chart.removeSeries(s.series);studyMap.delete(id)}
 const next=normalized(p.bars);
 const first=next[0]?.time;
 const older=switched||!first?[]:bars.filter(b=>b.time<first);
 current=p;chart.applyOptions(theme(p));candle.applyOptions(candleOptions(p));
 keepRange(()=>{bars=normalized([...older,...next]);candle.setData(bars.map(item))});
 if(switched&&bars.length)chart.timeScale().setVisibleLogicalRange({from:Math.max(0,bars.length-52),to:bars.length+1});
 command(p);reportRange();return true;
};
window.qihuiUpdateTail=function(id,b){
 if(!current||id[0]!==current.symbol||id[1]!==current.timeframe||!valid(b)||bars.at(-1)?.time!==b.time)return false;
 bars[bars.length-1]=b;candle.update(item(b));return true;
};
window.qihuiHistory=function(id,page,failed){
 const h=history;if(!h||h.id!==id||h.key!==identity(current))return false;
 history=null;if(failed)return false;
 const older=normalized(page).filter(b=>b.time<h.before);
 if(!older.length){exhausted=true;return true}
 keepRange(()=>{bars=normalized([...older,...bars]);candle.setData(bars.map(item))});reportRange();return true;
};
window.qihuiExternalCrosshair=function(t){
 if(t==null){chart?.clearCrosshairPosition();return true}
 const b=bars.find(b=>b.time===t);if(b)chart.setCrosshairPosition(b.close,time(b),candle);return !!b;
};
// Official primitive interface. Render only within the current pane using the
// chart's real time and price coordinates; no independent touch or viewport.
function primitive(series,get){
 let requestUpdate=()=>{};
 const draw=target=>target.useMediaCoordinateSpace(({context:c,mediaSize:size})=>{
  const entry=get(),p=entry.projection||{},times=entry.times||[],x=i=>chart.timeScale().timeToCoordinate(times[i]),y=v=>series.priceToCoordinate(v);
  const xy=(a)=>[x(a.index),y(a.value)];
  const good=(...v)=>v.every(finite);
  const line=(a,b,stroke,width=1,dash=[])=>{if(!good(...a,...b)||Math.max(a[0],b[0])<0||Math.min(a[0],b[0])>size.width)return;c.beginPath();c.moveTo(...a);c.lineTo(...b);c.strokeStyle=color(stroke);c.lineWidth=width;c.setLineDash(dash);c.stroke();c.setLineDash([])};
  c.save();c.beginPath();c.rect(0,0,size.width,size.height);c.clip();
  for(const g of p.gradients||[])for(const s of g.strips){
    const a=s.first,b=s.last,x1=x(a.index),x2=x(b.index),t1=y(a.top),t2=y(b.top),b1=y(a.bottom),b2=y(b.bottom);
    if(!good(x1,x2,t1,t2,b1,b2)||x2<0||x1>size.width)continue;
    const grad=c.createLinearGradient(x2,t2,x2,b2===t2?t2+.1:b2);grad.addColorStop(0,color(b.topColor));grad.addColorStop(1,color(b.bottomColor));
    c.fillStyle=grad;c.beginPath();c.moveTo(x1,t1);c.lineTo(x2,t2);c.lineTo(x2,b2);c.lineTo(x1,b1);c.closePath();c.fill();
  }
  for(const l of p.levels||[]){const py=y(l.value);line([0,py],[size.width,py],l.color)}
  for(const l of p.lines||[])for(const s of l.segments){const a=xy(s.first),b=xy(s.last);if(l.stepped){line(a,[b[0],a[1]],s.last.color,l.width,l.dash);line([b[0],a[1]],b,s.last.color,l.width,l.dash)}else line(a,b,s.last.color,l.width,l.dash)}
  for(const h of p.histograms||[])for(const v of h.points){const [px,py]=xy(v),base=y(h.baseline);if(!good(px,py,base)||px<0||px>size.width)continue;c.fillStyle=color(v.color);const w=Math.max(1,Math.min(chart.timeScale().options().barSpacing*.8,h.width||1));c.fillRect(px-w/2,Math.min(py,base),w,Math.max(1,Math.abs(base-py)))}
  for(const h of p.circles||[])for(const v of h.points){const [px,py]=xy(v);if(!good(px,py)||px<0||px>size.width)continue;c.fillStyle=color(v.color);c.beginPath();c.arc(px,py,Math.max(1,h.width/2),0,2*Math.PI);c.fill()}
  for(const m of p.markers||[]){const [px,py]=xy(m);if(!good(px,py))continue;line([px-3,py-3],[px+3,py+3],m.color);line([px-3,py+3],[px+3,py-3],m.color)}
  for(const m of p.labels||[]){const [px,py]=xy(m);if(!good(px,py)||px<0||px>size.width)continue;const n=m.size==='tiny'?9:m.size==='small'?11:13;c.font=n+'px -apple-system,sans-serif';const w=c.measureText(m.text).width+8,top=m.style==='label_up'?py+4:py-n-10;c.fillStyle=color(m.color,'#555');c.fillRect(px-w/2,top,w,n+6);c.fillStyle=color(m.textColor,'#fff');c.textAlign='center';c.textBaseline='middle';c.fillText(m.text,px,top+(n+6)/2)}
  for(const g of p.glyphs||[]){const px=x(g.index);if(!finite(px))continue;c.fillStyle=color(g.color);c.font='11px -apple-system,sans-serif';c.textAlign='center';c.fillText(g.text,px,g.location==='top'?12:size.height-4)}
  for(const table of p.tables||[]){const rows=(table.cells||[]).filter(r=>r.some(cell=>cell.text||cell.bgcolor));if(!rows.length)continue;c.font='10px -apple-system,sans-serif';const widths=[];for(const row of rows)row.forEach((cell,i)=>widths[i]=Math.max(widths[i]||0,c.measureText(cell.text||'').width+8));const w=widths.reduce((a,b)=>a+b,0),h=rows.length*16,pos=table.position||'top_right';let ty=pos.startsWith('bottom')?size.height-h-4:pos.startsWith('middle')?(size.height-h)/2:4;const tx=pos.endsWith('left')?4:pos.endsWith('right')?size.width-w-4:(size.width-w)/2;for(const row of rows){let xx=tx;row.forEach((cell,i)=>{c.fillStyle=color(cell.bgcolor,color(table.bgcolor,'rgba(0,0,0,.55)'));c.fillRect(xx,ty,widths[i],16);c.fillStyle=color(cell.text_color,'#eee');c.textAlign='center';c.textBaseline='middle';c.fillText(cell.text||'',xx+widths[i]/2,ty+8);xx+=widths[i]});ty+=16}}
  for(const d of entry.drawings||[]){const a=d.points[0],b=d.points[1],A=[chart.timeScale().timeToCoordinate(a.time),y(a.value)],B=b?[chart.timeScale().timeToCoordinate(b.time),y(b.value)]:null;if(d.kind==='hline')line([0,A[1]],[size.width,A[1]],'#b58bee',1.5);else if(d.kind==='vline')line([A[0],0],[A[0],size.height],'#b58bee',1.5);else if(B){if(d.kind==='box'){line(A,[B[0],A[1]],'#b58bee');line([B[0],A[1]],B,'#b58bee');line(B,[A[0],B[1]],'#b58bee');line([A[0],B[1]],A,'#b58bee')}else if(d.kind==='ray'&&B[0]!==A[0]){const end=B[0]>A[0]?size.width:0;line(A,[end,A[1]+(B[1]-A[1])*(end-A[0])/(B[0]-A[0])],'#b58bee',1.5)}else line(A,B,'#b58bee',1.5)}}
  c.restore();
 });
 return {attached(param){requestUpdate=param.requestUpdate},detached(){requestUpdate=()=>{}},requestUpdate:()=>requestUpdate(),paneViews:()=>[{zOrder:()=> 'normal',renderer:()=>({draw})}],autoscaleInfo:(start,end)=>{
  const e=get();if(!e.extents)return null;let lo=Infinity,hi=-Infinity;const startTime=bars[Math.max(0,Math.floor(start))]?.time/1000,endTime=bars[Math.min(bars.length-1,Math.ceil(end))]?.time/1000;
  for(const [t,range] of e.extents)if(t>=startTime&&t<=endTime){lo=Math.min(lo,range[0]);hi=Math.max(hi,range[1])}
  return finite(lo)&&finite(hi)?{priceRange:{minValue:lo,maxValue:hi}}:null;
 }};
}
function prepare(entry){
 const p=entry.projection,extents=new Map();
 const include=(i,v)=>{const t=entry.times[i];if(!finite(t)||!finite(v))return;const old=extents.get(t)||[v,v];extents.set(t,[Math.min(old[0],v),Math.max(old[1],v)])};
 for(const l of p.lines)for(const s of l.segments){include(s.first.index,s.first.value);include(s.last.index,s.last.value)}
 for(const h of [...p.histograms,...p.circles])for(const v of h.points){include(v.index,v.value);if(p.histograms.includes(h))include(v.index,h.baseline)}
 for(const l of [...p.labels,...p.markers])include(l.index,l.value);
 for(const g of p.gradients)for(const s of g.strips)for(const v of [s.first,s.last]){include(v.index,v.top);include(v.index,v.bottom)}
 entry.extents=extents;return entry;
}
window.qihuiLightweightStudies=function(id,revision,last,entries){
 if(!current||id[0]!==current.symbol||id[1]!==current.timeframe||String(revision).toLowerCase()!==String(current.sourceRevision||'').toLowerCase()||bars.at(-1)?.time/1000!==last)return false;
 const active=new Set(current.studies.map(s=>s.id)),errors=[];painted=new Map();
 for(const [id,s] of studyMap)if(!active.has(id)){chart.removeSeries(s.series);studyMap.delete(id)}
 for(const e of entries){
  if(!active.has(e.id))continue;
  if(e.error||!e.projection){errors.push(e.title+': '+(e.error||'无绘图结果'));const prior=studyMap.get(e.id);if(prior){chart.removeSeries(prior.series);studyMap.delete(e.id)}continue}
  if(e.projection.unsupported.length)errors.push(e.title+': '+e.projection.unsupported.join(','));
  if(e.projection.unmatchedTimestamps.length)errors.push(e.title+': 时间未匹配');
  const entry=prepare(e);let s=studyMap.get(e.id);
  if(s&&s.placement!==e.placement){chart.removeSeries(s.series);studyMap.delete(e.id);s=null}
  if(!s){const pane=e.placement==='pane'?chart.panes().length:0;
   const series=chart.addSeries(L.LineSeries,{lineVisible:false,priceLineVisible:false,lastValueVisible:false,crosshairMarkerVisible:false,priceScaleId:e.placement==='attached'?'preview-'+e.id: 'right'},pane);
   if(e.placement==='attached')series.priceScale().applyOptions({scaleMargins:{top:.8,bottom:0}});
   s={series,placement:e.placement,entry};s.primitive=primitive(series,()=>s.entry);series.attachPrimitive(s.primitive);studyMap.set(e.id,s);
   if(pane>0)chart.panes()[pane]?.setHeight(105);
  }
  s.entry=entry;
  s.series.setData([...entry.extents].sort((a,b)=>a[0]-b[0]).map(([time,range])=>({time,value:range[0]})));
  s.primitive.requestUpdate();
  if(e.placement!=='pane')for(const p of e.projection.paintedCandles){const t=e.times[p.index];if(finite(t))painted.set(t,p)}
 }
 keepRange(()=>candle.setData(bars.map(item)));
 diag.textContent=errors.join(' · ');diag.style.color=current.dark?'#bbb':'#555';
 post('inputProbe',{detail:'lightweight studies='+studyMap.size+' painted='+painted.size+' pending='+errors.join(';')});return true;
};
window.addEventListener('error',e=>post('error',{message:String(e.message||e.error||'Lightweight error')}));
