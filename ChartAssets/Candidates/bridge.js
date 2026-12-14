/* Owner-authorized candidate integration. Shared Swift transport protocol;
 * official chart/indicator APIs own drawing, scales and interaction.
 * No broker access, synthetic quote, or Pine formula rewrite. */
(()=>{
"use strict";
const engine=document.body.dataset.engine, el=document.getElementById('chart'), issues=document.getElementById('issues');
const report=(type,extra={})=>window.webkit?.messageHandlers?.qihuiVela?.postMessage({type,...extra});
const finite=Number.isFinite;
let payload, rows=[], chart, main, live, revision=0, studyKey='', drawID=null, selected=null, pending=null, historyId=0, historyRequests=new Map(), exhausted=false;
let nativeStudies=[], renderers=[], seriesVolume=null, chartKey='', studyEpoch=0;
let inspectorSelection=null,inspectorPlots=[],inspectorRevision=-1;
let focusedPane=null,normalPaneFactors=null;
function togglePane(index){
  if(!chart||engine!=='lightweight'||!Number.isInteger(index))return;
  const panes=chart.panes();if(panes.length<2||!panes[index])return;
  if(normalPaneFactors&&normalPaneFactors.length!==panes.length){normalPaneFactors=null;focusedPane=null;}
  if(focusedPane===index&&normalPaneFactors){
    panes.forEach((pane,i)=>pane.setStretchFactor(normalPaneFactors[i]));
    focusedPane=null;normalPaneFactors=null;
  }else{
    if(!normalPaneFactors)normalPaneFactors=panes.map(pane=>pane.getStretchFactor());
    focusedPane=index;panes.forEach((pane,i)=>pane.setStretchFactor(i===index?1:0.001));
  }
  chart.clearCrosshairPosition();hideInspector();crosshair(null);
}
function refreshLastPriceColor(){
  if(engine!=='lightweight'||!main||!rows.length)return;
  const bar=rows.at(-1),color=bar.close>bar.open?'#ef5350':bar.close<bar.open?'#20a66a':'#858585';
  if(main.options().priceLineColor!==color)main.applyOptions({priceLineColor:color});
}
const inspector=document.getElementById('qihui-ohlc');
const inspectorPrice=new Intl.NumberFormat('en-US',{useGrouping:false,maximumFractionDigits:8});
const inspectorDate=new Intl.DateTimeFormat('en-GB',{timeZone:'Asia/Shanghai',year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'});
const compactPrice=v=>finite(v)?inspectorPrice.format(v):'—';
function inspectorDateText(ms){const p=Object.fromEntries(inspectorDate.formatToParts(ms).map(x=>[x.type,x.value]));return p.year+'/'+p.month+'/'+p.day+' '+p.hour+':'+p.minute;}
function exactPoint(data,time){let lo=0,hi=data.length-1;while(lo<=hi){const mid=(lo+hi)>>1,point=data[mid];if(point.time===time)return point;if(point.time<time)lo=mid+1;else hi=mid-1;}return undefined;}
function hideInspector(){inspectorSelection=null;if(inspector)inspector.hidden=true;}
function inspectorFields(study,mapped){
  if(!mapped.entry.overlay)return [];
  const config=mapped.entry.plotConfig??[],plots=mapped.result.plots??{};
  if(study.nativeType==='moving-average')return plots.plot0?[{label:study.title,series:[plots.plot0],color:config[0]?.color}]:[];
  // BRT has two equivalent selectable basis plots and several visual-only fill anchors.
  // Prefer the visible basis at the actual selected timestamp; never substitute a different value.
  const basis=config.filter(c=>['Center Line','Band Center','趋势基线'].includes(c.title??c.id));
  if(basis.length)return [{label:'趋势基线',series:basis.map(c=>plots[c.id]).filter(Boolean),color:basis[0].color}];
  return config.filter(c=>!['none','data_window','status_line'].includes(c.display)&&['line','linebr','stepline','steplinebr',undefined].includes(c.style)&&plots[c.id])
    .map(c=>({label:c.title??c.id,series:[plots[c.id]],color:c.color}));
}
function renderInspector(){
  if(!inspector||!inspectorSelection||!payload?.compactDetail){if(inspector)inspector.hidden=true;return;}
  const {time,x}=inspectorSelection,bar=exactPoint(rows,time*1000);
  if(!bar||!['open','high','low','close'].every(k=>finite(bar[k]))){inspector.hidden=true;return;}
  inspector.querySelector('time').textContent=inspectorDateText(bar.time);
  for(const k of ['open','high','low','close'])inspector.querySelector('[data-value="'+k+'"]').textContent=compactPrice(bar[k]);
  const extra=inspector.querySelector('[data-indicators]');extra.replaceChildren();
  if(inspectorRevision===revision){for(const field of inspectorPlots){
    const point=field.series.map(s=>exactPoint(s,time)).find(p=>finite(p?.value));if(!point)continue;
    const label=document.createElement('span');label.className='key';label.textContent=field.label;
    const val=document.createElement('span');val.className='study-value';val.textContent=compactPrice(point.value);
    const color=point.color??field.color;if(typeof color==='string')val.style.color=color;
    extra.append(label,val);
  }}
  const onLeft=finite(x)&&x<el.clientWidth/2;
  inspector.style.left=onLeft?'auto':'8px';inspector.style.right=onLeft?Math.max(8,chart?.priceScale('right').width()+8||8)+'px':'auto';
  inspector.style.top='28px';inspector.style.background=payload.dark?'rgba(39,43,51,.85)':'rgba(255,255,255,.90)';
  inspector.style.color=payload.dark?'#e0e4ea':'#252b35';inspector.style.setProperty('--ohlc-muted',payload.dark?'#aab3c1':'#596575');
  inspector.hidden=false;
}
const seconds=b=>({time:b.time/1000,open:b.open,high:b.high,low:b.low,close:b.close,volume:b.volume});
const klBar=b=>({timestamp:b.time,open:b.open,high:b.high,low:b.low,close:b.close,volume:b.volume});
const lwBar=b=>({time:b.time/1000,open:b.open,high:b.high,low:b.low,close:b.close});
const identity=p=>p.symbol+'/'+p.timeframe+'/'+(p.sourceKey??'');
const equalBar=(a,b)=>!!a&&!!b&&['time','open','high','low','close','volume'].every(k=>a[k]===b[k]);
const warn=messages=>{issues.textContent=[...new Set(messages)].join(' · ')};
function period(p){const t=p.timeframe;if(t==='1D')return {type:'day',span:1};if(t==='1W')return {type:'week',span:1};if(t==='1M')return {type:'month',span:1};return {type:'minute',span:Number(t)}}
function step(p){return p.timeframe==='1D'?86400000:p.timeframe==='1W'?604800000:p.timeframe==='1M'?2592000000:Number(p.timeframe)*60000}
function options(study){return study.inputJSON?JSON.parse(study.inputJSON):{}}
async function pine(study,snapshot,p){
  if(!finite(p.tick)||p.tick<=0)throw Error('缺少合约最小变动价位');
  if(!/^\d+$/.test(p.timeframe))throw Error('日周月自定义指标收盘时间待接入');
  const bars=snapshot.map((b,i)=>({openTime:b.time,closeTime:Math.min(b.time+step(p),snapshot[i+1]?.time??Infinity),
    open:b.open,high:b.high,low:b.low,close:b.close,volume:b.volume}));
  const provider={async getMarketData(){return bars.map(b=>({...b}));},
    async getSymbolInfo(){return {tickerid:p.symbol,mintick:p.tick,pointvalue:p.multiplier,timezone:'Asia/Shanghai',type:'futures',currency:'CNY'};}};
  const indicator=new PineTSLib.Indicator(study.source);
  for(const [k,v] of Object.entries(options(study)))indicator.input[k]=v;
  const ctx=await new PineTSLib.PineTS(provider,p.symbol,p.timeframe,bars.length).run(indicator,undefined,undefined,{sourceMode:'nativePine'});
  return mapPineBrt(ctx.plots,snapshot.map(seconds),{overlay:study.placement==='overlay'});
}
function crosshair(time){report('crosshair',{time:finite(time)?time:null})}
function askHistory(before){
  if(exhausted||!payload?.historyLimit||!finite(before))return Promise.resolve([]);
  if(historyRequests.size)return Promise.resolve([]);
  const id=++historyId,key=chartKey;
  return new Promise(resolve=>{
    historyRequests.set(id,{resolve,key});
    report('history',{id,before,count:400,symbol:payload.symbol,timeframe:payload.timeframe,sourceKey:payload.sourceKey});
  });
}
window.qihuiHistory=(id,page,failed)=>{
  const req=historyRequests.get(id);if(!req)return;
  historyRequests.delete(id);
  if(req.key!==chartKey||failed){req.resolve([]);return;}
  if(!page.length)exhausted=true;
  req.resolve(page);
};
function resetHistory(){for(const r of historyRequests.values())r.resolve([]);historyRequests.clear();exhausted=false;}
function dispose(){
  resetHistory();hideInspector();inspectorPlots=[];inspectorRevision=-1;focusedPane=null;normalPaneFactors=null;studyKey='';studyEpoch++;nativeStudies=[];renderers=[];seriesVolume=null;drawID=null;selected=null;pending=null;live=null;
  if(chart){if(engine==='klinechart')klinecharts.dispose(el);else chart.remove();}
  chart=null;main=null;
}
function create(p){
  if(engine==='klinechart'){
    chart=klinecharts.init(el,{locale:'zh-CN',timezone:'Asia/Shanghai'});
    chart.setDataLoader({
      async getBars({type,timestamp,callback}){
        if(type==='init'){callback(rows.map(klBar),{forward:!!payload.historyLimit&&!exhausted,backward:false});return;}
        if(type!=='forward'){callback([],false);return;}
        const key=chartKey,page=await askHistory(timestamp);
        if(key!==chartKey)return;
        rows=[...page,...rows];
        callback(page.map(klBar),{forward:!exhausted&&page.length>0,backward:false});
      },
      subscribeBar({callback}){live=callback;},unsubscribeBar(){live=null;}
    });
    chart.subscribeAction('onCrosshairChange',s=>crosshair(s?.kLineData?.timestamp));
    const tickText=String(p.tick||1),digits=tickText.includes('e-')?Number(tickText.split('e-')[1]):(tickText.split('.')[1]?.length??0);
    chart.setSymbol({ticker:p.symbol,pricePrecision:Math.max(0,Math.min(8,digits)),volumePrecision:0});
    chart.setPeriod(period(p));
  }else{
    const api=RendererPilot;
    chart=api.createChart(el,{autoSize:true,localization:{locale:'zh-CN',priceFormatter:compactPrice},timeScale:{visible:false,timeVisible:false,borderVisible:false},
      layout:{attributionLogo:false,fontSize:11,fontFamily:'-apple-system, BlinkMacSystemFont, sans-serif'},rightPriceScale:{borderVisible:false,ticksVisible:false},
      grid:{vertLines:{visible:false},horzLines:{visible:true,color:p.dark?'rgba(255,255,255,0.07)':'rgba(0,0,0,0.06)'}},
      // Official v5.2.1 CrosshairMode.Normal=0; TrackingModeExitMode.OnTouchEnd=0.
      // Long press tracks; release restores browsing without another tap.
      crosshair:{mode:0,vertLine:{labelVisible:false}},trackingMode:{exitMode:0},
      // The existing native host owns vertical contract paging; the chart retains horizontal pan and pinch.
      handleScroll:{vertTouchDrag:false,horzTouchDrag:true}});
    main=chart.addSeries(api.CandlestickSeries,{priceFormat:{type:'custom',minMove:finite(p.tick)&&p.tick>0?p.tick:0.01,formatter:compactPrice},lastValueVisible:true,priceLineVisible:true});
    main.setData(rows.map(lwBar));refreshLastPriceColor();
    chart.subscribeDblClick(event=>togglePane(event.paneIndex));
    chart.subscribeCrosshairMove(s=>{
      const bar=s.seriesData.get(main);
      if(typeof s.time!=='number'||!bar||!s.point){hideInspector();crosshair(null);return;}
      inspectorSelection={time:s.time,x:s.point.x};renderInspector();crosshair(s.time*1000);
    });
    const owner=chart;
    owner.timeScale().subscribeVisibleLogicalRangeChange(async range=>{
      if(owner!==chart||!range||range.from>2||!rows.length||!payload.historyLimit||exhausted||historyRequests.size)return;
      const key=chartKey,page=await askHistory(rows[0].time);
      if(owner!==chart||key!==chartKey||!page.length)return;
      const visible=owner.timeScale().getVisibleRange();rows=[...page,...rows];
      main.setData(rows.map(lwBar));
      await updateStudies(++revision);
      if(visible)owner.timeScale().setVisibleRange(visible);
    });
    chart.timeScale().fitContent();
  }
  style(p);
}
function style(p){
  if(engine==='klinechart'){
    chart.setStyles(p.dark?'dark':'light');
    chart.setStyles({candle:{type:p.hollow?'candle_up_stroke':'candle_solid',bar:{upColor:p.up,downColor:p.down,
      noChangeColor:'#ffffff',upBorderColor:p.up,downBorderColor:p.down,upWickColor:p.up,downWickColor:p.down}}});
  }else{
    chart.applyOptions({layout:{background:{color:p.background},textColor:p.appearanceMode==='wenhua'?'#aaaaaa':p.appearanceMode==='light'?'#7d7d7d':p.dark?'#aab4c3':'#526074',fontSize:11,attributionLogo:false,panes:{separatorColor:p.dark?'rgba(255,255,255,.025)':'rgba(0,0,0,.045)'}},
      rightPriceScale:{borderVisible:false,ticksVisible:false},timeScale:{visible:false,borderVisible:false},
      grid:{vertLines:{visible:false},horzLines:{visible:true,color:p.dark?'rgba(255,255,255,0.07)':'rgba(0,0,0,0.06)'}}});
    main.applyOptions({upColor:p.hollow?'transparent':p.up,downColor:p.down,borderUpColor:p.up,borderDownColor:p.down,wickUpColor:p.up,wickDownColor:p.down});
  }
  document.body.style.background=p.background;
}
function klNative(study){
  const v=options(study),t=study.nativeType;let spec;
  if(t==='moving-average')spec={name:({SMA:'MA',EMA:'EMA'})[v.maType],params:[v.length]};
  // Unavailable native studies are reported, never substituted.
  if(t==='macd')spec={name:'MACD',params:[v.fastLength,v.slowLength,v.signalLength]};
  if(t==='bollinger-bands')spec={name:'BOLL',params:[v.length,v.mult]};
  if(t==='rsi')spec={name:'RSI',params:[v.length]};
  if(t==='rate-of-change')spec={name:'ROC',params:[v.length,1]};
  if(t==='volume')spec={name:'VOL',params:[]};
  if(!spec?.name||!klinecharts.getSupportedIndicators().includes(spec.name))throw Error('内置指标待支持');
  const overlay=study.placement==='overlay'&&spec.name!=='VOL';
  const id='study_'+study.id;
  const result=chart.createIndicator({name:spec.name,id,paneId:overlay?'candle_pane':'pane_'+study.id,
    ...(spec.params.length?{calcParams:spec.params}:{})},true);
  if(!result)throw Error('原生指标创建失败');
  return id;
}
function klRows(mapped,data){
  const idx=new Map(data.map((b,i)=>[b.timestamp/1000,i]));
  const result=data.map(()=>({styles:{},fills:[],labels:[],markers:[]}));
  for(const [n,series] of Object.entries(mapped.result.plots)){
    const cfg=mapped.entry.plotConfig.find(p=>p.id===n);
    for(const p of series){const row=result[idx.get(p.time)];if(!row||!finite(p.value))continue;
      row[n]=p.value;const color=p.color??cfg?.color??'#888';
      row.styles[n]={color,borderColor:color,size:cfg?.lineWidth??1,style:'fill'};
    }
  }
  for(const fill of mapped.result.fills){
    if(!fill.gradient)continue;
    const a=mapped.result.plots[fill.plot1],g=fill.gradient;
    a.forEach((p,i)=>{const r=result[idx.get(p.time)];if(r&&[g.topValue[i],g.bottomValue[i]].every(finite)&&typeof g.topColor[i]==='string'&&typeof g.bottomColor[i]==='string')
      r.fills.push({key:fill.plot1+'/'+fill.plot2,top:g.topValue[i],bottom:g.bottomValue[i],topColor:g.topColor[i],bottomColor:g.bottomColor[i]});});
  }
  for(const m of mapped.result.markers){const r=result[idx.get(m.time)];if(r)r.markers.push(m);}
  for(const m of mapped.result.labels){const r=result[idx.get(m.time)];if(r)r.labels.push(m);}
  return result;
}
function klDraw({ctx,chart,indicator,bounding,xAxis,yAxis}){
  const result=indicator.result,range=chart.getVisibleRange(),from=Math.max(0,Math.floor(range.from)-1),to=Math.min(result.length,Math.ceil(range.to)+1);
  const x=i=>xAxis.convertToPixel(i),y=v=>yAxis.convertToPixel(v);
  ctx.save();ctx.beginPath();ctx.rect(0,0,bounding.width,bounding.height);ctx.clip();
  for(let i=from+1;i<to;i++)for(const b of result[i]?.fills??[]){
    const a=result[i-1]?.fills.find(f=>f.key===b.key);if(!a)continue;
    const x0=x(i-1),x1=x(i),at=y(a.top),ab=y(a.bottom),bt=y(b.top),bb=y(b.bottom);
    if(![x0,x1,at,ab,bt,bb].every(finite))continue;
    const t=(at+bt)/2,u=(ab+bb)/2;if(t===u)continue;
    const g=ctx.createLinearGradient(0,t,0,u);g.addColorStop(0,b.topColor);g.addColorStop(1,b.bottomColor);
    ctx.fillStyle=g;ctx.beginPath();ctx.moveTo(x0,at);ctx.lineTo(x1,bt);ctx.lineTo(x1,bb);ctx.lineTo(x0,ab);ctx.closePath();ctx.fill();
  }
  for(let i=from;i<to;i++){
    const all=[...(result[i]?.labels??[]),...(result[i]?.markers??[])];
    for(const m of all){const px=x(i),py=y(m.price);if(![px,py].every(finite))continue;
      ctx.font='10px sans-serif';ctx.textAlign='center';ctx.textBaseline='middle';
      if(m.char){ctx.fillStyle=m.color;ctx.fillText(m.char,px,py);}
      else if(m.text){const up=String(m.shape??m.style).toLowerCase().includes('up'),w=ctx.measureText(m.text).width+8,top=up?py+3:py-17;ctx.fillStyle=m.color;ctx.fillRect(px-w/2,top,w,14);ctx.fillStyle=m.textColor??'#fff';ctx.fillText(m.text,px,top+7);}
      else if(m.shape==='xcross'){ctx.strokeStyle=m.color;ctx.beginPath();ctx.moveTo(px-3,py-3);ctx.lineTo(px+3,py+3);ctx.moveTo(px+3,py-3);ctx.lineTo(px-3,py+3);ctx.stroke();}
    }
  }
  ctx.restore();return false;
}
async function klInstall(p,epoch){
  const warnings=[];
  for(const id of nativeStudies)chart.removeIndicator({id});nativeStudies=[];
  for(const study of p.studies??[]){
    if(epoch!==studyEpoch)return;
    try{
      if(study.nativeType){nativeStudies.push(klNative(study));continue;}
      const mapped=await pine(study,rows,p);
      if(epoch!==studyEpoch)return;
      const id='pine_'+study.id,name='QIHUI_'+study.id.replace(/[^a-z0-9]/gi,'_')+'_'+epoch;
      const figures=mapped.entry.plotConfig.filter(c=>!['none','data_window','status_line'].includes(c.display)).map(c=>({key:c.id,title:c.title+' ',
        type:['histogram','columns'].includes(c.style)?'bar':'line',...(['histogram','columns'].includes(c.style)?{baseValue:0}:{}),
        styles:({data})=>data.current?.styles?.[c.id]??{}}));
      klinecharts.registerIndicator({name,shortName:study.title,series:mapped.entry.overlay?'price':'normal',figures,draw:klDraw,
        async calc(data){try{return klRows(await pine(study,data.map(b=>({time:b.timestamp,open:b.open,high:b.high,low:b.low,close:b.close,volume:b.volume})),p),data);}
          catch(e){warn([study.title+': '+e.message]);return data.map(()=>({styles:{},fills:[],markers:[],labels:[]}));}}
      });
      const made=chart.createIndicator({name,id,paneId:mapped.entry.overlay?'candle_pane':'pane_'+study.id},true);
      if(!made)throw Error('Pine副图创建失败');nativeStudies.push(id);
      if(Object.keys(mapped.result.plotCandles).length||mapped.result.tables.length)warnings.push(study.title+': 蜡烛/表格视觉待接入');
    }catch(e){warnings.push(study.title+': '+e.message);}
  }
  if(epoch===studyEpoch)warn(warnings);
}
function lwNative(study,snapshot){
  const t=study.nativeType,v=options(study),modules=RendererPilot.studies;
  const key=t==='moving-average'?v.maType:({'bollinger-bands':'bb','macd':'macd','rsi':'rsi','average-true-range':'atr','rate-of-change':'roc','parabolic-sar':'sar','average-directional-index':'adx'})[t];
  const module=modules[key];if(!module)throw Error('内置指标待支持');
  const inputs={...v};if(t==='moving-average')delete inputs.maType;
  const result=module.calculate(snapshot.map(seconds),inputs);
  const config=module.plotConfig.map(c=>({...c}));
  if(t==='moving-average'&&v.color&&config[0])config[0].color=v.color;
  return {entry:{overlay:study.placement==='overlay',plotConfig:config},result};
}
async function lwStudies(token){
  const snapshot=rows.slice(),p=payload,owner=chart,warnings=[];let pane=1,idx=0;
  const staged=[];
  for(const study of p.studies??[]){
    if(study.nativeType==='volume'){staged.push({volume:true});continue;}
    try{staged.push({study,mapped:study.nativeType?lwNative(study,snapshot):await pine(study,snapshot,p)});}
    catch(e){warnings.push(study.title+': '+e.message);}
  }
  if(token!==revision||owner!==chart)return;
  let volume=false;const nextInspectorPlots=[];
  for(const item of staged){
    if(item.volume){volume=true;continue;}
    const {entry,result}=item.mapped,at=entry.overlay?0:pane++;
    let renderer=renderers[idx];
    if(!renderer){renderer=new RendererPilot.IndicatorRenderer(chart,{mainSeries:main,paneIndex:at});renderers[idx]=renderer;}
    renderer.setPaneIndex(at);
    try{
      renderer.render(entry,result,snapshot.map(seconds),{reuseSeries:true,titleVisible:false,lastValueVisible:false,priceLineVisible:false});
      // Preserve native crosshair marker appearance; remove only price-scale chips.
      for(const series of renderer.series())series.applyOptions({title:'',lastValueVisible:false,priceLineVisible:false});
      nextInspectorPlots.push(...inspectorFields(item.study,item.mapped));
    }
    catch(e){warnings.push(item.study.title+': '+e.message);}
    idx++;
  }
  // New study set rebuilds the candidate surface, so there are no stale owned panes.
  if(volume){
    if(!seriesVolume)seriesVolume=chart.addSeries(RendererPilot.HistogramSeries,{priceScaleId:'volume',priceFormat:{type:'volume'},title:'',lastValueVisible:false,priceLineVisible:false});
    seriesVolume.priceScale().applyOptions({scaleMargins:{top:.85,bottom:0}});
    seriesVolume.setData(snapshot.map(b=>({time:b.time/1000,value:b.volume,color:b.close>=b.open?p.up:p.down})));
  }
  inspectorPlots=nextInspectorPlots;inspectorRevision=token;
  if(inspectorSelection)renderInspector();
  warn(warnings);
}
async function updateStudies(token){
  if(!rows.length||!chart)return;
  if(engine==='klinechart'){
    const key=JSON.stringify([payload.studies,payload.tick,payload.multiplier]);
    if(key!==studyKey){studyKey=key;await klInstall(payload,++studyEpoch);}
  }else await lwStudies(token);
}
function drawing(command){
  if(!command||command.id===drawID)return;drawID=command.id;
  if(engine!=='klinechart'){warn(['Lightweight 交互画线待接入']);return;}
  const action=command.action,groupId='candidate-drawings';
  if(action==='cancel'||action==='edit'){if(pending)chart.removeOverlay({id:pending});pending=null;return;}
  if(action==='clear'){chart.removeOverlay({groupId});pending=null;selected=null;return;}
  if(action==='eraser'){if(selected)chart.removeOverlay({id:selected});return;}
  const name=({trendline:'segment',segment:'segment',ray:'rayLine',hline:'horizontalStraightLine',vline:'verticalStraightLine',parallelchannel:'priceChannelLine',fibretracement:'fibonacciLine'})[action];
  if(!name||!klinecharts.getSupportedOverlays().includes(name)){warn(['当前候选暂不支持 '+action]);return;}
  if(pending)chart.removeOverlay({id:pending});
  pending=chart.createOverlay({name,groupId,paneId:'candle_pane',onDrawEnd:({overlay})=>{pending=null;selected=overlay.id;},onSelected:({overlay})=>{selected=overlay.id;},onDeselected:({overlay})=>{if(selected===overlay.id)selected=null;}});
}
window.qihuiUpdate=async p=>{
  const token=++revision,key=identity(p),previous=payload;
  const changed=key!==chartKey||!chart||(engine==='lightweight'&&JSON.stringify(previous?.studies)!==JSON.stringify(p.studies));
  payload=p;
  const next=p.bars??[];
  if(!next.length){dispose();chartKey=key;rows=[];return true;}
  if(changed){dispose();chartKey=key;rows=next.slice();create(p);}
  else{
    const first=next[0]?.time;
    const merged=finite(first)?[...rows.filter(b=>b.time<first),...next]:[];
    const tail=merged.length===rows.length&&merged.at(-1)?.time===rows.at(-1)?.time&&merged.slice(0,-1).every((b,i)=>equalBar(b,rows[i]));
    const append=merged.length===rows.length+1&&rows.every((b,i)=>equalBar(b,merged[i]));
    const same=merged.length===rows.length&&merged.every((b,i)=>equalBar(b,rows[i]));
    rows=merged;
    if(!same){
      if(engine==='klinechart'){if((tail||append)&&live)live(klBar(rows.at(-1)));else chart.resetData();}
      else if(tail||append)main.update(lwBar(rows.at(-1)));else main.setData(rows.map(lwBar));
    }
    if(JSON.stringify([p.dark,p.hollow,p.up,p.down,p.background])!==JSON.stringify([previous?.dark,previous?.hollow,previous?.up,previous?.down,previous?.background]))style(p);
  }
  refreshLastPriceColor();
  await updateStudies(token);if(token===revision)drawing(p.drawingCommand);
  return true;
};
window.qihuiUpdateTail=async(identity,bar)=>{
  if(!payload||identity[0]!==payload.symbol||identity[1]!==payload.timeframe||!rows.length||bar.time!==rows.at(-1).time)return false;
  const token=++revision;rows[rows.length-1]=bar;
  if(engine==='klinechart'){if(live)live(klBar(bar));else chart.resetData();}
  else {main.update(lwBar(bar));refreshLastPriceColor();}
  await updateStudies(token);return true;
};
window.qihuiExternalCrosshair=()=>false;
new ResizeObserver(()=>{if(chart&&engine==='klinechart')chart.resize();}).observe(el);
window.addEventListener('error',e=>report('error',{message:e.message}));
window.addEventListener('unhandledrejection',e=>report('error',{message:String(e.reason)}));
})();
