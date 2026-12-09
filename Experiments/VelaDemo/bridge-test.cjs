const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
let builds=0,received=[],messages=[],chart,nativeSpecs=new Map(),readyGate=null;
let frames=[],manualFrames=true;
const advanceFrame=()=>{const pending=frames;frames=[];for(const cb of pending)cb()};
class FakeChart {
  constructor(_,options,deps){this.feed=deps.dataFeed;builds++;this.options=options;this.handles=[];this.data={registerProvider:(_,p)=>{this.provider=p}};this.renderer={onCrosshairMove:fn=>{this.crosshair=fn;return ()=>{}},set:(k,v)=>{if(k==='scalePriceOnly')this.scale=v;if(k==='drawingsInteractive')this.drawingsInteractive=v},applyConfig:c=>{this.config=c;this.configWrites=(this.configWrites||0)+1}};this.events={};this.document={version:1,drawings:[]};this.drawings={getTool:()=>this.tool??null,toolDefaults:()=>this.defaults||{},setToolDefaults:d=>{this.defaults=d},setTool:t=>{this.tool=t;this.toolWrites=(this.toolWrites||0)+1},setMode:m=>{this.mode=m},undo(){},redo(){},clear(){},toJSON:()=>this.document,fromJSON:d=>{this.document=d}};chart=this}
  registerEngine(){}
  on(event,fn){const previous=this.events[event];this.events[event]=previous?(...args)=>{previous(...args);fn(...args)}:fn}
  emit(event){this.events[event]?.()}
  get market(){return {bars:this.requested??this.options.bars}}
  getVisibleRange(){return this.range||{from:this.rows[0].time,to:this.rows.at(-1).time}}
  async setMarket({bars}){
    this.requested=bars;
    if(bars<this.rows.length)this.rows=this.rows.slice(-bars);
    while(this.rows.length<bars){
      const ticker=this.options.symbol.slice(3),first=this.rows[0].time;
      const page=await this.provider.getBars(ticker,this.options.timeframe,{to:first,limit:Math.min(100,bars-this.rows.length)+1});
      const older=page.filter(b=>b.time<first);
      if(!older.length)break;
      this.rows=[...older,...this.rows];
    }
    this.events['history:complete']?.({barsLoaded:this.rows.length,oldestTime:this.rows[0].time,reason:this.rows.length===bars?'depth':'genesis'});
  }
  historyComplete(){return Promise.resolve()}
  async ready(){
    if(readyGate)await readyGate;
    const ticker=this.options.symbol.slice(3);
    this.rows=await this.provider.getBars(ticker,this.options.timeframe,{limit:1200});
    this.unsubscribe=this.provider.subscribe(ticker,this.options.timeframe,b=>{
      received.push(b);
      // Match pinned Vela applyBar/reviseClosedBar: tail/new bar calls native
      // onBars synchronously; a closed-bar revision does not notify natives.
      const index=this.rows.findIndex(row=>row.time===b.time);
      if(index>=0&&index<this.rows.length-1){this.rows[index]=b;return}
      if(index===this.rows.length-1&&index>=0)this.rows[index]=b;
      else if(index<0&&b.time>(this.rows.at(-1)?.time??-Infinity))this.rows.push(b);
      else return;
      for(const h of this.handles)h.instance?.onBars();
    });
  }
  addIndicator(source,opts){
    const h={id:opts.id,title:opts.title,language:'pine',on(){},remove:()=>{this.handles=this.handles.filter(x=>x!==h)}};
    this.handles.push(h);return h;
  }
  addNativeIndicator(type,opts){
    const spec=nativeSpecs.get(type);assert.ok(spec);
    const instance=spec.create();const id=type==='vpvr'?'generated-vpvr-id':type;
    const h={id,title:spec.title,nativeType:type,inputs:opts?.inputs,on(){},instance,remove:()=>{instance.stop();this.handles=this.handles.filter(x=>x!==h)}};
    this.handles.push(h);
    instance.start({id,bars:()=>this.rows,emit:out=>{h.output=out;h.emissions=(h.emissions||0)+1}});
    return h;
  }
  indicators(){return this.handles}
  setTheme(){}
  destroy(){this.unsubscribe?.();for(const h of [...this.handles])h.remove()}
}
const fields=new Map(),panel={hidden:true,style:{setProperty(){}},querySelector(key){if(!fields.has(key))fields.set(key,{});return fields.get(key)}};
const touchHandlers=new Map();
const plot={addEventListener(type,fn){if(!touchHandlers.has(type))touchHandlers.set(type,[]);touchHandlers.get(type).push(fn)},querySelector(){return null},getBoundingClientRect(){return {left:0,right:390,top:0,width:390}}};
const ctx=vm.createContext({window:{webkit:{messageHandlers:{qihuiVela:{postMessage:m=>messages.push(m)}}},addEventListener(){}},
  document:{body:{style:{}},getElementById:id=>id==='qihui-ohlc'?panel:plot},Vela:{Vela:FakeChart,BarStore:class{},MultiProviderFeed:class{constructor(store){this.store=store}},registerNativeIndicator:s=>nativeSpecs.set(s.type,s),stableSeriesId:o=>o.instanceId+'.'+o.title},VelaPinets:{PineWorkerEngine:class{}},setTimeout,clearTimeout,performance,requestAnimationFrame:cb=>{if(manualFrames){frames.push(cb);return frames.length}cb();return 0}});
vm.runInContext(fs.readFileSync('ChartAssets/Vela/bridge.js','utf8'),ctx);
const bar=(time,close)=>({time,open:3200,high:Math.max(3200,close),low:Math.min(3200,close),close,volume:100});
const wait=()=>new Promise(r=>setImmediate(r));
(async()=>{
 let p={symbol:'CZCE.MA701',timeframe:'15',secondaryHistory:true,historyLimit:5000,bars:[bar(1700000000000,3200),bar(1700000900000,3201)],studies:[],tick:1,dark:true,up:'#ff0000',down:'#00ff00',background:'#111111',compactDetail:true};
 // Acknowledgement must wait for actual chart initialization.
 let release;
 readyGate=new Promise(resolve=>{release=resolve});
 let applied=false;
 const application=ctx.window.qihuiUpdate(p).then(result=>{applied=result});
 await wait();
 assert.equal(builds,1);assert.equal(applied,false);
 release();await application;readyGate=null;
 assert.equal(applied,true);
 assert.equal(builds,1);assert.equal(chart.rows.length,2);assert.equal(chart.options.drawings.toolbar,true);
 // Restore the pinned Vela public release momentum and scroll easing;
 // no navigation gesture intercepts the normal chart input.
 assert.equal(chart.options.animations.pan,true);
 assert.equal(chart.options.animations.scroll,true);
 assert.equal(chart.options.animations.zoom,undefined);
 assert.equal(chart.options.animations.intro,false);
 assert.equal(chart.options.animations.liveBar,false);
 // Candle update completed before deferred study initialization; newest requested
 // study list wins if selection changes between the two frames.
 const probeStudy={id:'deferred-test',title:'Deferred test',source:'plot(close)',placement:'overlay'};
 await ctx.window.qihuiUpdate({...p,studies:[probeStudy]});
 assert.equal(chart.handles.length,0);
 advanceFrame();assert.equal(chart.handles.length,0);
 advanceFrame();assert.equal(chart.handles[0].id,probeStudy.id);
 await ctx.window.qihuiUpdate(p);assert.equal(chart.handles.length,0);
 manualFrames=false;
  const initialFeed=chart.feed;assert.ok(initialFeed.store);
 // Real bridge listeners must not request navigation for any chart gesture.
 const finger=(x,y,identifier=1)=>({clientX:x,clientY:y,identifier});
 const touch=(type,touches,changedTouches=[],timeStamp=performance.now())=>{for(const handler of touchHandlers.get(type)||[])handler({touches,changedTouches,timeStamp})};
 const countSwipes=()=>messages.filter(m=>m.type==='swipe').length;
 const initialSwipes=countSwipes();
 function gesture(points){
   touch('touchstart',[finger(...points[0])]);
   for(const point of points.slice(1,-1))touch('touchmove',[finger(...point)]);
   touch('touchend',[],[finger(...points.at(-1))]);
 }
 gesture([[100,200],[130,202],[135,80],[120,20]]);
 gesture([[100,200],[125,160],[175,70]]);
 gesture([[100,200],[101,170],[100,135]]);
 touch('touchstart',[finger(100,200)]);
 touch('touchstart',[finger(100,200),finger(150,200,2)]);
 touch('touchmove',[finger(100,20)]);
 touch('touchend',[],[finger(100,20)]);
 assert.equal(countSwipes(),initialSwipes);
 gesture([[100,220],[102,200],[108,140],[112,80]]);
 gesture([[100,80],[102,100],[108,150],[112,220]]);
 assert.equal(countSwipes(),initialSwipes,'Both deliberate vertical directions stay on the same contract');
 chart.drawings.setTool('trendline');
 gesture([[100,220],[100,200],[100,80]]);
 assert.equal(countSwipes(),initialSwipes);
 chart.drawings.setTool(null);chart.toolWrites=0;
 // Even deliberate or delayed input cannot request a page change.
 const base=performance.now();
 touch('touchstart',[finger(100,220)],[],base);
 touch('touchmove',[finger(100,180)],[],base+50);
 touch('touchend',[],[finger(100,80)],base+800);
 assert.equal(countSwipes(),initialSwipes);
 touch('touchstart',[finger(100,220)],[],base+1000);
 touch('touchmove',[finger(100,180)],[],base+1050);
 touch('touchend',[],[finger(100,80)],base+1450);
 assert.equal(countSwipes(),initialSwipes);
 vm.runInContext('detailPointerX=null',ctx);
 assert.equal(chart.config.candles.bodyVisible,true);
 assert.equal(chart.config.candles.bodyUpVisible,true);
 assert.equal(chart.config.candles.bodyDownVisible,true);
 for(const hollow of [false,true]) for(const downHollow of [false,true]){
   const c=vm.runInContext(`candleCosmetics({hollow:${hollow},downHollow:${downHollow},up:"#ff0000",down:"#00ff00"})`,ctx);
   assert.equal(c.bodyVisible,!(hollow&&downHollow));
   assert.equal(c.bodyUpVisible,!hollow);assert.equal(c.bodyDownVisible,!downHollow);
   assert.equal(c.borderVisible,hollow||downHollow);assert.equal(c.wickUpColor,p.up);assert.equal(c.wickDownColor,p.down);
 }
 assert.equal(chart.config.layout.background,p.background);
 assert.equal(chart.config.priceScale.borderColor,p.background);
 assert.equal(chart.config.grid.vertLines.color,chart.config.grid.horzLines.color);
 assert.equal(chart.config.grid.vertLines.color,'#191919');
 assert.equal(vm.runInContext("detailTheme({compactDetail:true,dark:true,appearanceMode:'wenhua',background:'#151515'}).gridColor",ctx),'#431616');
 assert.equal(vm.runInContext("detailTheme({compactDetail:true,dark:false,appearanceMode:'light',background:'#ffffff'}).gridColor",ctx),'#d0d0d0');
 assert.equal(chart.config.grid.vertLines.visible,false);
 assert.equal(chart.config.grid.horzLines.visible,true);
 assert.equal(chart.config.priceScale.indicatorValueLabels,false);
 assert.equal(chart.config.priceScale.indicatorNameLabels,false);
 assert.equal(chart.config.priceScale.priceLabel,true);
 assert.equal(chart.config.priceScale.currentPriceLine,true);
 assert.equal(panel.hidden,true);
 chart.crosshair({paneKind:'price',ohlc:bar(1700000000000,3201),time:1700000000000});
 assert.equal(panel.hidden,false);assert.equal(fields.get('[data-value="close"]').textContent,'3201');
 assert.equal(fields.get('time').textContent,'11/15 06:13');
 assert.equal(panel.style.left,'8px');
 vm.runInContext('detailPointerX=20',ctx);chart.crosshair({paneKind:'price',ohlc:bar(1700000000000,3201)});
 assert.equal(panel.style.left,'auto');assert.equal(panel.style.right,'72px');
 chart.crosshair({paneKind:null,ohlc:null});assert.equal(panel.hidden,true);
 const price=chart.options.formatters.price;
 const fmt=(v,mode='price',surface='priceAxis')=>price(Number(v),{mode,surface,fallback:()=>v});
 assert.equal(fmt('3206.00'),'3206');
 assert.equal(fmt('782.68'),'782.68');
 assert.equal(fmt('3208.10'),'3208.1');
 assert.equal(fmt('4.34'),'4.34');
 assert.equal(fmt('-3.20'),'-3.2');
 assert.equal(fmt('2.00','percent'),'2.00');
 assert.equal(fmt('4.00','price','legend'),'4.00');
 p={...p,drawingPersistence:true,drawingToolbar:false,hostAttribution:true,drawingCommand:{id:'draw-one',action:'hline'}};
 // A native command is consumed once and never repeated on ordinary ticks.
 ctx.window.qihuiUpdate(p);await wait();assert.equal(chart.tool,'hline');assert.equal(chart.toolWrites,1);
 ctx.window.qihuiUpdate(p);await wait();assert.equal(chart.toolWrites,1);
 p={...p,hollow:true};ctx.window.qihuiUpdate(p);await wait();
 assert.equal(chart.config.candles.bodyVisible,false);assert.equal(chart.config.candles.borderVisible,true);
 assert.equal(chart.config.candles.borderUpColor,p.up);assert.equal(chart.config.candles.borderDownColor,p.down);
 assert.equal(builds,1);
 p={...p,hollow:false};ctx.window.qihuiUpdate(p);await wait();
 assert.equal(chart.config.candles.bodyVisible,true);assert.equal(builds,1);
 p={...p,hollow:true,downHollow:false};await ctx.window.qihuiUpdate(p);
 assert.equal(chart.config.candles.bodyUpVisible,false);assert.equal(chart.config.candles.bodyDownVisible,true);assert.equal(builds,1);
 p={...p,hollow:false,downHollow:true};await ctx.window.qihuiUpdate(p);
 assert.equal(chart.config.candles.bodyUpVisible,true);assert.equal(chart.config.candles.bodyDownVisible,false);assert.equal(builds,1);
 p={...p,downHollow:false};await ctx.window.qihuiUpdate(p);assert.equal(chart.config.candles.borderVisible,false);
 p={...p,bars:[p.bars[0],bar(p.bars[1].time,3210)]};
 ctx.window.qihuiUpdate(p);await wait();assert.equal(received.length,1);assert.equal(received[0].close,3210);
 p={...p,bars:[...p.bars,bar(1700001800000,3208)]};
 ctx.window.qihuiUpdate(p);await wait();assert.equal(received.length,2);
 const appearanceWrites=chart.configWrites;
 p={...p,studies:[{id:'brt',title:'BRT',source:'//@version=6\nindicator("BRT")\nplot(close)',placement:'attached'}]};
 ctx.window.qihuiUpdate(p);await wait();assert.equal(chart.handles.length,1);assert.equal(chart.scale,true);assert.equal(builds,1);assert.equal(chart.configWrites,appearanceWrites);
 const retained=chart.handles[0];
 p={...p,studies:p.studies.map(s=>Object.fromEntries(Object.entries(s).reverse()))};
 ctx.window.qihuiUpdate(p);await wait();assert.equal(chart.handles[0],retained);assert.equal(chart.configWrites,appearanceWrites);
 p={...p,studies:[]};ctx.window.qihuiUpdate(p);await wait();assert.equal(chart.handles.length,0);assert.equal(chart.scale,false);
 // OPI uses exact closeInterest; missing and negative values stay null,
 // and an interest-only correction refreshes without a chart rebuild.
 const oi={id:'opi',title:'OPI',source:'',placement:'pane',nativeType:'qihui.opi'};
 p={...p,bars:[{...p.bars[0],closeInterest:120},{...p.bars[1],closeInterest:-1},p.bars[2]],studies:[oi]};
 ctx.window.qihuiUpdate(p);await wait();
 let native=chart.handles[0];
 assert.equal(native.output.series[0].points[0].value,120);
 assert.equal(native.output.series[0].points[1].value,null);
 p={...p,bars:[{...p.bars[0],closeInterest:135},p.bars[1],p.bars[2]]};
 ctx.window.qihuiUpdate(p);await wait();
 assert.equal(native.output.series[0].points[0].value,135);assert.equal(builds,1);
 assert.equal(native.emissions,2); // closed-bar/interest-only fallback remains
 const beforeTick=native.emissions;
 p={...p,bars:[...p.bars.slice(0,-1),{...p.bars.at(-1),close:3212,high:3212,closeInterest:210}]};
 await ctx.window.qihuiUpdate(p);
 assert.equal(native.emissions,beforeTick+1); // onBars, no duplicate fallback
 assert.equal(native.output.series[0].points.at(-1).value,210);
 const beforeAppend=native.emissions;
 p={...p,bars:[...p.bars,{...bar(1700002700000,3213),closeInterest:230}]};
 await ctx.window.qihuiUpdate(p);
 assert.equal(native.emissions,beforeAppend+1);
 assert.equal(native.output.series[0].points.at(-1).value,230);
 p={...p,studies:[]};ctx.window.qihuiUpdate(p);await wait();assert.equal(chart.handles.length,0);
 // VPVR's title and generated id must not cause removal as auto volume.
 for(const type of ['supertrend','average-directional-index','rate-of-change','vpvr'])
   nativeSpecs.set(type,{title:type==='vpvr'?'Visible Range Volume Profile':type,create:()=>({start(){},stop(){},onBars(){}})});
 const newStudies=['supertrend','average-directional-index','rate-of-change','vpvr'].map(type=>({id:type,title:type,source:'',placement:'overlay',nativeType:type,inputJSON:'{"length":12,"rows":24}'}));
 p={...p,studies:newStudies};await ctx.window.qihuiUpdate(p);
 assert.equal(chart.handles.length,4);
 assert.equal(chart.handles.find(h=>h.nativeType==='vpvr').inputs.rows,24);
 assert.equal(chart.handles.find(h=>h.nativeType==='rate-of-change').inputs.length,12);
 const stable=chart.handles.slice();await ctx.window.qihuiUpdate(p);
 assert.ok(stable.every(h=>chart.handles.includes(h)));
 p={...p,studies:[]};await ctx.window.qihuiUpdate(p);assert.equal(chart.handles.length,0);
 for(const action of ['parallelchannel','datepricerange','position','fibretracement','text']){
   p={...p,drawingCommand:{id:'new-'+action,action}};
   await ctx.window.qihuiUpdate(p);assert.equal(chart.tool,action);
 }
 assert.equal(chart.defaults.position.props.showLossSize,false);
 assert.equal(chart.defaults.position.props.showPrices,true);
 p={...p,drawingCommand:{id:'new-cancel',action:'cancel'}};
 await ctx.window.qihuiUpdate(p);assert.equal(chart.tool,null);
 // Verify actual native pivot adapter against real-shaped independent daily
 // and minute fixtures, including a Friday evening trading day spanning Monday.
 const day=(stamp,h,l,c)=>({time:Date.parse(stamp),open:c,high:h,low:l,close:c,volume:100});
 const days=[day('2026-12-02T13:00:00Z',110,90,105),day('2026-12-03T13:00:00Z',120,100,115),day('2026-12-04T13:00:00Z',150,110,145)];
 const minRows=[days[0].time,days[1].time,days[2].time,Date.parse('2026-12-07T01:00:00Z')].map(t=>bar(t,115));
 let output,fetches=0,unsubs=0,onDaily;
 const piv=nativeSpecs.get('qihui.pivot').create();
 piv.start({id:'pivot-test',symbol:'TQ:CZCE.MA701',timeframe:'15',live:true,bars:()=>minRows,
   setStatus(){},emit:o=>{output=o},fetchSeries:async(s,tf,range)=>{
     fetches++;assert.equal(s,'TQ:CZCE.MA701');assert.equal(tf,'1D');assert.ok(range.from<days[0].time);return days;
   },subscribeSeries:(s,tf,cb)=>{onDaily=cb;return ()=>unsubs++}}, {});
 await wait();
 assert.equal(fetches,1);
 const values=()=>output.series[0].points.map(x=>x.value);
 assert.equal(values()[0],null);
 assert.ok(Math.abs(values()[1]-(110+90+105)/3)<1e-8);
 assert.ok(Math.abs(values()[2]-(120+100+115)/3)<1e-8);
 assert.equal(values()[2],values()[3]); // no weekend/calendar reset
 // Correction to the developing day cannot change its own pivot.
 onDaily({...days[2],high:999,close:900});assert.equal(values()[2],values()[3]);
 piv.onBars();await wait();assert.equal(fetches,1);
 piv.stop();assert.equal(unsubs,1);
 const dailyPivot=nativeSpecs.get('qihui.pivot').create();
 dailyPivot.start({id:'pivot-daily',symbol:'TQ:CZCE.MA701',timeframe:'1D',live:true,bars:()=>days,
   setStatus(){},emit:o=>{output=o},fetchSeries(){throw Error('daily chart must not fetch')},subscribeSeries(){throw Error('daily chart must not subscribe')}}, {});
 assert.ok(Math.abs(values()[2]-(120+100+115)/3)<1e-8);
 dailyPivot.stop();
 // Multiple scripts share a single native subscription per resolution.
 const a=[],b=[];
 const unsubA=chart.provider.subscribe(p.symbol,'60',row=>a.push(row));
 const unsubB=chart.provider.subscribe(p.symbol,'1h',row=>b.push(row));
 const opened=messages.filter(m=>m.type==='secondarySubscribe');
 assert.equal(opened.length,1);assert.equal(opened[0].timeframe,'60');
 ctx.window.qihuiSecondaryBars(opened[0].id,[bar(1700003600000,4020)]);
 assert.equal(a[0].close,4020);assert.equal(b[0].close,4020);
 unsubA();assert.equal(messages.filter(m=>m.type==='secondaryUnsubscribe').length,0);
 ctx.window.qihuiUpdate({...p,secondaryHistory:false});await wait();
 assert.equal(messages.filter(m=>m.type==='secondaryUnsubscribe').length,1);
 ctx.window.qihuiSecondaryBars(opened[0].id,[bar(1700003600000,9999)]);
 assert.equal(b.length,1);
 ctx.window.qihuiUpdate(p);await wait();
 const resumed=messages.filter(m=>m.type==='secondarySubscribe').at(-1);
 assert.notEqual(resumed.id,opened[0].id);
 ctx.window.qihuiSecondaryBars(resumed.id,[bar(1700003600000,4030)]);
 assert.equal(b[1].close,4030);assert.equal(a.length,1);
 unsubB();assert.equal(messages.filter(m=>m.type==='secondaryUnsubscribe').length,2);
 // Cross-period requests use their own source and coalesce identical reads.
 const x=chart.provider.getBars(p.symbol,'60',{limit:2});
 const y=chart.provider.getBars(p.symbol,'1h',{limit:2});
 await wait();
 const remote=messages.filter(m=>m.type==='secondaryHistory');
 assert.equal(remote.length,1);assert.equal(remote[0].timeframe,'60');assert.equal(remote[0].symbol,p.symbol);
 ctx.window.qihuiSecondaryHistory(remote[0].id,[bar(1700000000000,4000),bar(1700003600000,4001)],false);
 for(const rows of await Promise.all([x,y]))assert.equal(rows[1].close,4001);
 await assert.rejects(chart.provider.getBars('OTHER','60',{limit:2}),/当前合约/);
 await assert.rejects(chart.provider.getBars(p.symbol,'2M',{limit:2}),/已接入周期/);
 const staleLive=[];
 const staleUnsubscribe=chart.provider.subscribe(p.symbol,'5',row=>staleLive.push(row));
 const staleStream=messages.filter(m=>m.type==='secondarySubscribe').at(-1);
 const pendingSecondary=chart.provider.getBars(p.symbol,'5',{limit:2});
 const cancelledSecondary=assert.rejects(pendingSecondary,/已失效/);
 // Provider tests exercise the transport contract, not the official
 // CachingDataFeed's separate cache/request behavior.
 const oldest=p.bars[0].time,earlier=oldest-900000;
 const overlapping=chart.provider.getBars(p.symbol,p.timeframe,{from:earlier,to:oldest,limit:2});
 await wait();
 let requests=messages.filter(m=>m.type==='history');
 assert.equal(requests.length,1);assert.equal(requests[0].before,oldest);assert.equal(requests[0].count,1);
 ctx.window.qihuiHistory(requests[0].id,[bar(earlier,3199)],false);
 assert.equal((await overlapping).map(b=>b.time).join(','),[earlier,oldest].join(','));
 // Native transport baseline must NOT grow after a historical read.
 assert.equal(vm.runInContext('current.bars[0].time',ctx),oldest);
 const atBoundary=chart.provider.getBars(p.symbol,p.timeframe,{to:earlier,limit:2});
 await wait();requests=messages.filter(m=>m.type==='history');
 assert.equal(requests.length,2);assert.equal(requests[1].before,earlier+1000);
 ctx.window.qihuiHistory(requests[1].id,[bar(earlier-900000,3198),bar(earlier,3199)],false);
 assert.equal((await atBoundary).length,2);
 const older=chart.provider.getBars(p.symbol,p.timeframe,{to:earlier-1800000,limit:1});
 await wait();requests=messages.filter(m=>m.type==='history');
 assert.equal(requests.length,3);assert.equal(requests[2].before,earlier-1800000+1000);
 ctx.window.qihuiHistory(requests[2].id,[bar(earlier-1800000,3197)],false);
 assert.equal((await older)[0].close,3197);
 // A response from the old contract must not populate a new chart, including
 // an intermediate empty snapshot while the new contract loads.
 const stale=chart.provider.getBars(p.symbol,p.timeframe,{to:earlier-2700000,limit:1});
 const rejected=assert.rejects(stale,/已失效/);
 await wait();requests=messages.filter(m=>m.type==='history');
 const q={...p,symbol:'SHFE.ag2702',bars:[],drawingToolbar:false,drawingPersistence:false};
 ctx.window.qihuiUpdate(q);await wait();
 ctx.window.qihuiUpdate({...q,bars:[bar(oldest,5000)]});await wait();
 assert.equal(builds,2);assert.equal(chart.rows[0].close,5000);assert.equal(chart.options.drawings.toolbar,false);
  assert.notEqual(chart.feed,initialFeed);assert.notEqual(chart.feed.store,initialFeed.store);
 ctx.window.qihuiHistory(requests[3].id,[bar(earlier-2700000,3196)],false);
 await rejected;await cancelledSecondary;
 ctx.window.qihuiSecondaryBars(staleStream.id,[bar(oldest,9999)]);assert.equal(staleLive.length,0);staleUnsubscribe();
 assert.equal((await chart.provider.getBars(q.symbol,q.timeframe,{limit:100})).length,1);
 // Official drawings are saved on create/edit/delete/undo and restored per symbol.
 const document={version:1,drawings:[{id:'line1',type:'trendline'}]};
 const live={...p,drawingPersistence:true,drawingDocument:JSON.stringify(document)};
 ctx.window.qihuiUpdate(live);await wait();
 assert.equal(chart.document.drawings[0].id,'line1');
 const previousChart=chart;
 chart.document={version:1,drawings:[{id:'line2'}]};chart.emit('drawing:edited');
 const saved=messages.filter(x=>x.type==='drawings').at(-1);
 assert.equal(saved.symbol,p.symbol);assert.equal(JSON.parse(saved.document).drawings[0].id,'line2');
 ctx.window.qihuiUpdate({...live,timeframe:'30',drawingDocument:saved.document});await wait();
 assert.equal(chart.document.drawings[0].id,'line2');
 const saveCount=messages.filter(x=>x.type==='drawings').length;
 previousChart.emit('drawing:history');assert.equal(messages.filter(x=>x.type==='drawings').length,saveCount);
 ctx.window.qihuiUpdate({...q,bars:[bar(oldest,5000)]});await wait();
 assert.equal(chart.document.drawings.length,0);chart.emit('drawing:created');
 assert.equal(messages.filter(x=>x.type==='drawings').length,saveCount);
 assert.equal(messages.filter(x=>x.type==='error').length,0);
 ctx.window.qihuiAccept({...q,bars:[bar(oldest,5010)]},'probe-ack');await wait();
 assert.equal(messages.filter(x=>x.type==='applied').at(-1).id,'probe-ack');
 assert.equal(messages.filter(x=>x.type==='applied').at(-1).ok,true);
 // Native automatic-depth policy: 200 -> 300 -> 400 ... -> 5000.
 // This mock tests bridge lifecycle and requests; the browser suite tests
 // the actual official Vela setMarket/backfill implementation separately.
 const tape=Array.from({length:5300},(_,i)=>bar(1700000000000+i*300000,3200+i%20));
 const pagePayload={...q,symbol:'CZCE.MA701',timeframe:'5',bars:tape.slice(-200),historyLimit:5000,drawingPersistence:false};
 await ctx.window.qihuiUpdate(pagePayload);
 const pager=chart,baseRequests=messages.filter(m=>m.type==='history').length;
 assert.equal(pager.rows.length,200);
 let responded=baseRequests;
 for(let expected=300;expected<=5000;expected+=100){
   const left=pager.rows[0].time;
   // Previous viewport must actually move toward the older edge.
   pager.events['viewport:changed']({from:pager.rows.at(-20).time,to:pager.rows.at(-1).time});
   pager.events['viewport:changed']({from:left,to:pager.rows[50].time});
   for(let spins=0;spins<20&&pager.rows.length<expected;spins++){
     await wait();
     const pending=messages.filter(m=>m.type==='history');
     for(;responded<pending.length;responded++){
       const m=pending[responded];
       assert.ok(m.before===left||m.before===left+1000);
       ctx.window.qihuiHistory(m.id,tape.filter(b=>b.time<m.before).slice(-m.count),false);
     }
   }
   await wait();
   assert.equal(pager.rows.length,expected);assert.equal(chart,pager);
 }
 assert.equal(responded-baseRequests,48);
 pager.events['viewport:changed']({from:pager.rows.at(-20).time,to:pager.rows.at(-1).time});
 pager.events['viewport:changed']({from:pager.rows[0].time,to:pager.rows[50].time});
 await wait();assert.equal(messages.filter(m=>m.type==='history').length,responded);
 // Exercise the immersive bridge state; only explicit buttons own return.
 const immersive={...pagePayload,symbol:'SHFE.rb2705',historyLimit:0,drawingPersistence:true,
   immersiveNavigation:true,drawingDocument:null,drawingCommand:null};
 await ctx.window.qihuiUpdate(immersive);
 const owner=chart;
 assert.equal(owner.drawingsInteractive,false);
 const backs=()=>messages.filter(m=>m.type==='back').length;
 const backCount=backs();
 const beforeHeldVertical=countSwipes();
 touch('touchstart',[finger(100,220)]);
 await new Promise(r=>setTimeout(r,280));
 touch('touchmove',[finger(100,190)]);
 touch('touchend',[],[finger(100,80)]);
 assert.equal(countSwipes(),beforeHeldVertical,'Held vertical movement must not turn contract page');
 gesture([[5,200],[22,201],[100,201]]);
 gesture([[90,200],[120,201],[190,201]]);
 assert.equal(backs(),backCount,'WebKit never navigates back');
 const canvas={tagName:'CANVAS',style:{touchAction:'none'},getBoundingClientRect(){return {left:0,right:390,top:0,height:622,width:390}}};
 function pointer(type,x,y,id=1){
   let stopped=false;
   const e={type,pointerId:id,pointerType:'touch',target:canvas,clientX:x,clientY:y,
     preventDefault(){},stopImmediatePropagation(){stopped=true}};
   for(const handler of touchHandlers.get(type)||[]){handler(e);if(stopped)break}
   return stopped;
 }
 pointer('pointerdown',100,200);
 assert.equal(pointer('pointermove',105,201),false,'Small horizontal movement reaches Vela without buffering');
 assert.equal(pointer('pointermove',113,201),false,'Horizontal movement is not intercepted');
 assert.equal(pointer('pointermove',115,201),false,'Established pan stays responsive');
 pointer('pointerup',115,201);
 pointer('pointerdown',100,200);
 assert.equal(pointer('pointermove',101,205),false,'Vertical movement is not buffered');
 pointer('pointerup',101,205);
 pointer('pointerdown',100,200);
 pointer('pointerdown',110,210,2);
 assert.equal(pointer('pointermove',105,201),false,'Pinch not buffered');
 pointer('pointerup',105,201);pointer('pointerup',110,210,2);
 const originalSwipes=countSwipes();
 assert.equal(pointer('pointerdown',100,510),true,'No-pane lower quarter owns navigation');
 pointer('pointermove',101,470);pointer('pointerup',101,400);
 assert.equal(countSwipes(),originalSwipes+1);
 assert.equal(messages.filter(m=>m.type==='swipe').at(-1).direction,1);
 pointer('pointerdown',100,510);pointer('pointermove',101,550);pointer('pointerup',101,599);
 assert.equal(messages.filter(m=>m.type==='swipe').at(-1).direction,-1);
 pointer('pointerdown',100,510);pointer('pointermove',140,511);pointer('pointerup',220,511);
 assert.equal(backs(),backCount+1);
 pointer('pointerdown',100,510);pointer('pointerdown',120,510,2);pointer('pointermove',100,400);
 pointer('pointerup',100,400);pointer('pointerup',120,510,2);
 assert.equal(countSwipes(),originalSwipes+2,'Reserved-region pinch never turns pages');
 const panes=[{id:'price',order:0,heightWeight:2},{id:'macd',order:1,heightWeight:1},{id:'roc',order:2,heightWeight:1}];
 owner.panes={supported:true,list:()=>panes,setHeightWeight:(id,w)=>{panes.find(p=>p.id===id).heightWeight=w}};
 assert.equal(pointer('pointerdown',100,290),false,'Main pane preserves Vela input');
 pointer('pointerup',100,290);
 assert.equal(pointer('pointerdown',100,360),true,'First study owns navigation');
 pointer('pointermove',100,330);pointer('pointerup',100,260);
 assert.equal(countSwipes(),originalSwipes+3);
 assert.equal(pointer('pointerdown',100,530),true,'Second study owns navigation');
 pointer('pointermove',100,490);pointer('pointerup',100,430);
 assert.equal(countSwipes(),originalSwipes+4);
 pointer('pointerdown',100,300);
 await new Promise(r=>setTimeout(r,280));
 pointer('pointermove',100,330);pointer('pointerup',100,350);
 assert.equal(countSwipes(),originalSwipes+4,'Held separator drag does not navigate');
 assert.ok(panes[0].heightWeight>2);
 assert.ok(messages.some(m=>m.type==='paneWeights'));
 await ctx.window.qihuiUpdate({...immersive,drawingCommand:{id:'immersive-draw',action:'hline'}});
 assert.equal(owner.drawingsInteractive,true);assert.equal(owner.tool,'hline');
 gesture([[5,200],[30,200],[100,200]]);
 assert.equal(backs(),backCount+1);
 assert.equal(messages.filter(x=>x.type==='drawingInput').at(-1).active,true);
 pointer('pointerdown',100,200);
 assert.equal(pointer('pointermove',105,201),false,'Drawing is not buffered');
 pointer('pointerup',105,201);
 owner.document={version:1,drawings:[{id:'kept-line',type:'hline'}]};
 owner.emit('drawing:created');await wait();
 assert.equal(owner.drawingsInteractive,false);assert.equal(owner.tool,null);
 assert.equal(owner.document.drawings[0].id,'kept-line');
 assert.equal(JSON.parse(messages.filter(m=>m.type==='drawings').at(-1).document).drawings[0].id,'kept-line');
 await ctx.window.qihuiUpdate({...immersive,drawingCommand:{id:'immersive-edit',action:'edit'}});
 assert.equal(owner.drawingsInteractive,true);
 await ctx.window.qihuiUpdate({...immersive,drawingCommand:{id:'immersive-browse',action:'cancel'}});
 assert.equal(owner.drawingsInteractive,false);assert.equal(chart,owner);
 assert.equal(messages.filter(x=>x.type==='drawingInput').at(-1).active,false);
 console.log('Native snapshot provider: tail, append, studies, history overlap, coalescing, stale contract, 5000 depth and immersive gestures passed');
})().catch(e=>{console.error(e);process.exitCode=1});
