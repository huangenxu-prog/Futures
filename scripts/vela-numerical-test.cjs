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
    // Compare the actual bridge predicate against the previous wire-key
    // comparison for typed Swift VelaStudy payloads, including optional
    // missing/null fields, different key order, reordered lists and edits.
    const studyComparisons=await page.evaluate(fixtures=>{
      const legacy=list=>JSON.stringify(list.map(s=>JSON.stringify([
        s.id,s.title,s.source,s.placement,s.inputJSON??null,s.nativeType??null])));
      const copy=list=>list.map(s=>({...s}));
      const variants=[[],fixtures,copy(fixtures),[...fixtures].reverse(),fixtures.slice(1),
        fixtures.map(s=>Object.fromEntries(Object.entries(s).reverse()))];
      for(const field of ['id','title','source','placement','inputJSON','nativeType']){
        for(let i=0;i<fixtures.length;i++){
          const values=field==='inputJSON'||field==='nativeType'?[null,undefined,'','changed']:['','changed'];
          for(const value of values){
            const edited=copy(fixtures);
            edited[i][field]=value;
            variants.push(edited);
          }
        }
      }
      let count=0;
      for(const a of variants)for(const b of variants){
        if(sameStudyList(a,b)!==(legacy(a)===legacy(b)))throw new Error('Study comparison changed');
        count++;
      }
      return count;
    },studies);
    assert.ok(studyComparisons>0);
    console.log('REAL_VELA_STUDY_COMPARISON_OK',studyComparisons);
    const resizeProbe=await page.evaluate(async({bars,studies})=>{
      const macd=studies.find(s=>s.title==='MACD');
      if(!macd)throw new Error('MACD fixture missing');
      const p={symbol:'CZCE.MA701',timeframe:'15',bars,studies:[macd],tick:1,dark:true,hollow:true,
        up:'#ff0000',down:'#00ff00',background:'#000000',drawingToolbar:false,compactDetail:true,
        drawingPersistence:true,immersiveNavigation:true};
      await window.qihuiUpdate(p);
      const owner=chart,delay=ms=>new Promise(r=>setTimeout(r,ms));
      const original=bars.at(-1), delta={...original,openInterest:122,closeInterest:123};
      const live=[];
      const stop=owner.on('bar',bar=>live.push(bar));
      await window.qihuiUpdateTail([p.symbol,p.timeframe],delta);
      const last=live.at(-1);
      if(chart!==owner||last?.volume!==original.volume||
        last.openInterest!==122||last.closeInterest!==123)throw new Error('Interest-only delta did not reach Vela');
      await window.qihuiUpdate({...p,bars:[...bars.slice(0,-1),{...delta,openInterest:124}]});
      if(live.at(-1)?.openInterest!==124)throw new Error('Interest-only snapshot change did not reach Vela');
      stop();
      let rejected=false;
      try{await window.qihuiUpdateTail(["wrong",p.timeframe],delta)}catch(e){rejected=true}
      if(!rejected)throw new Error("tail identity not fenced");
      await window.qihuiUpdate({...p,bars:[...bars.slice(0,-1),original]});
      const deadline=Date.now()+10000;
      while(owner.panes.list().length<2){if(Date.now()>deadline)throw new Error('Resize study pane missing');await delay(25)}
      const surface=[...document.querySelectorAll('#chart canvas')].find(c=>c.style.touchAction==='none');
      if(!surface)throw new Error('Native input canvas missing');
      const box=surface.getBoundingClientRect(),x=box.left+box.width*.4;
      const separator=()=>{
        const host=document.getElementById('chart');
        const lowerInset=parseFloat(getComputedStyle(host).getPropertyValue('--vela-price-pane-bottom'));
        const y=box.bottom-lowerInset;
        if(!Number.isFinite(y)||y<=box.top||y>=box.bottom)throw new Error('Vela separator geometry missing');
        if(document.elementFromPoint(x,y)!==surface)throw new Error('Vela separator is not on the input canvas');
        return y;
      };
      const weights=()=>owner.panes.list().map(p=>p.heightWeight);
      const pointer=(type,id,x,y)=>surface.dispatchEvent(new PointerEvent(type,{pointerId:id,pointerType:'touch',
        isPrimary:id===1,button:0,buttons:type==='pointerup'?0:1,clientX:x,clientY:y,bubbles:true,cancelable:true}));
      if(owner.renderer.get('paneResize')!==true)throw new Error('Official pane resizing disabled');
      const before=weights(),y=separator();
      const eventStart=window.nativeEvents.length;
      pointer('pointerdown',1,x,y);
      pointer('pointermove',1,x,y-110);pointer('pointerup',1,x,y-110);await delay(50);
      const after=weights();
      if(!(after[0]<before[0]&&after[1]>before[1]))throw new Error('Native immediate drag did not resize '+JSON.stringify({before,after}));
      const events=window.nativeEvents.slice(eventStart);
      if(events.some(e=>e.type==='swipe'))throw new Error('Native resize also paged contract');
      // The owner explicitly retired the custom swipe arbiter. Assert its
      // absence rather than invoking an API that must no longer exist.
      if(typeof window.qihuiNativeSwipe!=='undefined')throw new Error('Retired swipe arbiter was restored');
      const saved=events.filter(e=>e.type==='paneWeights').at(-1);
      if(JSON.stringify(saved?.weights)!==JSON.stringify(after))throw new Error('Native weights were not persisted');
      if(Math.abs(before.reduce((a,b)=>a+b,0)-after.reduce((a,b)=>a+b,0))>1e-6||chart!==owner)
        throw new Error('Pane total or chart identity changed');
      const resizedY=separator();
      if(Math.abs(resizedY-(y-110))>2)throw new Error('Rendered separator did not follow the drag');
      pointer('pointerdown',1,x,resizedY);pointer('pointermove',1,x,resizedY+110);pointer('pointerup',1,x,resizedY+110);
      if(weights().some((w,i)=>Math.abs(w-before[i])>1e-6))throw new Error('Reverse native resize failed');
      if(window.nativeEvents.slice(eventStart).some(e=>e.type==='swipe'))throw new Error('Reverse resize also paged contract');
      const dataY=box.top+(separator()-box.top)*.5;
      pointer('pointerdown',1,x,dataY);pointer('pointermove',1,x,dataY-65);pointer('pointerup',1,x,dataY-65);
      // A native chart contact is not a pane resize and must not emit the
      // removed bridge's synthetic contract-page event. Actual native app
      // navigation is independently covered by the device UI regression.
      if(weights().some((w,i)=>Math.abs(w-before[i])>1e-6))throw new Error('Data-region drag resized panes');
      if(window.nativeEvents.slice(eventStart).some(e=>e.type==='swipe'))throw new Error('Chart contact emitted retired synthetic swipe');
      if(chart!==owner||owner.market.symbol!=='TQ:'+p.symbol)throw new Error('Chart contact changed market ownership');
      const restoredY=separator();
      pointer('pointerdown',1,x,restoredY);await delay(380);pointer('pointermove',1,x+50,restoredY);
      pointer('pointerup',1,x+50,restoredY);
      if(weights().some((w,i)=>Math.abs(w-before[i])>1e-6))throw new Error('Horizontal hold resized panes');
      // The host submits an empty window while requesting the new period.
      // The first nonempty frame must switch the existing chart to that market.
      const periodBars=bars.map((bar,i)=>({...bar,time:bars[0].time+i*1800000,
        open:bar.open+500,high:bar.high+500,low:bar.low+500,close:bar.close+500}));
      const next={...p,timeframe:'30',bars:periodBars};
      await window.qihuiUpdate({...next,bars:[]});
      await window.qihuiUpdate(next);
      if(chart!==owner||owner.market.timeframe!=='30')throw new Error('Period switch recreated Vela');
      let oldPeriodRejected=false;
      try{await window.qihuiUpdateTail([p.symbol,p.timeframe],delta)}catch{oldPeriodRejected=true}
      if(!oldPeriodRejected)throw new Error('Old-period update was accepted');
      const received=[];
      const off=owner.on('bar',bar=>received.push(bar));
      await window.qihuiUpdateTail([next.symbol,next.timeframe],{...periodBars.at(-1),closeInterest:321});
      off();
      if(received.at(-1)?.close!==periodBars.at(-1).close||received.at(-1)?.closeInterest!==321)
        throw new Error('New period did not receive its authoritative tail');
      const contract={...p,symbol:'CZCE.MA702',bars:periodBars,tick:.5,
        studies:[],immersiveNavigation:false};
      await window.qihuiUpdate(contract);
      if(chart!==owner||owner.market.symbol!=='TQ:'+contract.symbol)
        throw new Error('Contract switch recreated the Vela instance');
      const facts=await owner.data.symbolInfo('TQ:'+contract.symbol);
      if(facts?.mintick!==.5)throw new Error('New contract inherited old tick size');
      const switched=[];
      const stopSwitched=owner.on('bar',bar=>switched.push(bar));
      await window.qihuiUpdateTail([contract.symbol,contract.timeframe],{...periodBars.at(-1),openInterest:456});
      stopSwitched();
      if(switched.at(-1)?.openInterest!==456)throw new Error('New contract tail was not delivered');
      return {before,after,periodReused:true,contractReused:true};
    },{bars,studies});
    console.log('REAL_VELA_NATIVE_PANE_RESIZE_OK',JSON.stringify(resizeProbe));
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
    // Installed 3.642.1 (5595d300): quietGridColor mixes #111111 with white by 2%.
    // Keep the exact shipped color, not the older, brighter fixture.
    assert.equal(firstFrame.config.grid.vertLines.color,'#161616');
    assert.equal(firstFrame.config.grid.horzLines.color,'#161616');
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
        const q={...p,symbol:'CFFEX.IF2612',tick:.4,
          bars:p.bars.map(b=>({...b,open:b.open+100,high:b.high+100,low:b.low+100,close:b.close+100}))};
        const execute=VelaPinets.PineWorkerEngine.prototype.execute;
        let renderedNewMarket=false;
        VelaPinets.PineWorkerEngine.prototype.execute=function(req,handlers){
          return execute.call(this,req,{...handlers,onModel(model){
            const input=Array.isArray(req.market.bars)?req.market.bars:req.bars;
            if(req.market.symbolInfo?.mintick===q.tick&&input?.length===q.bars.length&&
              input.every((bar,i)=>['time','open','high','low','close','volume'].every(k=>bar[k]===q.bars[i][k]))&&
              model.tables.length>0)renderedNewMarket=true;
            handlers.onModel(model);
          }});
        };
        try{
          await window.qihuiUpdate(q);
          if(chart!==owner||owner.market.symbol!=='TQ:'+q.symbol)throw new Error('BRT market switch did not reuse the chart');
          await until(()=>renderedNewMarket&&summary()?.tables>0,'BRT did not render the new market bars and tick size');
        }finally{VelaPinets.PineWorkerEngine.prototype.execute=execute}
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
      const send=p=>window.qihuiUpdate(JSON.parse(JSON.stringify(p)));
      let p={symbol:'CFFEX.IC2612',timeframe:'15',bars,studies:[],tick:.2,dark:true,hollow:true,up:'#ff0000',down:'#00ff00',background:'#111111',drawingToolbar:true};
      // Change market from previous BRT scenario to start clean.
      await send({...p,symbol:'CFFEX.IH2612'});
      p={...p,symbol:'CFFEX.IH2612'};
      const owner=chart;
      const result=[];
      for(const active of [[],[wma],[macd],[wma,macd]]){
        p={...p,studies:active};await send(p);
        await until(()=>active.every(s=>owner.inspect().indicators.some(m=>m.id===owner.indicators().find(h=>h.nativeType===s.nativeType)?.id)),'Indicator model not ready');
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
            for(const [id,handle] of handles)if(owner.indicators().find(h=>h.id===id)!==handle)throw new Error('Indicator rebuilt on tick '+i+' '+s.title);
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
    // Installed 3.642.1 / owner 2026-12-17: one 1500-bar SDK window,
    // visible last 200, native pan within it; no network backfill or expansion.
    // Exercise actual Vela and Pine worker, not the obsolete qihuiHistory port.
    const historyProbe=await page.evaluate(async()=>{
      const tape=Array.from({length:1500},(_,i)=>{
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
      const originalExecute=VelaPinets.PineWorkerEngine.prototype.execute;
      const originalBars=provider.getBars;
      const requests=[],nativeHistory=[],inputs=[];
      port.postMessage=m=>{original(m);if(m.type==='history'||m.type==='historyStatus')nativeHistory.push(m)};
      provider.getBars=async function(ticker,timeframe,range){
        const rows=await originalBars.call(this,ticker,timeframe,range);
        requests.push({ticker,timeframe,range,count:rows.length});
        if(rows.some(row=>!tape.some(b=>b.time===row.time&&b.close===row.close)))
          throw new Error('Provider returned a bar outside the SDK snapshot');
        return rows;
      };
      VelaPinets.PineWorkerEngine.prototype.execute=function(req,handlers){
        return originalExecute.call(this,req,{...handlers,onModel(model){
          const rows=Array.isArray(req.market.bars)?req.market.bars:Array.isArray(req.bars)?req.bars:null;
          if(model.series.some(s=>s.title==='SDK close'))
            inputs.push({count:rows?.length??null,exact:!!rows&&rows.length===tape.length&&rows.every((r,i)=>['time','open','high','low','close','volume'].every(k=>r[k]===tape[i][k]))});
          handlers.onModel(model);
        }});
      };
      try{
        const p={...current,symbol:'CZCE.MA709',timeframe:'5',sourceKey:'fixed-window-fixture',bars:tape,
          initialVisibleBars:200,rememberLiveZoom:false,studies:[{id:'sdk-window-probe',title:'SDK window',source:'//@version=6\nindicator("SDK window", overlay=true)\nplot(close, title="SDK close")',placement:'overlay'}],
          drawingPersistence:false,drawingDocument:null,drawingCommand:null};
        await window.qihuiUpdate(p);
        const owner=chart;
        await owner.historyComplete();
        await until(()=>inputs.some(x=>x.exact),'Pine worker did not receive exact 1500 SDK bars: '+JSON.stringify(inputs));
        // NativeRenderer reports ceil(left)/floor(right) of floating logical
        // viewport coordinates, allowing at most one edge bar of rounding.
        const matchesRange=(r,first,last)=>{
          const a=tape.findIndex(b=>b.time===r?.from),b=tape.findIndex(b=>b.time===r?.to);
          return a>=0&&b>=0&&Math.abs(a-first)<=1&&Math.abs(b-last)<=1;
        };
        const initial=owner.getVisibleRange();
        if(!matchesRange(initial,1300,1499)||initial.to!==tape.at(-1).time)
          throw new Error('Expected latest 200 bars: '+JSON.stringify(initial));
        const levels=[];
        for(const i of [1300,800,400,0,1300,0]){
          owner.setVisibleRange({from:tape[i].time,to:tape[i+199].time});
          await until(()=>matchesRange(owner.getVisibleRange(),i,i+199),'Pan within SDK window failed at '+i);
          if(chart!==owner||current.bars.length!==1500)throw new Error('Chart rebuilt or SDK window changed on pan');
          levels.push(i);
          await delay(80);
        }
        const before=tape[0].time;
        const older=await originalBars.call(provider,p.symbol,p.timeframe,{to:before-1,limit:1500});
        if(older.length!==0)throw new Error('Provider returned unavailable older bars');
        if(nativeHistory.length!==0)throw new Error('Native history expansion requested: '+JSON.stringify(nativeHistory));
        if(requests.some(r=>r.ticker!==p.symbol||r.timeframe!==p.timeframe))throw new Error('Unexpected source identity');
        return {levels,initial,inputs,requests:requests.length,nativeHistory:nativeHistory.length,errors:window.nativeEvents.filter(e=>e.type==='error')};
      }finally{port.postMessage=original;provider.getBars=originalBars;VelaPinets.PineWorkerEngine.prototype.execute=originalExecute}
    });
    assert.deepEqual(historyProbe.levels,[1300,800,400,0,1300,0]);
    assert.ok(historyProbe.requests>0);
    assert.ok(historyProbe.inputs.some(x=>x.count===1500&&x.exact));
    assert.equal(historyProbe.nativeHistory,0);
    assert.deepEqual(historyProbe.errors,[],'Real Vela fixed-window errors');
    console.log('REAL_VELA_FIXED_SDK_WINDOW_OK',JSON.stringify(historyProbe));
    // Use the actual renderer input surface, not a fake chart or programmatic zoom.
    const drawingPinch=await page.evaluate(async bars=>{
      const p={...current,symbol:'SHFE.rb2705',timeframe:'15',bars,studies:[],
        drawingPersistence:true,drawingDocument:null,drawingCommand:null,historyLimit:0,
        immersiveNavigation:true};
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
    // Isolate repeated pinch direction from iOS XCTest/WebView touch delivery.
    // Synthetic browser PointerEvents exercise the actual shipped Vela input
    // controller, not UIKit and not a replacement zoom algorithm.
    const repeatedPinch=await page.evaluate(async bars=>{
      const p={...current,symbol:'SHFE.cu2702',timeframe:'15',bars,studies:[],
        drawingPersistence:false,drawingDocument:null,drawingCommand:null,historyLimit:0,
        immersiveNavigation:true};
      await window.qihuiUpdate(p);
      const owner=chart,delay=ms=>new Promise(r=>setTimeout(r,ms));
      await owner.historyComplete();
      await delay(120);
      const surface=[...document.querySelectorAll('#chart canvas')].find(c=>c.style.touchAction==='none');
      if(!surface)throw new Error('Repeated pinch: native input canvas missing');
      const r=surface.getBoundingClientRect(),x=r.left+r.width*.4,y=r.top+r.height*.4;
      const near=25,far=50;
      const pointer=(type,id,px)=>surface.dispatchEvent(new PointerEvent(type,{
        pointerId:id,pointerType:'touch',isPrimary:id===1,button:0,buttons:type==='pointerup'?0:1,
        clientX:px,clientY:y,bubbles:true,cancelable:true
      }));
      const measurements=[];
      const span=range=>range.to-range.from;
      for(const [start,end] of [[near,far],[far,near],[near,far],[far,near]]){
        const before=owner.getVisibleRange();
        if(!before||span(before)<=0)throw new Error('Repeated pinch: initial viewport missing');
        if([x-start,x+start].some(px=>document.elementFromPoint(px,y)!==surface))
          throw new Error('Repeated pinch: contacts not on native plot');
        pointer('pointerdown',1,x-start);pointer('pointerdown',2,x+start);
        pointer('pointermove',1,x-end);pointer('pointermove',2,x+end);
        pointer('pointerup',2,x+end);pointer('pointerup',1,x-end);
        await delay(180);
        const after=owner.getVisibleRange();
        const direction=end>start?'in':'out';
        if(!after||!(end>start?span(after)<span(before):span(after)>span(before)))
          throw new Error('Repeated pinch direction failed: '+JSON.stringify({direction,before,after,measurements}));
        if(chart!==owner||owner.market.symbol!=='TQ:'+p.symbol)
          throw new Error('Repeated pinch changed chart ownership');
        measurements.push({direction,before:span(before),after:span(after)});
      }
      return measurements;
    },bars);
    assert.deepEqual(repeatedPinch.map(m=>m.direction),['in','out','in','out']);
    console.log('REAL_VELA_REPEATED_PINCH_OK',JSON.stringify(repeatedPinch));
    // Official native integration only; do not reimplement upstream algorithms.
    const nativeProbe=await page.evaluate(async({bars,studies:fixtures})=>{
      const p={...current,symbol:'SHFE.ag2702',timeframe:'15',bars,studies:fixtures,historyLimit:0,drawingPersistence:false,drawingCommand:null};
      const waitForNative=async owner=>{
        const deadline=Date.now()+15000;
        while(fixtures.some(s=>!studies.has(s.id)||!owner.inspect().indicators.some(m=>m.id===studies.get(s.id).handle.id))){
          if(Date.now()>deadline)throw Error('Native indicator integration missing');
          await new Promise(r=>setTimeout(r,30));
        }
      };
      const execute=VelaPinets.PineWorkerEngine.prototype.execute;
      let pineExecutions=0;
      VelaPinets.PineWorkerEngine.prototype.execute=function(...args){
        pineExecutions++;
        return execute.apply(this,args);
      };
      let count;
      try{
        await window.qihuiUpdate(p);
        const reused=chart;
        await waitForNative(reused);
        if(reused.indicators().some(h=>h.language==='pine'))throw Error('Pine indicator survived the native-only switch');

        // A new geometry configuration forces a fresh owner. It must still
        // lazily omit the Pine engine when all requested indicators are native.
        const fresh={...p,drawingToolbar:p.drawingToolbar===false};
        await window.qihuiUpdate({...fresh,bars:[]});
        await window.qihuiUpdate(fresh);
        const owner=chart;
        if(owner===reused)throw Error('Fresh native probe did not mount a new chart');
        await waitForNative(owner);
        if(pineOwners.has(owner)||pineExecutions!==0)throw Error('Native indicators invoked Pine initialization or execution');
        if(fixtures.some(s=>!s.nativeType||s.source))throw Error('Built-in script route remained');
        count=studies.size;
        await window.qihuiUpdate({...fresh,studies:[]});
        if(studies.size!==0||chart!==owner)throw Error('Native indicator removal failed');
        if(owner.presentNativeIndicators().includes('volume'))throw Error('Unselected volume remained');
        const vol={id:'volume-native-toggle',title:'VOL',nativeType:'volume',placement:'attached',inputJSON:JSON.stringify({upColor:'#123456',downColor:'#654321',heightPct:25})};
        // Fresh chart with no selected indicators: the official opt-out must
        // prevent both immediate and deferred volume auto-creation.
        const blank={...fresh,studies:[],drawingToolbar:fresh.drawingToolbar===false};
        await window.qihuiUpdate({...blank,bars:[]});
        await window.qihuiUpdate(blank);
        const volumeOwner=chart;
        if(volumeOwner===owner)throw Error('Volume probe did not create a fresh chart');
        await volumeOwner.historyComplete();
        await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(()=>requestAnimationFrame(r))));
        if(volumeOwner.presentNativeIndicators().includes('volume')||volumeOwner.pendingNativeIndicators().includes('volume'))throw Error('Unselected native volume was auto-created');
        await window.qihuiUpdate({...blank,studies:[vol]});
        const selected=studies.get(vol.id)?.handle;
        if(!selected||volumeOwner.presentNativeIndicators().filter(type=>type==='volume').length!==1)throw Error('Explicit native volume selection failed');
        await window.qihuiUpdate({...blank,studies:[vol]});
        if(studies.get(vol.id)?.handle!==selected)throw Error('Identical native volume selection recreated the handle');
        await window.qihuiUpdate({...blank,studies:[]});
        if(volumeOwner.presentNativeIndicators().includes('volume'))throw Error('Explicit native volume removal failed');
        await window.qihuiUpdate({...blank,studies:[vol]});
        if(volumeOwner.presentNativeIndicators().filter(type=>type==='volume').length!==1)throw Error('Native volume could not be reselected');
      }finally{VelaPinets.PineWorkerEngine.prototype.execute=execute}
      return {count};
    },{bars,studies});
    assert.equal(nativeProbe.count,studies.length);
    console.log('REAL_VELA_NATIVE_INTEGRATION_OK',nativeProbe);
    // Native double-tap intent and real study replacement: no data reload,
    // no maximization, no change to the other pane or its height.
    const cycleProbe=await page.evaluate(async({bars,studies:fixtures})=>{
      const main=fixtures.find(s=>s.id==='boll'),macd=fixtures.find(s=>s.id==='macd'),
        rsi=fixtures.find(s=>s.id==='rsi'),atr=fixtures.find(s=>s.id==='atr'),vol=fixtures.find(s=>s.id==='volume');
      if(!main||!macd||!rsi||!atr||!vol)throw Error('Cycle fixture missing');
      const p={symbol:'DCE.p2703',timeframe:'15',bars,studies:[main,vol,macd,rsi],tick:2,
        dark:true,up:'#ff0000',down:'#00ff00',background:'#111111',drawingToolbar:false,
        compactDetail:true,immersiveNavigation:true,indicatorCycleEnabled:true,
        detailGesturePaging:true,paneWeights:[4,2,1]};
      await window.qihuiUpdate(p);
      const owner=chart,delay=ms=>new Promise(r=>setTimeout(r,ms));
      const waitFor=async(predicate,label)=>{
        const deadline=Date.now()+10000;
        while(!predicate()){if(Date.now()>deadline)throw Error(label);await delay(25)}
      };
      const panes=()=>owner.panes.list().slice().sort((a,b)=>a.order-b.order);
      const paneHandle=(id)=>studies.get(id)?.handle;
      const holder=(id)=>panes().find(p=>p.indicators.some(i=>i.id===paneHandle(id)?.id));
      await waitFor(()=>panes().length===3&&holder('macd')&&holder('rsi')&&holder('boll'), 'Initial cycle panes missing');
      await waitFor(()=>panes().every((p,i)=>p.heightWeight===[4,2,1][i]),'Initial cycle weights missing');
      const range=JSON.stringify(owner.getVisibleRange()),rsiHandle=paneHandle('rsi'),volHandle=paneHandle('volume');
      const surface=[...document.querySelectorAll('#chart canvas')].find(c=>c.style.touchAction==='none');
      if(!surface)throw Error('Native input canvas missing');
      const box=surface.getBoundingClientRect(),x=box.left+box.width*.4;
      const tap=async(y)=>{
        const send=type=>surface.dispatchEvent(new PointerEvent(type,{pointerId:1,pointerType:'touch',isPrimary:true,
          button:0,buttons:type==='pointerup'?0:1,clientX:x,clientY:y,bubbles:true,cancelable:true}));
        send('pointerdown');send('pointerup');await delay(30);
        send('pointerdown');send('pointerup');await delay(30);
      };
      const start=window.nativeEvents.length;
      await tap(box.top+box.height*.25);
      let events=window.nativeEvents.slice(start).filter(e=>e.type==='indicatorCycle');
      if(events.length!==1||events[0].id!=='boll')throw Error('Main double tap routed incorrectly '+JSON.stringify(events));
      await delay(360);
      const lowerInset=parseFloat(getComputedStyle(document.getElementById('chart')).getPropertyValue('--vela-price-pane-bottom'));
      const div=box.bottom-lowerInset;
      const y=div+(box.bottom-div)*.35;
      await tap(y);
      events=window.nativeEvents.slice(start).filter(e=>e.type==='indicatorCycle');
      if(events.length!==2||events[1].id!=='macd')throw Error('Sub double tap routed incorrectly '+JSON.stringify(events));
      if(panes().some(p=>p.maximized)||window.nativeEvents.slice(start).some(e=>e.type==='contractPage'))throw Error('Cycle maximized or paged contract');
      // Mirror the Swift-approved visible slot replacement using real bridge.
      await window.qihuiUpdate({...p,studies:[main,vol,atr,rsi]});
      await waitFor(()=>panes().length===3&&holder('atr')?.order===1&&holder('rsi')?.order===2
        &&panes().every((p,i)=>p.heightWeight===[4,2,1][i]),'Replacement did not preserve order and weights');
      if(chart!==owner||paneHandle('rsi')!==rsiHandle||paneHandle('volume')!==volHandle||studies.has('macd')||JSON.stringify(owner.getVisibleRange())!==range)
        throw Error('Replacement rebuilt chart, disturbed peer pane, or moved viewport');
      // The second slot must send its own ID, independently of the first.
      await delay(360);
      const latestBox=surface.getBoundingClientRect(),latestDiv=latestBox.bottom-
        parseFloat(getComputedStyle(document.getElementById('chart')).getPropertyValue('--vela-price-pane-bottom'));
      await tap(latestDiv+(latestBox.bottom-latestDiv)*.82);
      events=window.nativeEvents.slice(start).filter(e=>e.type==='indicatorCycle');
      if(events.length!==3||events[2].id!=='rsi')throw Error('Second sub pane routed incorrectly '+JSON.stringify(events));
      const atrHandle=paneHandle('atr');
      const custom={id:'cycle-tsi',title:'TSI',placement:'pane',
        source:'//@version=6\nindicator("TSI",overlay=false)\nplot(ta.correlation(close,bar_index,14))'};
      await window.qihuiUpdate({...p,studies:[main,vol,atr,custom]});
      await waitFor(()=>panes().length===3&&holder('cycle-tsi')?.order===2&&holder('atr')?.order===1
        &&panes().every((p,i)=>p.heightWeight===[4,2,1][i]),'Pine replacement did not preserve slots');
      if(paneHandle('atr')!==atrHandle||paneHandle('volume')!==volHandle||chart!==owner||
          window.nativeEvents.slice(start).some(e=>e.type==='error'))throw Error('Pine slot replacement disturbed peers or failed');
      // Price-axis navigation uses the existing Vela pointer controller.
      await window.qihuiUpdate({...p,studies:[main,vol,atr,custom],sourceKey:'axis-trade-fixture'});
      const axisBox=surface.getBoundingClientRect();
      const axisX=axisBox.right-8,axisY=axisBox.top+axisBox.height*.32;
      const dragAxis=(sx,dx,dy)=>{
        const emit=(type,x,y)=>surface.dispatchEvent(new PointerEvent(type,{pointerId:1,pointerType:'touch',isPrimary:true,
          button:0,buttons:type==='pointerup'?0:1,clientX:x,clientY:y,bubbles:true,cancelable:true}));
        emit('pointerdown',sx,axisY);
        emit('pointermove',sx+dx/2,axisY+dy/2);
        emit('pointerup',sx+dx,axisY+dy);
      };
      const tradeStart=window.nativeEvents.length;
      dragAxis(axisX,-70,0);dragAxis(axisX,-25,0);dragAxis(axisX,6,0);
      dragAxis(axisX,-30,-60);dragAxis(axisBox.left+axisBox.width*.5,-70,0);
      const tradeEvents=window.nativeEvents.slice(tradeStart).filter(e=>e.type==='tradeEntry');
      const pageEvents=window.nativeEvents.slice(tradeStart).filter(e=>e.type==='contractPage');
      if(tradeEvents.length!==1||tradeEvents[0].symbol!==p.symbol||tradeEvents[0].timeframe!==p.timeframe||
          tradeEvents[0].sourceKey!=='axis-trade-fixture'||pageEvents.length!==1||pageEvents[0].direction!==1)
        throw Error('Price-axis navigation routed incorrectly '+JSON.stringify({tradeEvents,pageEvents}));
      await window.qihuiUpdate({...p,studies:[main,vol,atr,custom],sourceKey:'axis-trade-fixture',detailGesturePaging:false});
      const optOut=window.nativeEvents.length;
      dragAxis(axisX,-70,0);
      if(window.nativeEvents.slice(optOut).some(e=>e.type==='tradeEntry'||e.type==='contractPage'))throw Error('Trade entry leaked into non-detail chart');
      // Opt-out restores original renderer maximize, e.g. separate chart preview.
      await window.qihuiUpdate({...p,studies:[main,vol,atr,custom],sourceKey:'axis-trade-fixture',indicatorCycleEnabled:false,detailGesturePaging:false});
      await delay(360);await tap(box.top+box.height*.25);
      if(!panes().some(p=>p.kind==='price'&&p.maximized))throw Error('Non-detail double tap no longer maximizes');
      return {events:events.map(e=>e.id),weights:[4,2,1]};
    },{bars,studies});
    console.log('REAL_VELA_INDICATOR_CYCLE_OK',cycleProbe);
    // User's 30fps iPhone recording showed the old pane being removed for a
    // painted frame, followed by an empty new pane. Test through the official
    // browser rendering scheduler, not just the eventual pane list.
    const frameProbe=await page.evaluate(async()=>{
      const data=Array.from({length:1500},(_,i)=>{
        const close=100+i*.05+Math.sin(i/5)*4;
        return {time:1700000000000+i*900000,open:close-.5,high:close+1,low:close-1,close,volume:100+i%17};
      });
      const pine=(id,title,src,placement='pane')=>({id,title,placement,
        source:'//@version=6\nindicator("'+title+'",overlay='+(placement==='pane'?'false':'true')+')\nplot('+src+')'});
      const a=pine('flash-a','SQZ fixture','ta.linreg(close-ta.sma(close,20),20,0)'),
        b=pine('flash-b','TSI fixture','ta.correlation(close,bar_index,14)'),
        c=pine('flash-c','MACD fixture','ta.ema(close,12)-ta.ema(close,26)'),
        mainA=pine('flash-main-a','Main A','ta.ema(close,10)','overlay'),
        mainB=pine('flash-main-b','Main B','ta.ema(close,15)','overlay'),
        d={id:'flash-rsi',title:'RSI',nativeType:'rsi',placement:'pane',source:''},
        vol={id:'flash-volume',title:'VOL',nativeType:'volume',placement:'overlay',source:''};
      const p={symbol:'DCE.v2701',timeframe:'15',bars:data,studies:[mainA,vol,a,c],tick:1,
        dark:true,up:'#ff0000',down:'#00ff00',background:'#111111',drawingToolbar:true,
        compactDetail:true,immersiveNavigation:true,indicatorCycleEnabled:true,
        detailGesturePaging:true,paneWeights:[4,2,1]};
      await qihuiUpdate({...p,bars:[]});await qihuiUpdate(p);
      const owner=chart,delay=ms=>new Promise(r=>setTimeout(r,ms));
      const until=async(fn,label)=>{const limit=Date.now()+10000;while(!fn()){
        if(Date.now()>limit)throw Error(label);await delay(25)}};
      const panes=()=>owner.panes.list().slice().sort((a,b)=>a.order-b.order);
      const weights=()=>panes().map(x=>x.heightWeight);
      const geometry=()=>['--vela-price-pane-bottom','--vela-scale-gutter']
        .map(k=>getComputedStyle(document.getElementById('chart')).getPropertyValue(k));
      const computed=()=>owner.inspect().indicators;
      const filled=()=>panes().filter(p=>p.kind==='study').every(p=>computed().some(m=>m.paneId===p.id))&&
        computed().some(i=>i.id===mainA.id||i.id===mainB.id);
      await until(()=>JSON.stringify(weights())==='[4,2,1]'&&filled()&&studies.size===4,'Initial flash fixture missing');
      await delay(100);
      const volume=studies.get(vol.id).handle,range=JSON.stringify(owner.getVisibleRange());
      const changes=[[mainA,vol,b,c],[mainA,vol,b,a],[mainB,vol,b,a],[mainB,vol,d,a],
        [mainB,vol,c,a],[mainB,vol,c,b],[mainA,vol,c,b],[mainA,vol,a,b],[mainA,vol,a,c]];
      let frames=0,bad=0;
      const errorStart=window.nativeEvents.length;
      for(const list of changes){
        let done=false;
        const initial=JSON.stringify(geometry());
        let last=panes();
        // Include an actual live tail replacement while a study is preparing.
        const sample=()=>{
          frames++;
          const actual=panes();last=actual;
          if(JSON.stringify(actual.map(x=>x.heightWeight))!=='[4,2,1]'||
             JSON.stringify(geometry())!==initial||!filled())bad++;
          if(!done)requestAnimationFrame(sample);
        };
        requestAnimationFrame(sample);
        await qihuiUpdate({...p,studies:list});
        await qihuiUpdateTail([p.symbol,p.timeframe],{...data.at(-1),volume:data.at(-1).volume+1});
        await until(()=>list.every(s=>studies.has(s.id))&&studies.size===list.length&&
          computed().filter(i=>list.some(s=>studies.get(s.id)?.handle.id===i.id)).length>=3&&
          !pendingStudySwap,'Replacement did not finish');
        await delay(250);done=true;
        if(chart!==owner||studies.get(vol.id)?.handle!==volume||
          JSON.stringify(owner.getVisibleRange())!==range||last.length!==3)
          throw Error('Flash repair changed chart, volume, viewport, or pane count');
      }
      if(!frames||bad||window.nativeEvents.slice(errorStart).some(e=>e.type==='error'))
        throw Error('Rendered frame flash regression '+JSON.stringify({frames,bad,events:window.nativeEvents.slice(errorStart).filter(e=>e.type==='error')}));
      return {switches:changes.length,frames,bad};
    });
    console.log('REAL_VELA_INDICATOR_CYCLE_FRAME_STABILITY_OK',frameProbe);


  }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
