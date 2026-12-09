// Runs the EXACT browser globals shipped in the IPA, with the official engine
// port; reference maths are test-only and never shipped to the client.
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const browsers=require(process.env.PLAYWRIGHT_CORE);
const browserName=process.env.VELA_BROWSER||'chromium';
const studies=JSON.parse(fs.readFileSync(process.argv[2],'utf8'));
const bars=Array.from({length:240},(_,i)=>{
  const close=100+i*.13+Math.sin(i/5)*4+Math.cos(i/13)*2;
  const open=close+Math.sin(i/3)*.7;
  return {time:1700000000000+i*900000,open,close,high:Math.max(open,close)+1.1,low:Math.min(open,close)-.9,volume:100+i%17};
});
const close=bars.map(b=>b.close);
const mean=a=>a.reduce((x,y)=>x+y,0)/a.length;
const rolling=(a,n,fn)=>a.map((_,i)=>i<n-1||a.slice(i-n+1,i+1).some(x=>x==null)?null:fn(a.slice(i-n+1,i+1)));
const sma=(a,n)=>rolling(a,n,mean);
const wma=(a,n)=>rolling(a,n,x=>x.reduce((v,e,i)=>v+e*(i+1),0)/(n*(n+1)/2));
const ema=(a,n)=>{let last=null;return a.map(x=>x==null?null:(last=last==null?x:last+(x-last)*2/(n+1)))};
const hma=(a,n)=>{const fast=wma(a,Math.floor(n/2)),slow=wma(a,n);return wma(a.map((_,i)=>fast[i]==null||slow[i]==null?null:2*fast[i]-slow[i]),Math.floor(Math.sqrt(n)))};
const diff=ema(close,12).map((x,i)=>x-ema(close,26)[i]);
const dea=ema(diff,9);
const middle=sma(close,20),dev=rolling(close,20,a=>Math.sqrt(mean(a.map(x=>(x-mean(a))**2))));
let k=50,d=50;const ks=[],ds=[],js=[];
for(let i=0;i<bars.length;i++){
  if(i<8){ks.push(null);ds.push(null);js.push(null);continue}
  const range=bars.slice(i-8,i+1),h=Math.max(...range.map(b=>b.high)),l=Math.min(...range.map(b=>b.low));
  const r=h===l?50:100*(bars[i].close-l)/(h-l);k+=(r-k)/3;d+=(k-d)/3;
  ks.push(k);ds.push(d);js.push(3*k-2*d);
}
const expected={MA20:[sma(close,20)],EMA20:[ema(close,20)],WMA20:[wma(close,20)],HMA20:[hma(close,20)],
  MACD:[diff,dea,diff.map((x,i)=>2*(x-dea[i]))],
  BOLL:[middle,middle.map((x,i)=>x==null?null:x+2*dev[i]),middle.map((x,i)=>x==null?null:x-2*dev[i])],KDJ:[ks,ds,js]};
(async()=>{
  const browser=await browsers[browserName].launch({headless:true});
  console.log('VELA_TEST_BROWSER',browserName);
  try{
    const page=await browser.newPage({viewport:{width:390,height:844}});
    const detailHTML=fs.readFileSync('ChartAssets/Vela/index.html','utf8');
    const detailCSS=detailHTML.match(/<style>([\s\S]*?)<\/style>/)[1];
    const detailBody=detailHTML.match(/<body>([\s\S]*?)<script/)[1];
    await page.setContent('<html><head><style>'+detailCSS+'</style></head><body>'+detailBody+'</body></html>');
    await page.evaluate(()=>{window.nativeEvents=[];window.webkit={messageHandlers:{qihuiVela:{postMessage:m=>window.nativeEvents.push(m)}}}});
    for(const file of ['vela.global.min.js','vela-pinets.global.min.js'])await page.addScriptTag({path:path.resolve('ChartAssets/Vela',file)});
    await page.addScriptTag({path:path.resolve('ChartAssets/Vela/bridge.js')});
    const resizeProbe=await page.evaluate(async({bars,studies})=>{
      const macd=studies.find(s=>s.title==='MACD');
      if(!macd)throw new Error('MACD fixture missing');
      const p={symbol:'CZCE.MA701',timeframe:'15',bars,studies:[macd],tick:1,dark:true,hollow:true,
        up:'#ff0000',down:'#00ff00',background:'#000000',drawingToolbar:false,compactDetail:true,
        drawingPersistence:true,immersiveNavigation:true};
      await window.qihuiUpdate(p);
      const owner=chart,delay=ms=>new Promise(r=>setTimeout(r,ms));
      const original=bars.at(-1), delta={...original,volume:original.volume+1,closeInterest:123};
      window.qihuiAcceptTail([p.symbol,p.timeframe],delta,"tail-probe");
      if(chart!==owner||current.bars.at(-1).volume!==delta.volume||openInterestByTime.get(delta.time)!==123||!window.nativeEvents.some(e=>e.id==="tail-probe"&&e.ok))throw new Error("tail bridge did not apply");
      window.qihuiAcceptTail(["wrong",p.timeframe],delta,"bad-tail-probe");
      if(!window.nativeEvents.some(e=>e.id==="bad-tail-probe"&&!e.ok))throw new Error("tail identity not fenced");
      await window.qihuiUpdate({...p,bars:[...bars.slice(0,-1),original]});
      const deadline=Date.now()+10000;
      while(owner.panes.list().length<2){if(Date.now()>deadline)throw new Error('Resize study pane missing');await delay(25)}
      const surface=[...document.querySelectorAll('#chart canvas')].find(c=>c.style.touchAction==='none');
      if(!surface)throw new Error('Native input canvas missing');
      const box=surface.getBoundingClientRect(),x=box.left+box.width*.4,y=box.top+box.height*.35;
      const weights=()=>owner.panes.list().map(p=>p.heightWeight);
      const pointer=(type,id,x,y)=>surface.dispatchEvent(new PointerEvent(type,{pointerId:id,pointerType:'touch',
        isPrimary:id===1,button:0,buttons:type==='pointerup'?0:1,clientX:x,clientY:y,bubbles:true,cancelable:true}));
      const before=weights();
      pointer('pointerdown',1,x,y);await delay(300);
      pointer('pointermove',1,x,y-75);pointer('pointerup',1,x,y-75);await delay(50);
      const after=weights();
      if(!(after[0]<before[0]&&after[1]>before[1]))throw new Error('Held vertical drag did not resize '+JSON.stringify({before,after}));
      if(Math.abs(before.reduce((a,b)=>a+b,0)-after.reduce((a,b)=>a+b,0))>1e-6||chart!==owner)
        throw new Error('Pane total or chart identity changed');
      pointer('pointerdown',1,x,y);pointer('pointermove',1,x,y+80);pointer('pointerup',1,x,y+80);
      if(JSON.stringify(weights())!==JSON.stringify(after))throw new Error('Quick drag resized panes');
      pointer('pointerdown',1,x,y);await delay(380);pointer('pointermove',1,x+50,y);
      pointer('pointerup',1,x+50,y);
      if(JSON.stringify(weights())!==JSON.stringify(after))throw new Error('Horizontal hold resized panes');
      // Destroy through the production market-switch path before other tests.
      await window.qihuiUpdate({...p,symbol:'CZCE.MA702',studies:[],immersiveNavigation:false});
      return {before,after};
    },{bars,studies});
    console.log('REAL_VELA_HOLD_PANE_RESIZE_OK',JSON.stringify(resizeProbe));
    const firstFrame=await page.evaluate(async bars=>{
      const p={symbol:'CZCE.MA701',timeframe:'15',bars:[],studies:[],tick:1,dark:true,hollow:true,up:'#ff0000',down:'#00ff00',background:'#111111',drawingToolbar:false,compactDetail:true};
      await window.qihuiUpdate(p);
      const start=window.nativeEvents.length;
      await window.qihuiUpdate({...p,bars,viewportProbe:true});
      const range=chart.getVisibleRange();
      const initialProbe=window.nativeEvents.slice(start).find(e=>e.type==='viewport'&&e.source==='initial');
      const host=document.getElementById('chart');
      return {range,initialProbe,config:chart.renderer.getConfig(),hostHeight:host.getBoundingClientRect().height,
        visibleHeight:document.body.getBoundingClientRect().height,overflow:getComputedStyle(document.body).overflow,
        errors:window.nativeEvents.filter(e=>e.type==='error')};
    },bars);
    assert.ok(firstFrame.range&&firstFrame.range.to>firstFrame.range.from,'Real Vela initial snapshot did not create a visible range');
    assert.ok(firstFrame.initialProbe,'Initial actual renderer viewport not reported');
    assert.equal(firstFrame.initialProbe.from,firstFrame.range.from);
    assert.equal(firstFrame.initialProbe.to,firstFrame.range.to);
    assert.deepEqual(firstFrame.errors,[],'Real Vela bridge errors');
    assert.equal(firstFrame.config.layout.background,'#111111');
    assert.equal(firstFrame.config.grid.vertLines.color,'#191919');
    assert.equal(firstFrame.config.grid.horzLines.color,'#191919');
    assert.equal(firstFrame.config.priceScale.borderColor,'#111111');
    assert.equal(firstFrame.config.grid.vertLines.visible,false);
    assert.equal(firstFrame.config.grid.horzLines.visible,true);
    assert.equal(firstFrame.config.priceScale.indicatorValueLabels,false);
    assert.equal(firstFrame.config.priceScale.indicatorNameLabels,false);
    assert.equal(firstFrame.config.priceScale.priceLabel,true);
    assert.equal(firstFrame.config.priceScale.currentPriceLine,true);
    assert.equal(firstFrame.hostHeight-firstFrame.visibleHeight,22);
    assert.equal(firstFrame.overflow,'hidden');
    const inspector=await page.evaluate(()=>{
      const panel=document.getElementById('qihui-ohlc');
      const before=chart.getVisibleRange(),host=document.getElementById('chart');
      const initialHidden=panel.hidden,h0=host.getBoundingClientRect().height;
      const bar={time:1700000000000,open:782.68,high:783.12,low:781.04,close:782.90};
      detailPointerX=360;renderDetailOHLC({paneKind:'price',ohlc:bar});
      const left=panel.getBoundingClientRect(),price=panel.querySelector('[data-value="open"]').textContent,stamp=panel.querySelector('time').textContent;
      const pointer=getComputedStyle(panel).pointerEvents;
      detailPointerX=20;renderDetailOHLC({paneKind:'price',ohlc:bar});
      const right=panel.getBoundingClientRect();
      renderDetailOHLC({paneKind:null,ohlc:null});
      return {initialHidden,finalHidden:panel.hidden,price,stamp,left:left.x,right:right.x,width:left.width,height:left.height,pointer,stable:h0===host.getBoundingClientRect().height&&JSON.stringify(before)===JSON.stringify(chart.getVisibleRange())};
    });
    assert.ok(inspector.initialHidden&&inspector.finalHidden&&inspector.stable);
    assert.equal(inspector.price,'782.68');assert.equal(inspector.stamp,'11/15 06:13');
    assert.ok(inspector.width>=80&&inspector.width<=110&&inspector.height>=110&&inspector.height<=125);
    assert.ok(inspector.right>inspector.left);assert.equal(inspector.pointer,'none');
    const directional=await page.evaluate(async()=>{
      const owner=chart,before=chart.getVisibleRange(),p=current;
      const configs=[];
      for(const hollow of [false,true])for(const downHollow of [false,true]){
        await window.qihuiUpdate({...p,hollow,downHollow});
        const c=chart.renderer.getConfig().candles;
        configs.push({hollow,downHollow,c,unchanged:owner===chart&&JSON.stringify(before)===JSON.stringify(chart.getVisibleRange())});
      }
      await window.qihuiUpdate(p);
      return configs;
    });
    for(const {hollow,downHollow,c,unchanged} of directional){
      assert.equal(c.bodyUpVisible,!hollow);assert.equal(c.bodyDownVisible,!downHollow);
      assert.equal(c.bodyVisible,!(hollow&&downHollow));assert.equal(c.borderVisible,hollow||downHollow);
      assert.ok(unchanged,'Changing candle fill must not replace the chart or viewport');
    }
    console.log('REAL_VELA_DIRECTIONAL_CANDLES_OK');
    console.log('REAL_VELA_FIRST_FRAME_OK',firstFrame.range);
    const axisProbe=await page.evaluate(async bars=>{
      const delay=ms=>new Promise(r=>setTimeout(r,ms));
      const width=()=>parseFloat(getComputedStyle(document.getElementById('chart')).getPropertyValue('--vela-scale-gutter'));
      const until=async(pred,label)=>{
        const deadline=Date.now()+8000;
        while(!pred()){if(Date.now()>deadline)throw new Error(label+' width='+width());await delay(40)}
      };
      const p={...current,studies:[],compactDetail:true,drawingToolbar:false};
      const shifted=(base)=>bars.map(b=>({...b,open:b.open+base,high:b.high+base,low:b.low+base,close:b.close+base}));
      const small={...p,symbol:'CZCE.MA701',tick:1,bars:shifted(3100).map(b=>({...b,open:Math.round(b.open),high:Math.ceil(b.high),low:Math.floor(b.low),close:Math.round(b.close)}))};
      await window.qihuiUpdate({...small,symbol:'CZCE.MA702'});
      await until(()=>width()>=36&&width()<=44,'Four-digit integer price axis still has excess gutter');
      const narrow=width(),owner=chart;
      // Capture actual canvas text geometry, not just configuration. The
      // close label and master-axis tick labels share the same right edge.
      const ops=[],proto=CanvasRenderingContext2D.prototype,fillText=proto.fillText;
      proto.fillText=function(text,x,y,...rest){
        if(this.canvas.closest('.qihui-detail') && /^-?\d+(?:\.\d+)?$/.test(String(text)) &&
           x>=this.canvas.width/devicePixelRatio-narrow-2)
          ops.push({text:String(text),align:this.textAlign,x,right:this.canvas.width/devicePixelRatio-8});
        return fillText.call(this,text,x,y,...rest);
      };
      try{
        await window.qihuiUpdate({...current,hollow:!current.hollow});
        await delay(200);
        await window.qihuiUpdate({...current,hollow:!current.hollow});
        await delay(200);
      }finally{proto.fillText=fillText}
      const lastText=String(current.bars.at(-1).close);
      if(!ops.some(o=>o.text===lastText&&o.align==='right'&&Math.abs(o.x-o.right)<1))
        throw new Error('Last-price chip was not right aligned '+JSON.stringify(ops.slice(-12)));
      if(!ops.some(o=>o.text!==lastText&&o.align==='right'&&Math.abs(o.x-o.right)<1))
        throw new Error('Price ticks were not right aligned '+JSON.stringify(ops.slice(-12)));
      // Reproduce the user's compact MACD/CHOP-sized sub-pane scales:
      // short ordinary tick labels must not reserve hidden crosshair decimals.
      const compactStudies=[
        {id:'compact-osc',title:'Compact oscillator',source:'//@version=6\nindicator("Compact oscillator",overlay=false)\nplot(40*math.sin(bar_index/9),"Osc")',placement:'pane'},
        {id:'compact-chop',title:'Compact CHOP',source:'//@version=6\nindicator("Compact CHOP",overlay=false)\nplot(50+30*math.sin(bar_index/11),"CHOP")\nhline(0)\nhline(100)',placement:'pane'}
      ];
      await window.qihuiUpdate({...current,studies:compactStudies});
      await until(()=>chart.inspect().indicators.filter(i=>compactStudies.some(s=>s.id===i.id)).length===2,'Compact panes missing');
      await delay(500);
      const compactWidth=width();
      if(compactWidth>44)throw new Error('Compact sub-panes reserve excess gutter '+compactWidth);
      await window.qihuiUpdate({...current,studies:[]});
      await until(()=>width()===narrow,'Compact pane removal changed the gutter');
      // A separate study pane uses the same measured gutter; its long signed
      // values must be included rather than clipped by the main price width.
      const sub={id:'wide-axis-study',title:'Wide axis probe',source:'//@version=6\nindicator("Wide axis probe",overlay=false)\nplot(close*100000-900000000,"Probe")',placement:'pane'};
      await window.qihuiUpdate({...current,studies:[sub]});
      await until(()=>width()>narrow,'Long sub-pane axis did not expand the shared gutter');
      const studyWide=width();
      await window.qihuiUpdate({...current,studies:[]});
      await until(()=>width()===narrow,'Shared gutter did not contract after removing study');
      await window.qihuiUpdate({...current,bars:current.bars.map((b,i,a)=>i===a.length-1?{...b,volume:b.volume+1}:b)});
      await delay(200);
      if(width()!==narrow||chart!==owner)throw new Error('Axis/owner jumped on volume-only tick');
      await window.qihuiUpdate({...p,symbol:'SHFE.au2702',tick:.01,bars:shifted(123456789)});
      await until(()=>width()>narrow,'Long fractional prices did not expand the gutter');
      const wide=width();
      await window.qihuiUpdate({...small,symbol:'CZCE.MA703'});
      await until(()=>width()===narrow,'Axis did not contract on next market');
      const restored=width();
      return {narrow,wide,studyWide,compactWidth,restored,errors:window.nativeEvents.filter(e=>e.type==='error')};
    },bars);
    assert.ok(axisProbe.narrow<=44&&axisProbe.compactWidth<=44&&axisProbe.wide>axisProbe.narrow&&axisProbe.studyWide>axisProbe.narrow&&axisProbe.restored===axisProbe.narrow);
    assert.deepEqual(axisProbe.errors,[],'Adaptive axis bridge errors');
    console.log('REAL_VELA_ADAPTIVE_AXIS_OK',axisProbe);
    const brtSource=fs.readFileSync('Experiments/PineTS/fixtures/uptrick-brt.pine','utf8');
    // A quote outage may leave the first chart without mintick. Recovery of
    // exact-symbol metadata must recreate the engine's symbol context once.
    const metaProbe=await page.evaluate(async({bars,brtSource})=>{
      // Observe the real worker output before it is forwarded to Vela's renderer.
      // No changes to the indicator source, inputs, bars, or production engine.
      const original=VelaPinets.PineWorkerEngine.prototype.execute;
      if(typeof original!=='function')throw new Error('Worker execute port unavailable');
      let observed=[],requests=[],inputs=[];
      const originalBars=provider.getBars;
      provider.getBars=async function(ticker,timeframe,range){
        const rows=await originalBars.call(this,ticker,timeframe,range);
        requests.push({ticker,timeframe,range,count:rows.length,first:rows[0]?.time,last:rows.at(-1)?.time});
        return rows;
      };
      VelaPinets.PineWorkerEngine.prototype.execute=function(req,handlers){
        return original.call(this,req,{...handlers,onModel(model){
          const series=model.series.filter(s=>/Band Center|Upper Band|Lower Band/.test(s.title||''));
          const input=Array.isArray(req.market.bars)?req.market.bars:Array.isArray(req.bars)?req.bars:null;
          inputs.push({count:input?.length??null,first:input?.[0]?.time,last:input?.at(-1)?.time,marketKeys:Object.keys(req.market).sort(),
            exact:!!input&&input.length===bars.length&&input.every((b,i)=>['time','open','high','low','close','volume'].every(k=>b[k]===bars[i][k]))});
          observed.push({
            tick:req.market.symbolInfo?.mintick??null,
            center:series.filter(s=>s.title==='Band Center').flatMap(s=>s.points||[]).filter(p=>Number.isFinite(p.value)).length,
            bands:series.filter(s=>/Upper Band|Lower Band/.test(s.title||'')).flatMap(s=>s.points||[]).filter(p=>Number.isFinite(p.value)).length,
            gradients:model.fills.flatMap(f=>f.gradient||[]).filter(g=>g&&Number.isFinite(g.topValue)&&Number.isFinite(g.bottomValue)&&g.topValue!==g.bottomValue).length,
            labels:(model.labels||[]).filter(l=>Number.isFinite(l.y)).length,
            tables:(model.tables||[]).length
          });
          handlers.onModel(model);
        }});
      };
      const p={...current,symbol:'SHFE.au2702',timeframe:'15',bars,
        studies:[{id:'brt-meta-proof',title:'BRT',source:brtSource,placement:'overlay'}],
        tick:null,multiplier:null};
      const wait=async()=>{
        const until=Date.now()+20000;
        while(!observed.some(x=>x.tables>0&&x.center>0)){
          if(Date.now()>until)throw new Error('BRT worker output missing: '+JSON.stringify(observed.slice(-3)));
          await new Promise(r=>setTimeout(r,50));
        }
        return observed.filter(x=>x.tables>0&&x.center>0).at(-1);
      };
      try{
        await window.qihuiUpdate(p);
        const old=chart,missing=await wait();
        const missingRange=chart.getVisibleRange(),missingRequests=requests.slice(),missingInputs=inputs.slice();
        observed=[];requests=[];inputs=[];
        await window.qihuiUpdate({...p,tick:.02,multiplier:1000});
        const recovered=chart,restored=await wait();
        const restoredRange=chart.getVisibleRange(),restoredRequests=requests.slice(),restoredInputs=inputs.slice();
        if(recovered===old)throw new Error('Late metadata did not refresh chart context');
        const info=await provider.getSymbolInfo(p.symbol);
        if(info.mintick!==.02)throw new Error('Wrong late mintick');
        await window.qihuiUpdate(p);
        if(chart!==recovered||current.tick!==.02||current.multiplier!==1000)
          throw new Error('Temporary missing metadata discarded verified exact-symbol values');
        await window.qihuiUpdate({...p,tick:.02,multiplier:1000});
        if(chart!==recovered)throw new Error('Repeated valid metadata rebuilt chart');
        // Independently initialized good context is the control.
        await window.qihuiUpdate({...p,symbol:'GFEX.si2701',tick:5,multiplier:5,studies:[]});
        observed=[];requests=[];inputs=[];
        await window.qihuiUpdate({...p,tick:.02,multiplier:1000});
        const control=await wait();
        return {missing,restored,control,diagnostic:{missingRange,restoredRange,controlRange:chart.getVisibleRange(),missingRequests,restoredRequests,controlRequests:requests.slice(),missingInputs,restoredInputs,controlInputs:inputs.slice()}};
      }finally{VelaPinets.PineWorkerEngine.prototype.execute=original;provider.getBars=originalBars}
    },{bars,brtSource});
    console.log('REAL_VELA_BRT_METADATA_COMPARISON',JSON.stringify(metaProbe));
    assert.equal(metaProbe.restored.tick,.02,'Actual worker did not receive verified mintick');
    assert.ok(metaProbe.restored.bands>0&&metaProbe.restored.gradients>0&&metaProbe.restored.labels>0,
      'BRT band/gradient/signal recovery failed');
    assert.ok(metaProbe.diagnostic.restoredInputs.at(-1)?.exact,
      'Metadata recovery did not feed the complete exact native snapshot to the worker');
    assert.ok(metaProbe.diagnostic.controlInputs.at(-1)?.exact,
      'Clean initialization did not feed the complete exact native snapshot to the worker');
    assert.deepEqual(metaProbe.restored,metaProbe.control,'Late recovery differs from clean initialization');
    // A missing metadata run that still yields all elements is NOT a reproduced
    // defect. Fail the causal proof rather than claiming a successful diagnosis.
    assert.ok(metaProbe.missing.bands<metaProbe.control.bands &&
      metaProbe.missing.gradients<metaProbe.control.gradients &&
      metaProbe.missing.labels<metaProbe.control.labels,
      'Missing mintick did not reproduce the reported BRT failure; investigate further');
    console.log('REAL_VELA_BRT_METADATA_CAUSAL_PROOF_OK');
    const streaming=await page.evaluate(async({bars,brtSource})=>{
      const delay=ms=>new Promise(r=>setTimeout(r,ms));
      const until=async(pred,label)=>{
        const deadline=Date.now()+20000;
        while(!pred()){if(Date.now()>deadline)throw new Error(label);await delay(50)}
      };
      const brt={id:'brt-live-probe',title:'BRT live probe',source:brtSource,placement:'overlay'};
      let p={symbol:'CFFEX.IC2612',timeframe:'15',bars,studies:[brt],tick:.2,dark:true,hollow:true,up:'#ff0000',down:'#00ff00',background:'#111111',drawingToolbar:true};
      await window.qihuiUpdate(p);
      const owner=chart;
      const summary=()=>owner.inspect().indicators.find(i=>i.id===brt.id);
      await until(()=>summary()?.tables>0,'BRT worker did not produce dashboard');
      const handle=owner.indicators().find(i=>i.id===brt.id);
      if(!handle)throw new Error('BRT indicator missing');
      // Look into history to ensure ordinary same-bar live corrections
      // neither rebuild the chart nor drag the user's viewport to latest.
      owner.setVisibleRange({from:bars[60].time,to:bars[130].time});
      await delay(300);
      const before=owner.getVisibleRange();
      let ticks=0;const off=owner.on('bar',()=>ticks++);
      try{
        for(let i=0;i<16;i++){
          const last=p.bars.at(-1),close=last.close+.2;
          p={...p,bars:[...p.bars.slice(0,-1),{...last,close,high:Math.max(last.high,close)}],studies:p.studies.map(s=>Object.fromEntries(Object.entries(s).reverse()))};
          await window.qihuiUpdate(p);
          await delay(125);
          if(chart!==owner||owner.indicators().find(h=>h.id===brt.id)!==handle)throw new Error('BRT handle or chart replaced on ordinary tick');
          if(!summary()||summary().tables<1)throw new Error('BRT scene disappeared on ordinary tick '+i);
        }
        await until(()=>ticks>0,'No live bar notifications');
        const after=owner.getVisibleRange();
        // Exercise actual enable/disable and market switching using Vela handles.
        await window.qihuiUpdate({...p,studies:[]});
        if(owner.indicators().some(i=>i.id===brt.id))throw new Error('BRT disable did not remove handle');
        await window.qihuiUpdate(p);
        await until(()=>summary()?.tables>0,'BRT enable did not restore dashboard');
        const q={...p,symbol:'CFFEX.IF2612',bars:p.bars.map(b=>({...b,open:b.open+100,high:b.high+100,low:b.low+100,close:b.close+100}))};
        await window.qihuiUpdate(q);
        if(chart===owner)throw new Error('New market did not replace chart');
        await until(()=>chart.inspect().indicators.some(i=>i.id===brt.id&&i.tables>0),'BRT did not restore on market switch');
        return {before,after,ticks,errors:window.nativeEvents.filter(e=>e.type==='error')};
      }finally{if(typeof off==='function')off()}
    },{bars,brtSource});
    assert.ok(streaming.ticks>0,'No actual live bars');
    assert.deepEqual(streaming.errors,[],'Live BRT bridge errors');
    assert.ok(Math.abs(streaming.before.from-streaming.after.from)<=900000&&Math.abs(streaming.before.to-streaming.after.to)<=900000,
      'Viewport jumped during same-bar live corrections: '+JSON.stringify(streaming));
    console.log('REAL_VELA_LIVE_BRT_OK',streaming);
    // Reproduce the device report: WMA (main) and MACD (sub-pane) both
    // affected, while bare candles remain steady. Drive the SAME tagged
    // message bridge as the iOS host and vary serialized property order.
    const paneProbe=await page.evaluate(async({bars,studies})=>{
      const delay=ms=>new Promise(r=>setTimeout(r,ms));
      const until=async(pred,label)=>{
        const deadline=Date.now()+20000;
        while(!pred()){if(Date.now()>deadline)throw new Error(label);await delay(20)}
      };
      const wma=studies.find(s=>s.title==='WMA20'),macd=studies.find(s=>s.title==='MACD');
      if(!wma||!macd)throw new Error('Missing generated indicator fixtures');
      let seq=0;
      const send=async p=>{
        const id='pane-test-'+(++seq);
        if(window.qihuiAccept(JSON.parse(JSON.stringify(p)),id)!==true)throw new Error('Native bridge did not accept snapshot');
        let event;
        await until(()=>!!(event=window.nativeEvents.find(e=>e.type==='applied'&&e.id===id)),'Snapshot acknowledgement timeout '+id);
        if(!event.ok)throw new Error(event.message||'Snapshot failed');
      };
      let p={symbol:'CFFEX.IC2612',timeframe:'15',bars,studies:[],tick:.2,dark:true,hollow:true,up:'#ff0000',down:'#00ff00',background:'#111111',drawingToolbar:true};
      // Change market from previous BRT scenario to start clean.
      await send({...p,symbol:'CFFEX.IH2612'});
      p={...p,symbol:'CFFEX.IH2612'};
      const owner=chart;
      const result=[];
      for(const active of [[],[wma],[macd],[wma,macd]]){
        p={...p,studies:active};await send(p);
        await until(()=>active.every(s=>owner.inspect().indicators.some(m=>m.id===s.id)),'Indicator model not ready');
        await delay(250);
        owner.setVisibleRange({from:bars[60].time,to:bars[130].time});await delay(250);
        const before=owner.getVisibleRange();
        const handles=new Map(owner.indicators().map(h=>[h.id,h]));
        const signature=()=>JSON.stringify(owner.inspect().indicators.map(m=>[m.id,m.paneId,m.overlay,m.series]).sort((a,b)=>a[0].localeCompare(b[0])));
        const expected=signature();
        const expectedPanes=owner.inspect().totals.panes;
        let ticks=0;const off=owner.on('bar',()=>ticks++);
        try{
          for(let i=0;i<24;i++){
            const last=p.bars.at(-1),close=last.close+(i%2===0?.2:-.1);
            p={...p,bars:[...p.bars.slice(0,-1),{...last,close,high:Math.max(last.high,close),low:Math.min(last.low,close)}],
              studies:p.studies.map(s=>Object.fromEntries(Object.entries(s).reverse()))};
            await send(p);
            await delay(45);
            if(chart!==owner)throw new Error('Chart recreated on tick '+i);
            if(owner.inspect().totals.panes!==expectedPanes||signature()!==expected)throw new Error('Indicator scene/pane changed on tick '+i+' '+active.map(s=>s.title));
            for(const s of active)if(owner.indicators().find(h=>h.id===s.id)!==handles.get(s.id))throw new Error('Indicator rebuilt on tick '+i+' '+s.title);
            const v=owner.getVisibleRange();
            if(v.from!==before.from||v.to!==before.to)throw new Error('Viewport jumped on tick '+i+' '+active.map(s=>s.title));
          }
          await until(()=>ticks>0,'No actual live updates');
          result.push({studies:active.map(s=>s.title),ticks,panes:expectedPanes,range:before});
        }finally{if(typeof off==='function')off()}
      }
      return {result,errors:window.nativeEvents.filter(e=>e.type==='error')};
    },{bars,studies});
    assert.deepEqual(paneProbe.errors,[],'WMA/MACD bridge errors');
    assert.equal(paneProbe.result.length,4);
    console.log('REAL_VELA_MAIN_SUB_PANE_OK',JSON.stringify(paneProbe.result));
    // Actual pinned renderer: 200-bar first frame, 16 on-demand pages,
    // no chart recreation, no head loss, no additional load beyond 5000.
    const historyProbe=await page.evaluate(async()=>{
      const tape=Array.from({length:5300},(_,i)=>{
        // Real-shaped session gaps, not a continuous wall-clock timeline.
        const time=1700000000000+i*300000+Math.floor(i/20)*3600000;
        const close=3200+i%37;
        return {time,open:close-1,high:close+1,low:close-2,close,volume:100+i%9};
      });
      const delay=ms=>new Promise(r=>setTimeout(r,ms));
      const until=async(pred,label)=>{
        const end=Date.now()+15000;
        while(!pred()){if(Date.now()>end)throw new Error(label);await delay(20)}
      };
      const port=window.webkit.messageHandlers.qihuiVela,original=port.postMessage;
      const requests=[],completions=[];
      port.postMessage=m=>{
        original(m);
        if(m.type==='historyStatus')completions.push(m);
        if(m.type==='history'){
          requests.push(m);
          const rows=tape.filter(b=>b.time<m.before).slice(-m.count);
          setTimeout(()=>window.qihuiHistory(m.id,rows,false),0);
        }
      };
      try{
        const p={...current,symbol:'CZCE.MA709',timeframe:'5',bars:tape.slice(-200),studies:[],
          historyLimit:5000,secondaryHistory:true,drawingPersistence:true,drawingDocument:null,drawingCommand:null};
        await window.qihuiUpdate(p);
        const owner=chart;
        await delay(200);
        if(requests.length!==0)throw new Error('First frame requested history without pan');
        const initial=owner.getVisibleRange();
        if(initial.to!==tape.at(-1).time)throw new Error('Latest candle not framed '+JSON.stringify(initial));
        const levels=[];
        for(let target=300;target<=5000;target+=100){
          const loaded=target-100,start=tape.length-loaded;
          owner.setVisibleRange({from:tape.at(-80).time,to:tape.at(-1).time});
          await until(()=>owner.getVisibleRange()?.from>=tape.at(-100).time,'Pan to recent bars failed');
          owner.setVisibleRange({from:tape[start].time,to:tape[start+60].time});
          await until(()=>completions.some(x=>x.barsLoaded===target&&x.reason==='depth'),'Vela depth '+target+' not reached; '+JSON.stringify(completions.slice(-2)));
          const last=completions.findLast(x=>x.barsLoaded===target);
          if(last.oldestTime!==tape[tape.length-target].time)throw new Error('Wrong oldest candle at '+target);
          if(chart!==owner)throw new Error('Chart rebuilt during history extension');
          if(![tape[start].time,tape[start].time+1000].includes(requests.at(-1)?.before))throw new Error('Wrong native boundary');
          levels.push(target);
          await delay(80);
        }
        const total=requests.length;
        owner.setVisibleRange({from:tape.at(-80).time,to:tape.at(-1).time});await delay(120);
        owner.setVisibleRange({from:tape[tape.length-5000].time,to:tape[tape.length-4940].time});await delay(250);
        if(requests.length!==total)throw new Error('Exceeded 5000 cap');
        return {levels,pages:total,initial,errors:window.nativeEvents.filter(e=>e.type==='error')};
      }finally{port.postMessage=original}
    });
    assert.equal(historyProbe.levels.length,48);
    assert.equal(historyProbe.pages,48);
    assert.deepEqual(historyProbe.errors,[],'Real Vela paging errors');
    console.log('REAL_VELA_5000_PAGING_OK',JSON.stringify(historyProbe));
    // Use the actual renderer input surface, not a fake chart or programmatic zoom.
    const drawingPinch=await page.evaluate(async bars=>{
      const p={...current,symbol:'SHFE.rb2705',timeframe:'15',bars,studies:[],
        drawingPersistence:true,drawingDocument:null,drawingCommand:null,historyLimit:0,
        secondaryHistory:false,immersiveNavigation:true};
      await window.qihuiUpdate(p);
      const owner=chart,delay=ms=>new Promise(r=>setTimeout(r,ms));
      await delay(120);
      const surface=[...document.querySelectorAll('#chart canvas')].find(c=>c.style.touchAction==='none');
      if(!surface)throw new Error('Real Vela data input canvas missing');
      const r=surface.getBoundingClientRect(),x=r.left+r.width*.45,y=r.top+r.height*.45;
      const pointer=(type,id,x,y)=>surface.dispatchEvent(new PointerEvent(type,{
        pointerId:id,pointerType:'touch',isPrimary:id===1,button:0,buttons:type==='pointerup'?0:1,
        clientX:x,clientY:y,bubbles:true,cancelable:true
      }));
      await window.qihuiUpdate({...p,drawingCommand:{id:'pinch-line',action:'hline'}});
      pointer('pointerdown',1,x,y);pointer('pointerup',1,x,y);await delay(120);
      const doc=owner.drawings.toJSON();
      if(doc.drawings.length!==1||owner.drawings.getTool()!=null)
        throw new Error('Real line not completed / tool still armed');
      const before=owner.getVisibleRange();
      // First contact lands directly on the just-created drawing.
      pointer('pointerdown',1,x,y);pointer('pointerdown',2,x+45,y);
      pointer('pointermove',1,x-45,y);pointer('pointermove',2,x+90,y);
      pointer('pointerup',2,x+90,y);pointer('pointerup',1,x-45,y);
      await delay(180);
      const after=owner.getVisibleRange();
      if(!after||after.to-after.from>=before.to-before.from)
        throw new Error('Real drawing blocks pinch: '+JSON.stringify({before,after}));
      if(chart!==owner||owner.drawings.toJSON().drawings.length!==1)
        throw new Error('Drawing lost or chart recreated during pinch');
      await window.qihuiUpdate({...p,drawingCommand:{id:'pinch-edit',action:'edit'}});
      if(owner.renderer.get('drawingsInteractive')!==true)throw new Error('Drawing edit not enabled');
      await window.qihuiUpdate({...p,drawingCommand:{id:'pinch-browse',action:'cancel'}});
      if(owner.renderer.get('drawingsInteractive')!==false)throw new Error('Browse state not restored');
      return {before,after,drawings:doc.drawings.length};
    },bars);
    console.log('REAL_VELA_DRAWING_PINCH_OK',JSON.stringify(drawingPinch));
    // Exercise the newly exposed indicators and drawing actions against the real pinned Vela bundle.
    const extensionProbe=await page.evaluate(async({bars,studies})=>{
      const selected=studies.filter(s=>['pivotPoints','vpvr','adx','roc'].includes(s.id));
      if(selected.length!==4)throw new Error('Native study fixtures missing');
      const DAY=86400000,first=bars[0].time;
      const daily=Array.from({length:10},(_,i)=>({time:first+(i-2)*DAY,open:3200,high:3300+i,low:3100,close:3200+i,volume:1000}));
      const bridge=window.webkit.messageHandlers.qihuiVela;
      const original=bridge.postMessage;
      let reads=0,pivotOutput=null;
      // Observe the actual registered indicator's emitted series without
      // altering its inputs, formula or output passed to the renderer.
      const descriptor=Vela.getNativeIndicator('qihui.pivot');
      if(!descriptor)throw new Error('Pivot descriptor missing');
      Vela.registerNativeIndicator({...descriptor,create(){
        const instance=descriptor.create();
        const start=instance.start.bind(instance);
        instance.start=(ctx,inputs)=>start({...ctx,emit(model){pivotOutput=model;ctx.emit(model)}},inputs);
        return instance;
      }});
      bridge.postMessage=m=>{
        original(m);
        if(m.type==='secondaryHistory'&&m.timeframe==='1D'){
          reads++;
          setTimeout(()=>window.qihuiSecondaryHistory(m.id,daily.filter(b=>b.time<=bars.at(-1).time),false),0);
        }
      };
      const delay=ms=>new Promise(r=>setTimeout(r,ms));
      const until=async(pred,label)=>{
        const deadline=Date.now()+10000;
        while(!pred()){if(Date.now()>deadline)throw new Error(label);await delay(30)}
      };
      try{
        const p={...current,symbol:'SHFE.ag2702',timeframe:'15',bars,secondaryHistory:true,
          studies:selected,historyLimit:0,drawingPersistence:true,drawingDocument:null,drawingCommand:null};
        await window.qihuiUpdate(p);
        await until(()=>selected.every(s=>chart.indicators().some(h=>h.nativeType===s.nativeType)),'Native handles missing');
        const owner=chart;
        const handles=owner.indicators();
        const pivot=handles.find(h=>h.nativeType==='qihui.pivot');
        try {
          await until(()=>reads>0&&owner.inspect().indicators.some(m=>m.id===pivot.id&&m.series.step===7)
            &&pivotOutput?.series?.length===7&&pivotOutput.series.every(s=>s.points.some(point=>Number.isFinite(point.value))),'Real pivot model missing');
        } catch(e) {
          throw new Error(String(e)+' '+JSON.stringify({reads,pivotID:pivot.id,models:owner.inspect().indicators,events:window.nativeEvents.filter(m=>/secondary|error/i.test(m.type)).slice(-15)}));
        }
        const titles=['P','R1','R2','R3','S1','S2','S3'];
        let checked=0;
        for(const [index,title] of titles.entries()){
          const series=pivotOutput.series.find(s=>s.title===title);
          if(!series||series.points.length!==bars.length)throw new Error('Wrong pivot series depth: '+title);
          for(let i=0;i<bars.length;i++){
            const prior=daily.filter(d=>d.time<=bars[i].time).at(-2);
            const actual=series.points[i];
            if(actual.time!==bars[i].time)throw new Error('Pivot time misalignment: '+title);
            if(!prior){if(actual.value!=null)throw new Error('Pivot invented a prior day');continue}
            const h=prior.high,l=prior.low,c=prior.close,mid=(h+l+c)/3;
            const expected=[mid,2*mid-l,mid+h-l,h+2*(mid-l),2*mid-h,mid-h+l,l-2*(h-mid)][index];
            if(!Number.isFinite(actual.value)||Math.abs(actual.value-expected)>1e-8)
              throw new Error('Pivot value mismatch '+JSON.stringify({title,i,actual:actual.value,expected}));
            checked++;
          }
        }
        if(checked!==7*bars.length)throw new Error('Incomplete pivot verification '+checked);
        if(!handles.some(h=>h.nativeType==='vpvr'))throw new Error('VPVR removed by auto-volume cleanup');
        for(const action of ['parallelchannel','datepricerange','position','fibretracement','text']){
          await window.qihuiUpdate({...p,drawingCommand:{id:'extension-'+action,action}});
          if(owner.drawings.getTool()!==action)throw new Error('Drawing tool unavailable: '+action);
        }
        if(owner.drawings.toolDefaults().position.props.showLossSize!==false)throw new Error('Generic quantity label exposed');
        await window.qihuiUpdate({...p,drawingCommand:{id:'extension-cancel',action:'cancel'}});
        if(owner.drawings.getTool()!=null)throw new Error('Drawing cancellation failed');
        await window.qihuiUpdate({...p,studies:[]});
        if(owner.indicators().some(h=>selected.some(s=>s.nativeType===h.nativeType)))throw new Error('Native study disable failed');
        if(chart!==owner)throw new Error('Native feature toggle recreated chart');
        return {reads,checked,count:selected.length,errors:window.nativeEvents.filter(e=>e.type==='error')};
      }finally{bridge.postMessage=original;Vela.registerNativeIndicator(descriptor)}
    },{bars,studies});
    assert.equal(extensionProbe.count,4);
    assert.ok(extensionProbe.reads>0);
    assert.equal(extensionProbe.checked,7*bars.length);
    assert.deepEqual(extensionProbe.errors,[],'Native extension bridge errors');
    console.log('REAL_VELA_NATIVE_EXTENSIONS_OK',extensionProbe);
    const models=await page.evaluate(async({studies,bars})=>{
      const output=[];
      for(const study of studies){
        if(study.nativeType)continue;
        const engine=new VelaPinets.PineEngine();
        const prepared=await engine.prepare(study.source,study.id);
        let session;
        try{
          const model=await new Promise((resolve,reject)=>{
            const timeout=setTimeout(()=>reject(new Error(study.title+' execution timed out')),15000);
            const done=(fn,x)=>{clearTimeout(timeout);fn(x)};
            session=engine.execute({prepared,market:{symbol:'TQ:TEST',timeframe:'15'},bars,getBars:()=>bars,inputs:{},mode:'static'},
              {onModel:m=>done(resolve,m),onError:e=>done(reject,e)});
          });
          output.push({title:study.title,series:model.series.map(s=>({title:s.title,style:s.style,points:s.points}))});
        }finally{session?.stop()}
      }
      return output;
    },{studies,bars});
    for(const model of models){
      assert.ok(model.series.length>0,model.title+' produced no series');
      for(const series of model.series){
        assert.ok(series.points?.some(p=>Number.isFinite(p.value)),model.title+' produced no finite values');
      }
      const ref=expected[model.title];
      if(ref){
        assert.equal(model.series.length,ref.length,model.title+' series count');
        for(let j=0;j<ref.length;j++){
          const actual=model.series[j].points;
          assert.equal(actual.length,bars.length,model.title+' length');
          // Compare the mature window: seeding variants converge, but wrong
          // formulas, period or histogram multiplier do not. KDJ must also
          // preserve its explicit eight-bar warm-up.
          const start=model.title==='KDJ'?0:180;
          for(let i=start;i<bars.length;i++){
            assert.equal(actual[i].time,bars[i].time,model.title+' time '+i);
            const want=ref[j][i],got=actual[i].value;
            if(want==null)assert.equal(got,null,model.title+' warmup '+i);
            else assert.ok(Number.isFinite(got)&&Math.abs(got-want)<1e-3,model.title+' series '+j+' bar '+i+': '+got+' vs '+want);
          }
        }
      }
      if(model.title==='EMA20'){
        const style=model.series[0].style;
        assert.equal(style.lineStyle,'dashed');
        assert.equal(style.width,2.5);
        assert.ok(/^#f1c400(?:ff)?$/i.test(style.color)||/^rgba?\(241,\s*196,\s*0(?:,\s*1(?:\.0+)?)?\)$/i.test(style.color),'EMA color '+style.color);
      }
      console.log('REAL_VELA_PINE_OK',model.title,model.series.length);
    }
    for(const title of Object.keys(expected))assert.ok(models.some(m=>m.title===title),'Missing fixture '+title);
  }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
