const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),http=require('node:http');
const {chromium,webkit}=require('playwright');
const root=process.argv[2],kind=process.argv[3]||'chromium';
const read=p=>fs.readFileSync(path.join(root,p),'utf8');
const bars=Array.from({length:3000},(_,i)=>{
  const open=100+Math.sin(i/3),openTime=1700000000000+i*60000;
  return {open,high:open+2,low:open-2,close:open,volume:i,openTime,closeTime:openTime+60000};
});
const metadata={mintick:1,minmove:1,pricescale:1,pointvalue:10,mincontract:null,timezone:'Asia/Shanghai',type:'futures',currency:'CNY',prefix:'SHFE',ticker:'rb',description:'rb'};
const src=x=>'//@version=6\nindicator("Fixture")\n'+x;
const jobs=[{id:'ema',source:src('plot(ta.ema(close,20),title="EMA")'),cacheable:true,placement:'overlay'},
{id:'roc',source:src('plot(ta.roc(close,12),title="ROC")'),cacheable:true,placement:'pane'}];
const market={epoch:'first',revision:'0',symbol:'SHFE:rb',timeframe:'1',symbolInfo:metadata,bars};
const changed=(m,revision,price)=>({...m,revision,bars:m.bars.map((b,i)=>i===m.bars.length-1?{...b,close:b.open+price,volume:b.volume+1}:b)});
// Independent official cold replay in a fresh V8 isolate. A contextified
// VM global can make the large BRT reference miss its unchanged 5s deadline.
// No browser/session/renderer reuse, no timeout or precision relaxation.
function nodeColdReplay(){
  const {parentPort,workerData}=require('node:worker_threads');
  const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
  const {root,m,study}=workerData;
  // Load exactly the same browser distribution in the worker's native realm.
  // Prevent its UMD loader selecting CommonJS instead of the browser global.
  globalThis.module=globalThis.exports=globalThis.define=globalThis.require=undefined;
  (async()=>{
    for(const file of ['PineRuntime/offline-runtime.js','PineRuntime/pinets.js','vela-objects.js','projection.js'])
      vm.runInThisContext(fs.readFileSync(path.join(root,file),'utf8'),{filename:file});
    const ind=new globalThis.PineTSLib.Indicator(study.source);
    if(study.inputJSON)for(const [k,v] of Object.entries(JSON.parse(study.inputJSON)))ind.input[k]=v;
    const engine=new globalThis.PineTSLib.PineTS({async getMarketData(){return m.bars;},async getSymbolInfo(){return {...m.symbolInfo,tickerid:m.symbol};}},m.symbol,m.timeframe,m.bars.length);
    engine.setExecutionTimeout(5000);engine.setMaxLoops(500000);
    const result=await engine.run(ind,undefined,undefined,{sourceMode:'nativePine'});
    const model=globalThis.QihuiProject({entries:Object.entries(result.plots).map(([id,payload])=>({id,payload})),metadata:{title:result.indicator.title,overlay:result.indicator.overlay===true}},m.bars);
    parentPort.postMessage({kind:'ok',model:JSON.parse(JSON.stringify(model))});
  })().catch(e=>parentPort.postMessage({kind:'error',error:e.stack||String(e)}));
}
async function reference(m,study){
  const {Worker}=require('node:worker_threads');
  return new Promise((resolve,reject)=>{
    const worker=new Worker('('+nodeColdReplay.toString()+')()',{eval:true,workerData:{root,m,study}});
    let done=false;
    const finish=(error,model)=>{
      if(done)return;done=true;clearTimeout(timer);void worker.terminate();
      if(error)reject(error);else resolve(model);
    };
    const timer=setTimeout(()=>finish(Error('Node cold reference watchdog')),20000);
    worker.once('message',data=>data.kind==='ok'?finish(null,data.model):finish(Error(data.error)));
    worker.once('error',error=>finish(error));
    worker.once('exit',code=>finish(Error('Node cold reference exited before a result: '+code)));
  });
}
const mime={'.html':'text/html','.js':'application/javascript'};
const server=http.createServer((req,res)=>{
  const pathname=new URL(req.url,'http://localhost').pathname;
  const p=path.resolve(root,'.'+(pathname==='/'?'/index.html':pathname));
  if(!p.startsWith(path.resolve(root)+path.sep)||!fs.existsSync(p)||!fs.statSync(p).isFile()){res.writeHead(404);res.end();return;}
  res.setHeader('Content-Type',mime[path.extname(p)]||'application/octet-stream');res.end(fs.readFileSync(p));
});
async function main(){
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  const browser=await ({chromium,webkit}[kind]).launch({headless:true});
  try{
    const page=await browser.newPage({viewport:{width:393,height:800}});
    const pageErrors=[];
    page.on('pageerror',e=>{pageErrors.push(String(e));console.log('PAGE_ERROR',String(e));});
    await page.goto('http://127.0.0.1:'+server.address().port+'/?measureWire=1');
    await page.waitForFunction(()=>!!window.qihuiWebProbe);
    const submit=(m,s)=>page.evaluate(({m,s})=>qihuiWebProbe.submit(m,s),{m,s});
    async function compare(m,studies,result){
      assert.equal(result.done.kind,'done',JSON.stringify(result.done));
      for(const study of studies){
        const item=result.results.find(x=>x.studyId===study.id);
        assert.equal(item?.kind,'model',JSON.stringify(item));
        const expected=await reference(m,study);
        if(study.id==='brt'){
          // V8 and JSC can differ by the final bits of transcendental math.
          // First require BIT-EXACT independent cold replay in the actual
          // browser engine. Then separately audit cross-engine differences:
          // only computed price fields may vary, not signals, text, colors,
          // time, array structure, table fields or any authoritative OHLC.
          const cold=await page.evaluate(({market,study})=>new Promise((resolve,reject)=>{
            const w=new Worker('./cold-reference-worker.js');
            const timer=setTimeout(()=>{w.terminate();reject(Error('cold reference watchdog'));},20000);
            w.onmessage=({data})=>{clearTimeout(timer);w.terminate();data.kind==='ok'?resolve(data.model):reject(Error(data.error));};
            w.onerror=e=>{clearTimeout(timer);w.terminate();reject(Error(e.message));};
            w.postMessage({market,study});
          }),{market:m,study});
          assert.deepEqual(item.model,cold,study.id+' exact same-engine cold replay');
          let maxAbsolute=0,maxRelative=0,different=0;
          function crossEngine(a,b,path=[]){
            if(a===b)return;
            if(typeof a==='number'&&typeof b==='number'&&Number.isFinite(a)&&Number.isFinite(b)&&
              ['value','top','bottom','y1','y2'].includes(path.at(-1))&&['series','fills','markers','labels'].includes(path[0])){
              const abs=Math.abs(a-b),rel=abs/Math.max(1,Math.abs(a),Math.abs(b));
              maxAbsolute=Math.max(maxAbsolute,abs);maxRelative=Math.max(maxRelative,rel);different++;
              // Audit bound, not a runtime rounding or numerical rewrite.
              assert.ok(rel<=8*Number.EPSILON,'Cross-engine numerical divergence at '+path.join('.')+': '+a+' vs '+b);return;
            }
            if(a&&b&&typeof a==='object'&&typeof b==='object'){
              assert.equal(Array.isArray(a),Array.isArray(b),path.join('.'));
              assert.deepEqual(Object.keys(a).sort(),Object.keys(b).sort(),path.join('.')+' keys');
              for(const key of Object.keys(a))crossEngine(a[key],b[key],path.concat(key));
              return;
            }
            assert.deepEqual(a,b,path.join('.'));
          }
          crossEngine(item.model,expected);
          console.log('LW_BRT_EXACT_AND_CROSS_ENGINE',JSON.stringify({browser:kind,different,maxAbsolute,maxRelative,exactSameEngine:true}));
        }else assert.deepEqual(item.model,expected,study.id+' visual projection parity');
        console.log('LW_WEB_MODEL',JSON.stringify({browser:kind,study:study.id,bars:m.bars.length,revision:m.revision,computeMs:item.computeMs,projectMs:item.projectMs,modelBytes:JSON.stringify(item.model).length,unsupported:item.model.unsupported}));
      }
    }
    let first=await submit(market,jobs);
    assert.equal(first.transport,'full');await compare(market,jobs,first);
    let next=changed(market,'1',0.1);
    // Start a real calculation, while the renderer remains independently usable.
    await page.evaluate(({m,s})=>{window.pendingProbe=qihuiWebProbe.submit(m,s);},{m:next,s:jobs});
    const before=await page.evaluate(()=>qihuiWebProbe.viewport());
    await page.evaluate(()=>qihuiWebProbe.setViewport({from:2800,to:2850}));
    await page.waitForFunction(()=>qihuiWebProbe.viewport()?.from<2850);
    const after=await page.evaluate(()=>qihuiWebProbe.viewport());
    assert.ok(after.from<before.from,'actual viewport must move during worker job');
    const tail=await page.evaluate(()=>pendingProbe);
    assert.equal(tail.transport,'tail');assert.ok(tail.marketBytes<first.marketBytes/100);
    await compare(next,jobs,tail);
    for(const item of tail.results){
      const initial=first.results.find(x=>x.studyId===item.studyId);
      assert.equal(item.modelTransport,'delta');
      assert.ok(item.wireChars<initial.wireChars/10,'Exact EMA/ROC transport should avoid full-history model');
    }
    const state=await page.evaluate(()=>qihuiWebProbe.state());
    assert.equal(state.candleCount,3000);
    assert.equal(state.series.length,2);
    for(const s of state.series){
      const expected=tail.results.find(x=>x.studyId===s.id).model.series[0].data.filter(x=>'value'in x).at(-1);
      assert.equal(s.points.filter(x=>'value'in x).at(-1).value,expected.value);
    }
    // A rapid stream must preserve the newest authoritative revision.
    const batch=await page.evaluate(async({m,s})=>{
      const make=(r,v)=>({...m,revision:r,bars:m.bars.map((b,i)=>i===m.bars.length-1?{...b,close:b.open+v}:b)});
      return Promise.all([qihuiWebProbe.submit(make('2',.2),s),qihuiWebProbe.submit(make('3',.3),s),qihuiWebProbe.submit(make('4',.4),s)]);
    },{m:next,s:jobs});
    assert.ok(batch[0].superseded&&batch[1].superseded);
    assert.equal(batch[2].done.revision,'4');
    // Actual custom script with known mutable-array defect, but through safe
    // full-replay policy and direct visual projection (not native rollback).
    const array={id:'array',cacheable:false,placement:'overlay',source:src('var array<float> state=array.new_float(1,0.0)\nif bar_index == 31 and close <= open\n    array.set(state,0,1.0)\nplot(array.get(state,0),title="State")')};
    const tiny={...market,epoch:'array',bars:bars.slice(0,32)};
    const initial=await submit(tiny,[array]);await compare(tiny,[array],initial);
    const corrected=changed(tiny,'1',.1);
    const result=await submit(corrected,[array]);await compare(corrected,[array],result);
    assert.equal(result.results[0].model.series[0].data.at(-1).value,0);
    // Real Pine output exercises fill anchors, gap-free gradients, and
    // absolute-price markers. Values are compared to independent execution.
    const visual={id:'visual',cacheable:false,placement:'overlay',source:src([
      'a=plot(close+0.4,title="Upper")','b=plot(close-0.4,title="Lower")',
      'fill(a,b,close+0.4,close-0.4,color.new(color.red,30),color.new(color.blue,80),title="Gradient")',
      'plotshape(close,title="Cross",style=shape.xcross,location=location.absolute,color=color.yellow)',
      'if bar_index == 115','    label.new(bar_index, close, "Up", style=label.style_label_up,color=color.green,textcolor=color.white)',
      'var table board = table.new(position.top_right,2,1,bgcolor=color.black)',
      'if barstate.islast','    table.cell(board,0,0,"Trend",text_color=color.white)','    table.cell(board,1,0,"Up",text_color=color.white,bgcolor=color.red)',
      'plot(bar_index % 5 < 2 ? close : na,title="Broken",style=plot.style_linebr,color=color.yellow)'
    ].join('\n'))};
    const visualMarket={...market,epoch:'visual',bars:bars.slice(0,120)};
    const vr=await submit(visualMarket,[visual]);await compare(visualMarket,[visual],vr);
    const model=vr.results[0].model;
    assert.equal(model.fills.length,1,JSON.stringify(model.unsupported));
    assert.equal(model.fills[0].samples.length,120);
    assert.equal(model.markers.length,120);
    assert.equal(model.labels.length,1,JSON.stringify(model.unsupported));assert.equal(model.labels[0].text,'Up');
    assert.equal(model.tables.length,1,JSON.stringify(model.unsupported));assert.equal(model.tables[0].cells[0][1].text,'Up');
    assert.equal(model.markers.at(-1).value,visualMarket.bars.at(-1).close);
    assert.notEqual(model.tables[0].cells[0][1].background,'transparent','Pine semantic cell background must survive');
    const broken=model.series.find(s=>s.style==='style_linebr');
    assert.equal(broken.data.length,120);
    assert.equal(broken.data[2].value,undefined);
    await page.waitForFunction(()=>qihuiWebProbe.appearanceProbe().gapLines.some(s=>s.painted>0&&!s.lineVisible));
    const gaps=await page.evaluate(()=>qihuiWebProbe.appearanceProbe().gapLines[0]);
    assert.ok(gaps.painted<=24,'24 two-point runs, never draw across the 23 gaps');
    console.log('LW_VELA_TABLE_AND_GAP_PAINT_OK',JSON.stringify({segments:gaps.painted,sourceRuns:24}));
    await page.waitForFunction(()=>{const v=qihuiWebProbe.state().visuals;return v.paintedFills>0&&v.paintedMarkers>0&&v.paintedLabels>0&&v.paintedCells===2;});
    console.log('LW_WEB_ADVANCED_VISUAL_OK',JSON.stringify(await page.evaluate(()=>qihuiWebProbe.state().visuals)));
    await page.screenshot({path:path.join(root,kind+'-advanced-visual.png')});
    const sceneStudy={id:'scene',placement:'pane',cacheable:false,source:src([
      'plot(close,title="Pane")','plot(close,title="Forced",force_overlay=true)',
      'plotshape(bar_index == 117,style=shape.triangleup,location=location.abovebar)',
      'plotchar(bar_index == 118 ? close : na,title="Absolute",char="A",location=location.absolute)',
      'if barstate.islast',
      '    a=line.new(100,99,115,101,style=line.style_dashed,extend=extend.right,force_overlay=true)',
      '    b=line.new(100,100,115,102,force_overlay=true)',
      '    linefill.new(a,b,color.new(color.red,75))',
      '    box.new(103,101,109,close)',
      '    polyline.new(array.from(chart.point.from_index(105,99),chart.point.from_index(116,101)))',
      '    gone=line.new(110,90,119,100)',
      '    line.delete(gone)'
    ].join('\n'))};
    const sceneMarket={...visualMarket,epoch:'scene'};
    for(const m of [sceneMarket,changed(sceneMarket,'1',0.25)]){
      const r=await submit(m,[sceneStudy]);await compare(m,[sceneStudy],r);
      const projected=r.results[0].model;
      assert.deepEqual(projected.unsupported,[]);
      assert.deepEqual(projected.drawings.map(d=>d.kind).sort(),['boxes','linefills','lines','lines','polylines']);
      assert.equal(projected.drawings.find(d=>d.kind==='boxes').object.bottom,m.bars.at(-1).close);
      assert.equal(projected.markers[0].style,'triangleup');
      assert.equal(projected.markers[1].y,m.bars[118].close);
      assert.equal(projected.markers[1].yloc,'price');
      assert.equal(projected.series.filter(v=>v.overlay).length,1);
      await page.waitForFunction(()=>qihuiWebProbe.state().visuals.objects===3&&
        qihuiWebProbe.appearanceProbe().subpaneVisuals.some(v=>v.drawings.models===2));
    }
    console.log('LW_PINE_OBJECTS_UPDATE_DELETE_OVERLAY_OK',kind);
    // Theme/axis/pane presentation regression, without changing Pine outputs.
    const darkTheme={dark:true,hollow:true,downHollow:false,up:'#ff0000',down:'#00ffff',background:'#161616',tick:1,appearanceMode:'dark'};
    await page.evaluate(t=>qihuiWebProbe.applyAppearance(t),darkTheme);
    const styled={...visualMarket,epoch:'styled',bars:visualMarket.bars.map((b,i)=>i===119?{...b,close:b.open+0.5}:b)};
    const subVisual={...visual,id:'subvisual',placement:'pane'};
    const subResult=await submit(styled,[subVisual]);await compare(styled,[subVisual],subResult);
    await page.waitForFunction(()=>qihuiWebProbe.appearanceProbe().subpaneVisuals.some(v=>v.fills.painted>0));
    assert.equal(await page.evaluate(()=>qihuiWebProbe.state().visuals.objects),0);
    const appearance=await page.evaluate(()=>qihuiWebProbe.appearanceProbe());
    assert.equal(appearance.layout.attributionLogo,false);
    assert.equal(appearance.grid.vertLines.visible,false);
    assert.equal(appearance.grid.horzLines.color,'#1e1e1e');
    assert.equal(appearance.right.minimumWidth,0);
    assert.equal(appearance.right.tickMarkDensity,3.5);
    assert.equal(appearance.priceFormat.precision,0);
    assert.equal(appearance.latest.color,'#ff0000');
    assert.equal(appearance.panes.length,2);
    assert.ok(appearance.panes[0].height>appearance.panes[1].height*2);
    await page.screenshot({path:path.join(root,kind+'-compact-appearance.png')});
    await page.evaluate(t=>qihuiWebProbe.applyAppearance(t),{...darkTheme,tick:0.5});
    const styledDown=changed(styled,'down',-0.5);
    await submit(styledDown,[subVisual]);
    const down=await page.evaluate(()=>qihuiWebProbe.appearanceProbe());
    assert.equal(down.priceFormat.precision,1);assert.equal(down.latest.color,'#00ffff');
    console.log('LW_COMPACT_APPEARANCE_OK',JSON.stringify({browser:kind,axisWidth:appearance.axisWidth,panes:appearance.panes,subpaneVisuals:appearance.subpaneVisuals}));
    // Actual Pine plotchar and plotshape outputs on a separate indicator pane.
    // Fixed bar-index conditions below are fixtures, never trading rules.
    const macdVisual={id:'macd-visual',cacheable:false,placement:'pane',source:src([
      'plot(close,title="Anchor")',
      'plotchar(bar_index == 112,title="多头排列",char="☀",location=location.bottom,color=color.yellow)',
      'plotchar(bar_index == 113,title="空头排列",char="☾",location=location.top,color=color.aqua)',
      'plotshape(bar_index == 114 ? close : na,title="顶背离",style=shape.labeldown,location=location.absolute,text="顶背离",color=color.green,textcolor=color.white)',
      'plotshape(bar_index == 115 ? close : na,title="底背离",style=shape.labelup,location=location.absolute,text="底背离",color=color.red,textcolor=color.white)',
      'plotchar(bar_index == 119 and close > open,title="Live",char="+",location=location.top,color=color.yellow)'
    ].join('\n'))};
    const markerMarket={...styled,epoch:'macd-markers'};
    const markerResult=await submit(markerMarket,[macdVisual]);await compare(markerMarket,[macdVisual],markerResult);
    const markerModel=markerResult.results[0].model;
    assert.deepEqual(markerModel.unsupported,[],'Exact known plotchar/plotshape support');
    assert.deepEqual(markerModel.markers.map(x=>[x.text,x.location,x.time]),[
      ['☀','bottom',markerMarket.bars[112].openTime/1000],
      ['☾','top',markerMarket.bars[113].openTime/1000],
      ['+','top',markerMarket.bars[119].openTime/1000]]);
    assert.deepEqual(markerModel.labels.map(x=>[x.text,x.style,x.value]),[
      ['顶背离','label_down',markerMarket.bars[114].close],
      ['底背离','label_up',markerMarket.bars[115].close]]);
    await page.waitForFunction(()=>qihuiWebProbe.appearanceProbe().subpaneVisuals.some(v=>v.markers.painted===3&&v.labels.painted===2));
    await page.screenshot({path:path.join(root,kind+'-macd-markers.png')});
    const reversed=changed(markerMarket,'reversed',-0.5);
    const correctedMarkers=await submit(reversed,[macdVisual]);await compare(reversed,[macdVisual],correctedMarkers);
    assert.equal(correctedMarkers.results[0].model.markers.length,2,'False forming-bar signal must disappear');
    await page.waitForFunction(()=>qihuiWebProbe.appearanceProbe().subpaneVisuals.some(v=>v.markers.painted===2&&v.labels.painted===2));
    console.log('LW_MACD_GLYPH_LABEL_OK',JSON.stringify({browser:kind,markers:markerModel.markers.length,labels:markerModel.labels.length,afterCorrection:correctedMarkers.results[0].model.markers.length}));
    // Independent pane axes and attached volume: never allow volume to alter price scale.
    const axisStudies=[
      {id:'pane-a',placement:'pane',cacheable:false,source:src('plot(close,title="A")')},
      {id:'pane-b',placement:'pane',cacheable:false,source:src('plot(close*1000,title="B")')},
      {id:'vol',placement:'attached',cacheable:false,source:src('plot(volume,title="V",style=plot.style_columns)')},
      {id:'level',placement:'overlay',cacheable:false,source:src('hline(0,title="Zero")\nplot(close,title="Dots",style=plot.style_circles)')}
    ];
    const axisMarket={...styled,epoch:'isolated-axes'};
    const axisResult=await submit(axisMarket,axisStudies);await compare(axisMarket,axisStudies,axisResult);
    const axes=await page.evaluate(()=>qihuiWebProbe.appearanceProbe());
    assert.equal(axes.panes.length,3);
    assert.equal(axes.studyAxes.find(s=>s.id==='pane-a').pane,1);
    assert.equal(axes.studyAxes.find(s=>s.id==='pane-b').pane,2);
    assert.equal(axes.studyAxes.find(s=>s.id==='vol').pane,0);
    assert.equal(axes.studyAxes.find(s=>s.id==='vol').scale,'attached:vol');
    assert.equal(axes.timeSample,'2023-11-15 06:13');
    assert.deepEqual(axisResult.results.find(s=>s.studyId==='level').model.unsupported,[]);
    await submit({...axisMarket,revision:'removed'},axisStudies.filter(s=>s.id!=='pane-a'));
    const reduced=await page.evaluate(()=>qihuiWebProbe.appearanceProbe());
    assert.equal(reduced.panes.length,2);
    assert.equal(reduced.studyAxes.find(s=>s.id==='pane-b').pane,1);
    console.log('LW_ISOLATED_AXES_OK',JSON.stringify({browser:kind,axes:axes.studyAxes,reduced:reduced.studyAxes}));
    // Full unmodified BRT through the ordinary 5s session Worker, including
    // the official chart and primitives. Independent reference retains exact
    // values; no approximate signals or diagnostic timeout override here.
    const brt={id:'brt',cacheable:false,placement:'overlay',source:read('uptrick-brt.pine')};
    const brtMarket={...market,epoch:'brt',bars};
    const fullBRT=await submit(brtMarket,[brt]);
    await compare(brtMarket,[brt],fullBRT);
    const bm=fullBRT.results[0].model;
    assert.deepEqual(bm.unsupported,[],'Complete default BRT presentation must not silently omit supported objects');
    assert.equal(bm.paints.length,3000);
    assert.ok(bm.labels.length>0&&bm.tables.length>0);
    await page.waitForFunction(()=>{const v=qihuiWebProbe.state().visuals;return v.paintedFills>0&&v.paintedCells>0;});
    console.log('LW_FULL_BRT_CHART_OK',JSON.stringify({browser:kind,computeMs:fullBRT.results[0].computeMs,projectMs:fullBRT.results[0].projectMs,visuals:await page.evaluate(()=>qihuiWebProbe.state().visuals)}));
    await page.screenshot({path:path.join(root,kind+'-full-brt.png')});
    const tickMarket=changed(brtMarket,'1',.2);
    const brtTick=await submit(tickMarket,[brt]);
    await compare(tickMarket,[brt],brtTick);
    const firstWire=fullBRT.results[0],tickWire=brtTick.results[0];
    assert.equal(tickWire.modelTransport,'delta');
    assert.ok(tickWire.wireChars<firstWire.wireChars/10,'BRT tail model should not resend unchanged history');
    console.log('LW_BRT_EXACT_MODEL_DELTA',JSON.stringify({browser:kind,fullChars:firstWire.wireChars,deltaChars:tickWire.wireChars,encodeMs:tickWire.encodeMs,computeMs:tickWire.computeMs}));
    // Stress a realistic burst of authoritative forming-bar corrections.
    // Exactly one active computation and one latest pending snapshot.
    // Rendering must remain independently usable while BRT replays.
    const stress=await page.evaluate(async({market,study})=>{
      const api=qihuiWebProbe,initial=api.queueState(),jobs=[],latest=20;
      let frames=0,maxGap=0,prev=performance.now(),raf;
      const tick=t=>{frames++;maxGap=Math.max(maxGap,t-prev);prev=t;raf=requestAnimationFrame(tick);};
      raf=requestAnimationFrame(tick);
      const start=performance.now();
      try{
        for(let i=1;i<=latest;i++){
          const snapshot={...market,revision:'burst-'+i,bars:market.bars.map((b,j)=>j===market.bars.length-1?{...b,close:b.open+i*.025,volume:b.volume+i}:b)};
          jobs.push(api.submit(snapshot,[study]));
          if(i===5)api.setViewport({from:2800,to:2850});
          await new Promise(r=>setTimeout(r,50));
        }
        const results=await Promise.all(jobs);
        const state=api.queueState(),view=api.viewport();
        return {last:results.at(-1),superseded:results.filter(x=>x.superseded).length,
          sent:state.sentJobs-initial.sentJobs,completed:state.completedJobs-initial.completedJobs,peakOutstanding:state.peakOutstanding,
          current:state.current,active:state.active,queued:state.queued,monotonicAccepted:state.monotonicAccepted-initial.monotonicAccepted,frames,maxGap,view,elapsed:performance.now()-start,
          renderedModels:api.state().models};
      }finally{cancelAnimationFrame(raf);}
    },{market:tickMarket,study:brt});
    assert.equal(stress.peakOutstanding,2);
    assert.ok(stress.superseded>0&&stress.sent<20,'Slow studies must coalesce, not accumulate 20 jobs');
    assert.equal(stress.completed,stress.sent);assert.equal(stress.active,null);assert.equal(stress.queued,null);
    assert.equal(stress.last.done.revision,'burst-20');assert.equal(stress.current,'burst-20');
    assert.ok(stress.renderedModels.every(x=>x.revision==='burst-20'&&!x.lagging&&!x.error));
    assert.ok(stress.frames>0&&stress.view.from<2850);
    const finalMarket={...tickMarket,revision:'burst-20',bars:tickMarket.bars.map((b,i)=>i===tickMarket.bars.length-1?{...b,close:b.open+.5,volume:b.volume+20}:b)};
    await compare(finalMarket,[brt],stress.last);
    const {last,renderedModels,...metrics}=stress;
    console.log('LW_BRT_LIVE_BURST_OK',JSON.stringify({browser:kind,...metrics,exactLatest:true}));
    // Structural barrier: a slow old study cannot return after a parameter
    // or identity change and replace the newer configuration.
    const barrier=await page.evaluate(async({market,study})=>{
      const api=qihuiWebProbe;
      const old=api.submit({...market,revision:'barrier-old'},[study]);
      const newer=api.submit({...market,epoch:'barrier-new',revision:'0'},[{id:'after-barrier',source:'//@version=6\nindicator("Barrier")\nplot(close)',cacheable:false,placement:'overlay'}]);
      const [a,b]=await Promise.all([old,newer]);
      return {oldSuperseded:a.superseded,newDone:b.done,models:api.state().models,queue:api.queueState()};
    },{market:finalMarket,study:brt});
    assert.equal(barrier.oldSuperseded,true);
    assert.equal(barrier.newDone.epoch,'barrier-new');
    assert.deepEqual(barrier.models.map(x=>x.id),['after-barrier']);
    assert.ok(barrier.models.every(x=>!x.lagging&&x.structure===barrier.queue.structure));
    console.log('LW_BRT_STRUCTURE_FENCE_OK',JSON.stringify({browser:kind,models:barrier.models,queue:barrier.queue}));
    await submit(finalMarket,[brt]);
    const beforeRemoval=await page.evaluate(()=>qihuiWebProbe.state());
    await submit({...finalMarket,revision:'2'},[]);
    const cleared=await page.evaluate(()=>qihuiWebProbe.state());
    assert.equal(cleared.visuals.labels+cleared.visuals.tables+cleared.visuals.fills+cleared.visuals.markers,0,'Removed study must not leave stale primitives');
    assert.equal(cleared.series.length,0);
    console.log('LW_BRT_REMOVAL_OK',JSON.stringify({browser:kind,before:beforeRemoval.candleSets,after:cleared.candleSets}));
    // Missing Pine metadata or close-time definitions must not blank real
    // candles, send a formula job, or preserve obsolete indicator visuals.
    await submit(market,jobs);
    const chartOnly={epoch:market.epoch,revision:'chart-only',symbol:market.symbol,timeframe:market.timeframe,
      renderOnly:true,bars:market.bars.map(({closeTime,...b})=>b)};
    const beforeChartOnly=await page.evaluate(()=>qihuiWebProbe.queueState());
    const candleOnly=await submit(chartOnly,[]);
    assert.equal(candleOnly.done.renderOnly,true);assert.equal(candleOnly.transport,'render-only');
    assert.equal(candleOnly.results.length,0);
    const afterChartOnly=await page.evaluate(()=>({state:qihuiWebProbe.state(),queue:qihuiWebProbe.queueState(),range:qihuiWebProbe.viewport()}));
    assert.equal(afterChartOnly.state.candleCount,3000);assert.equal(afterChartOnly.state.series.length,0);
    assert.ok(afterChartOnly.range.to>afterChartOnly.range.from);
    assert.equal(afterChartOnly.queue.sentJobs,beforeChartOnly.sentJobs,'No Pine execution with missing metadata');
    await assert.rejects(submit(chartOnly,jobs),/Invalid render-only snapshot/);
    const recovered={...market,revision:'recovered'};
    const recoveredResult=await submit(recovered,jobs);
    assert.equal(recoveredResult.transport,'full');await compare(recovered,jobs,recoveredResult);
    console.log('LW_CHART_ONLY_RECOVERY_OK',JSON.stringify({browser:kind,bars:afterChartOnly.state.candleCount,workerJobs:0,recovery:recoveredResult.transport}));
    // History insertion must preserve the exact displayed time window.
    const historyBase={...market,epoch:'history',bars:market.bars.slice(100)};
    await submit(historyBase,[]);
    await page.evaluate(()=>qihuiWebProbe.setViewport({from:150,to:200}));
    await page.waitForFunction(()=>qihuiWebProbe.viewport()?.from===150);
    const timeBefore=await page.evaluate(()=>qihuiWebProbe.visibleTimeRange());
    await submit({...market,epoch:'history',revision:'1'},[]);
    await page.waitForFunction(()=>qihuiWebProbe.viewport()?.from===250);
    const timeAfter=await page.evaluate(()=>qihuiWebProbe.visibleTimeRange());
    assert.deepEqual(timeAfter,timeBefore,'History insertion preserves visible exchange times');
    console.log('LW_HISTORY_ANCHOR_OK',JSON.stringify({browser:kind,timeBefore,timeAfter,inserted:100}));
    assert.deepEqual(pageErrors,[],'No uncaught chart or Worker errors');
    console.log('LW_WEB_CLOSED_LOOP_OK',JSON.stringify({browser:kind,fullMarketBytes:first.marketBytes,tailMarketBytes:tail.marketBytes,viewportBefore:before,viewportAfter:after,stats:tail.done.stats}));
    await page.screenshot({path:path.join(root,kind+'-closed-loop.png')});
    // Independent opt-in port of the unmodified Vela controller. Mouse input
    // is browser-generated; touch pointers below are explicit synthetic tests.
    await page.goto('http://127.0.0.1:'+server.address().port+'/?interaction=vela');
    await page.waitForFunction(()=>!!window.qihuiWebProbe);
    await submit(market,jobs);
    await page.evaluate(()=>new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve))));
    const initialView=await page.evaluate(()=>qihuiWebProbe.viewport());
    const trackingBar=Math.floor((initialView.from+initialView.to)/2);
    const trackingBefore=await page.evaluate(i=>qihuiWebProbe.interactionCoordinate(i),trackingBar);
    const beforeInput=await page.evaluate(()=>qihuiWebProbe.interaction());
    await page.mouse.move(100,160);await page.mouse.down();await page.mouse.move(225,160,{steps:12});await page.mouse.up();
    await page.waitForFunction(()=>!qihuiWebProbe.interaction()?.pending);
    const panDelta=await page.evaluate(from=>from-qihuiWebProbe.viewport().from,initialView.from);
    const pxPitch=await page.evaluate(()=>qihuiWebProbe.interaction().viewport.barSpacing);
    const trackingAfter=await page.evaluate(i=>qihuiWebProbe.interactionCoordinate(i),trackingBar);
    const afterInput=await page.evaluate(()=>qihuiWebProbe.interaction());
    const displacement=trackingAfter-trackingBefore;
    console.log('LW_VELA_DRAG_GEOMETRY',JSON.stringify({browser:kind,beforeInput,afterInput,panDelta,pxPitch,trackingBefore,trackingAfter,displacement}));
    assert.ok(Math.abs(displacement-125)<4,'A completed 125px drag must track the actual rendered candle, not merely move one bar');
    const panned=await page.evaluate(()=>qihuiWebProbe.viewport());
    const fixedBar=Math.round((panned.from+panned.to)/2);
    const anchorBefore=await page.evaluate(i=>qihuiWebProbe.interactionCoordinate(i),fixedBar);
    await page.evaluate(center=>{
      const el=document.getElementById('vela-input-surface');
      const send=(type,id,x,primary)=>el.dispatchEvent(new PointerEvent(type,{bubbles:true,pointerType:'touch',pointerId:id,isPrimary:primary,clientX:x,clientY:160,button:0,buttons:type==='pointerup'?0:1}));
      send('pointerdown',101,center-50,true);send('pointerdown',102,center+50,false);
      send('pointermove',101,center-90,true);send('pointermove',102,center+90,false);
      send('pointerup',102,center+90,false);send('pointerup',101,center-90,true);
    },anchorBefore);
    await page.waitForFunction(span=>{const r=qihuiWebProbe.viewport();return r&&r.to-r.from<span-2;},panned.to-panned.from);
    await page.waitForFunction(()=>!qihuiWebProbe.interaction()?.pending);
    const zoomed=await page.evaluate(()=>qihuiWebProbe.viewport());
    const anchorAfter=await page.evaluate(i=>qihuiWebProbe.interactionCoordinate(i),fixedBar);
    console.log('LW_VELA_PINCH_GEOMETRY',JSON.stringify({browser:kind,panned,zoomed,fixedBar,anchorBefore,anchorAfter,drift:Math.abs(anchorAfter-anchorBefore)}));
    assert.ok(Math.abs(anchorAfter-anchorBefore)<3,'Pinch must preserve midpoint anchor within 3 CSS pixels');
    // Long-press is routed through the original Vela state machine.
    await page.evaluate(()=>{
      const el=document.getElementById('vela-input-surface');
      el.dispatchEvent(new PointerEvent('pointerdown',{bubbles:true,pointerType:'touch',pointerId:103,isPrimary:true,clientX:160,clientY:100,button:0,buttons:1}));
    });
    await page.waitForFunction(()=>qihuiWebProbe.interaction().crosshair);
    await page.evaluate(()=>{
      const el=document.getElementById('vela-input-surface');
      el.dispatchEvent(new PointerEvent('pointerup',{bubbles:true,pointerType:'touch',pointerId:103,isPrimary:true,clientX:160,clientY:100,button:0,buttons:0}));
    });
    await page.waitForFunction(()=>!qihuiWebProbe.interaction().crosshair);
    console.log('LW_VELA_ANCHOR_AND_HOLD',JSON.stringify({browser:kind,panDelta,pxPitch,anchorBefore,anchorAfter,drift:Math.abs(anchorAfter-anchorBefore)}));
    const input=await page.evaluate(()=>qihuiWebProbe.interaction());
    assert.ok(input.applied>0);
    assert.deepEqual(pageErrors,[],'No uncaught errors in optional Vela interaction');
    console.log('LW_VELA_INPUT_OK',JSON.stringify({browser:kind,initialView,panned,zoomed,input,syntheticPinch:true}));
    await page.screenshot({path:path.join(root,kind+'-vela-input.png')});
    // Exercise the remaining public pane/scale adapter callbacks with real
    // browser pointer actions. Check actual geometry, not callback counts.
    const geometry=await page.evaluate(()=>qihuiWebProbe.interaction());
    await page.mouse.move(160,geometry.panes[0]+Math.floor(geometry.panes[1]/2));
    await page.waitForFunction(()=>qihuiWebProbe.interaction().crosshairPane===1);
    const priceSpan=geometry.price.to-geometry.price.from;
    const axisX=geometry.width+12;
    await page.mouse.move(axisX,130);await page.mouse.down();await page.mouse.move(axisX,205,{steps:8});await page.mouse.up();
    await page.waitForFunction(span=>{const p=qihuiWebProbe.interaction().price;return p&&p.to-p.from>span*1.15;},priceSpan);
    const priceAfter=await page.evaluate(()=>qihuiWebProbe.interaction().price);
    // Double-click the price axis to restore autoscale before pane changes.
    await page.mouse.dblclick(axisX,130);
    await page.waitForFunction(span=>{const p=qihuiWebProbe.interaction().price;return p&&p.to-p.from<span*1.1;},priceSpan);
    const paneBefore=await page.evaluate(()=>qihuiWebProbe.interaction().panes);
    const sep=paneBefore[0];
    await page.mouse.move(160,sep);await page.mouse.down();await page.mouse.move(160,sep+50,{steps:8});await page.mouse.up();
    // Wait for the actual final official layout, not an intermediate frame
    // after the divider has moved only 35px. Keep the original 5px limit.
    await page.waitForFunction(h=>Math.abs(qihuiWebProbe.interaction().panes[0]-h-50)<5,paneBefore[0]);
    await page.evaluate(()=>new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve))));
    const paneAfter=await page.evaluate(()=>qihuiWebProbe.interaction().panes);
    assert.ok(Math.abs(paneAfter[0]-paneBefore[0]-50)<5,'Pane divider should follow 50px drag');
    assert.ok(Math.abs(paneAfter[0]+paneAfter[1]-paneBefore[0]-paneBefore[1])<3,'Combined pane height preserved');
    const nativeFocus=await page.evaluate(()=>qihuiWebProbe.interaction().nativePaneFocus);
    assert.equal(nativeFocus,true,'Official 5.4 must provide the native hide/show API');
    const beforeFocus=await page.evaluate(()=>({jobs:qihuiWebProbe.queueState().sentJobs,range:qihuiWebProbe.viewport(),weights:qihuiWebProbe.appearanceProbe().panes.map(p=>p.weight)}));
    await page.mouse.dblclick(150,120);
    if(nativeFocus){
      await page.waitForFunction(()=>{const s=qihuiWebProbe.interaction();return s.focusedPane===0&&s.panes[1]===0&&s.paneVisibility[1]===false;});
      await page.screenshot({path:path.join(root,kind+'-main-maximized.png')});
    }
    const fullyRestored=heights=>{const s=qihuiWebProbe.interaction();return s.focusedPane===null&&s.paneVisibility.every(Boolean)&&s.panes.length===heights.length&&s.panes.every((h,i)=>Math.abs(h-heights[i])<5);};
    await page.mouse.dblclick(150,120);
    await page.waitForFunction(fullyRestored,paneAfter);
    if(nativeFocus){
      await page.mouse.dblclick(150,paneAfter[0]+Math.floor(paneAfter[1]/2));
      await page.waitForFunction(()=>{const s=qihuiWebProbe.interaction();return s.focusedPane===1&&s.panes[0]===0&&s.paneVisibility[0]===false;});
      await page.screenshot({path:path.join(root,kind+'-study-maximized.png')});
      await page.mouse.dblclick(150,120);
      await page.waitForFunction(fullyRestored,paneAfter);
      await page.evaluate(()=>new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve))));
      const afterFocus=await page.evaluate(()=>({jobs:qihuiWebProbe.queueState().sentJobs,range:qihuiWebProbe.viewport(),weights:qihuiWebProbe.appearanceProbe().panes.map(p=>p.weight)}));
      assert.equal(afterFocus.jobs,beforeFocus.jobs,'Focus/restore must not recalculate indicators');
      assert.deepEqual(afterFocus.weights,beforeFocus.weights,'Restore exact original stretch factors');
      assert.ok(Math.abs(afterFocus.range.from-beforeFocus.range.from)<1&&Math.abs(afterFocus.range.to-beforeFocus.range.to)<1,'Retain horizontal viewport');
      console.log('LW_NATIVE_PANE_FOCUS_OK',JSON.stringify({browser:kind,beforeFocus,afterFocus}));
    }
    const restored=await page.evaluate(()=>qihuiWebProbe.interaction().panes);
    assert.ok(restored.every((h,i)=>Math.abs(h-paneAfter[i])<5),'Both pane heights must restore, not just the main pane');
    assert.ok(Math.abs(restored.reduce((a,b)=>a+b,0)-paneAfter.reduce((a,b)=>a+b,0))<3,'Restored combined pane height');
    console.log('LW_VELA_PANE_SCALE_OK',JSON.stringify({browser:kind,priceSpan,priceAfter,paneBefore,paneAfter,restored,subpaneCrosshair:true}));
    // Real pointer placement, selection, drag, delete and undo using the
    // pinned Vela drawing state machine + painter on an official primitive.
    await page.evaluate(()=>qihuiWebProbe.drawingCommand('hline'));
    await page.mouse.click(120,100);
    await page.waitForFunction(()=>qihuiWebProbe.drawingState().count===1&&qihuiWebProbe.drawingState().painted===1);
    const hline=await page.evaluate(()=>qihuiWebProbe.drawingState().document.drawings[0]);
    assert.equal(hline.type,'hline');
    assert.ok(hline.anchors[0].time>0&&Number.isFinite(hline.anchors[0].price));
    await page.mouse.move(120,100);await page.mouse.down();await page.mouse.move(120,130,{steps:8});await page.mouse.up();
    const moved=await page.evaluate(()=>qihuiWebProbe.drawingState().document.drawings[0]);
    assert.notEqual(moved.anchors[0].price,hline.anchors[0].price);
    assert.equal(moved.anchors[0].time,hline.anchors[0].time,'Horizontal line handle retains its time');
    await page.evaluate(()=>qihuiWebProbe.drawingCommand('undo'));
    assert.deepEqual(await page.evaluate(()=>qihuiWebProbe.drawingState().document.drawings[0].anchors),hline.anchors);
    await page.evaluate(()=>qihuiWebProbe.drawingCommand('clear'));
    for(const tool of ['trendline','box']){
      await page.evaluate(t=>qihuiWebProbe.drawingCommand(t),tool);
      await page.mouse.click(85,110);await page.mouse.click(205,180);
      await page.waitForFunction(t=>qihuiWebProbe.drawingState().document.drawings.some(d=>d.type===t),tool);
    }
    await page.evaluate(()=>qihuiWebProbe.drawingCommand('polyline'));
    await page.mouse.click(70,90);await page.mouse.click(145,190);await page.mouse.dblclick(235,95);
    await page.waitForFunction(()=>qihuiWebProbe.drawingState().document.drawings.some(d=>d.type==='polyline'));
    const poly=await page.evaluate(()=>qihuiWebProbe.drawingState().document.drawings.find(d=>d.type==='polyline'));
    assert.equal(poly.anchors.length,3);
    await page.evaluate(()=>qihuiWebProbe.drawingCommand('hline'));
    await page.mouse.click(120,230);
    await page.waitForFunction(()=>qihuiWebProbe.drawingState().count===4);
    assert.equal(await page.evaluate(()=>qihuiWebProbe.drawingCommand('ray')),false);
    assert.equal(await page.evaluate(()=>qihuiWebProbe.drawingCommand('vline')),false);
    const drawn=await page.evaluate(()=>qihuiWebProbe.drawingState());
    assert.equal(drawn.count,4);
    await page.waitForFunction(()=>qihuiWebProbe.drawingState().painted===4);
    await page.screenshot({path:path.join(root,kind+'-vela-drawings.png')});
    await page.evaluate(()=>qihuiWebProbe.drawingCommand('clear'));
    await page.waitForFunction(()=>qihuiWebProbe.drawingState().count===0);
    await page.evaluate(doc=>qihuiWebProbe.loadDrawings(doc),drawn.document);
    assert.deepEqual(await page.evaluate(()=>qihuiWebProbe.drawingState().document),drawn.document);
    console.log('LW_VELA_DRAWINGS_OK',JSON.stringify({browser:kind,types:drawn.document.drawings.map(d=>d.type),hlineDrag:true,undo:true,painted:4}));
    assert.deepEqual(pageErrors,[],'No errors during Vela pane/axis interactions');
    {
      // Actual native bridge in a fresh document: unchanged source prefix,
      // acknowledged tail only, and fail-closed rejection of invalid bases.
      const native=await browser.newPage({viewport:{width:393,height:800},deviceScaleFactor:3});
      const nativeErrors=[];
      native.on('pageerror',e=>nativeErrors.push(String(e)));
      // Test-only capture of the real Worker and native bridge messages.
      await native.addInitScript(()=>{
        const RealWorker=window.Worker;
        window.Worker=class extends RealWorker{constructor(...args){super(...args);window.__qihuiTestWorker=this;}};
        window.__qihuiTestMessages=[];
        if(!window.webkit?.messageHandlers?.qihuiLightweight){
          Object.defineProperty(window,'webkit',{configurable:true,value:{messageHandlers:{qihuiLightweight:{postMessage:m=>window.__qihuiTestMessages.push(m)}}}});
        }
      });
      await native.goto('http://127.0.0.1:'+server.address().port+'/?interaction=vela&measureWire=1');
      await native.waitForFunction(()=>!!window.qihuiWebProbe);
      await native.addScriptTag({url:'http://127.0.0.1:'+server.address().port+'/native-bridge.js'});
      const envelope={market,studies:jobs,theme:{dark:true,hollow:true,up:'#e53935',down:'#00a86b',background:'#14161a',tick:1},
        warnings:[],drawingPersistence:false,drawingSymbol:market.symbol,contractPaging:false};
      assert.equal(await native.evaluate(e=>qihuiNativeSubmit(e),envelope),true);
      await native.waitForFunction(()=>qihuiWebProbe.queueState().completedJobs===1&&qihuiWebProbe.summary().studyCount===2);
      const rasterOK=()=>{const dpr=window.devicePixelRatio,canvases=[...document.querySelectorAll('#chart canvas')].map(c=>({w:c.width,h:c.height,cssW:c.getBoundingClientRect().width,cssH:c.getBoundingClientRect().height})).filter(c=>c.cssW>100&&c.cssH>100);
        return dpr===3&&canvases.length>0&&canvases.every(c=>Math.abs(c.w-c.cssW*dpr)<=2&&Math.abs(c.h-c.cssH*dpr)<=2);};
      await native.waitForFunction(rasterOK);
      const styles=await native.evaluate(()=>{
        const el=document.getElementById('vela-input-surface'),style=getComputedStyle(el);
        return {touch:style.getPropertyValue('touch-action'),select:style.getPropertyValue('user-select')||style.getPropertyValue('-webkit-user-select'),callout:style.getPropertyValue('-webkit-touch-callout'),supportsCallout:CSS.supports('-webkit-touch-callout','none'),dpr:devicePixelRatio};});
      assert.equal(styles.touch,'none');assert.equal(styles.select,'none');if(styles.supportsCallout)assert.equal(styles.callout,'none');
      await native.setViewportSize({width:430,height:720});
      await native.waitForFunction(()=>document.getElementById('chart').clientWidth===430&&document.getElementById('chart').clientHeight===720);
      await native.waitForFunction(rasterOK);
      console.log('LW_RETINA_RESIZE_OK',JSON.stringify({browser:kind,...styles,viewport:[430,720]}));
      const corrected=changed(market,'1',0.5),bar=corrected.bars.at(-1);
      const delta={owner:market.epoch,base:market.revision,next:corrected.revision,bar};
      const before=await native.evaluate(()=>qihuiWebProbe.state());
      const immediate=await native.evaluate(d=>{
        const ok=qihuiNativeTail(d.owner,d.base,d.next,d.bar);
        return {ok,prices:qihuiWebProbe.latestPriceState(true),applied:window.__qihuiTestMessages.filter(m=>m.type==='applied').at(-1)};
      },delta);
      assert.equal(immediate.ok,true);
      assert.deepEqual(immediate.prices,{candle:bar.close,line:bar.close,series:bar.close});
      assert.equal(immediate.applied.revision,delta.next);
      for(const k of ['sourceClose','candleClose','linePrice'])assert.equal(immediate.applied[k],bar.close);
      await native.waitForFunction(()=>qihuiWebProbe.queueState().completedJobs===2&&qihuiWebProbe.state().models.every(m=>m.revision==='1'));
      const after=await native.evaluate(()=>qihuiWebProbe.state());
      assert.equal(after.candleCount,before.candleCount);
      assert.equal(after.candleSets,before.candleSets);
      assert.equal(after.candleUpdates,before.candleUpdates+1);
      assert.equal(await native.evaluate(d=>qihuiNativeTail(d.owner,d.base,d.next,d.bar),delta),false);
      assert.equal(await native.evaluate(d=>qihuiNativeTail('wrong',d.next,'2',d.bar),delta),false);
      assert.equal(await native.evaluate(d=>qihuiNativeTail(d.owner,d.next,'2',{...d.bar,openTime:d.bar.openTime+60000}),delta),false);
      assert.equal((await native.evaluate(()=>qihuiWebProbe.queueState())).sentJobs,2);
      const expected=await reference(corrected,jobs[0]);
      const renderedEMA=after.series.find(s=>s.id==='ema');
      assert.equal(renderedEMA.points.length,expected.series[0].data.length);
      assert.ok(Math.abs(renderedEMA.points.at(-1).value-expected.series[0].data.at(-1).value)<1e-9);
      const fullBytes=Buffer.byteLength(JSON.stringify(envelope)),tailBytes=Buffer.byteLength(JSON.stringify(delta));
      assert.ok(tailBytes<fullBytes/100);
      assert.deepEqual(nativeErrors,[]);
      console.log('LW_NATIVE_TAIL_BRIDGE_OK',JSON.stringify({browser:kind,fullBytes,tailBytes,staleRejected:true,wrongEpochRejected:true,rolloverRejected:true}));
      // Inject a real Worker error event without changing production code.
      // Native coordinator recovery is tested separately by the iOS UI fixture.
      const faultEnvelope={...envelope,market:{...corrected,revision:'2'}};
      await native.evaluate(e=>{
        qihuiNativeSubmit(e);
        window.__qihuiTestWorker.dispatchEvent(new ErrorEvent('error',{message:'injected Worker failure'}));
      },faultEnvelope);
      await native.waitForFunction(()=>window.__qihuiTestMessages.some(m=>m.type==='workerFatal'&&m.revision==='2'));
      assert.equal(await native.evaluate(d=>qihuiNativeTail(d.owner,'2','3',d.bar),delta),false);
      await native.reload();
      await native.waitForFunction(()=>!!window.qihuiWebProbe);
      await native.addScriptTag({url:'http://127.0.0.1:'+server.address().port+'/native-bridge.js'});
      const restoredEnvelope={...envelope,market:{...corrected,epoch:'fresh-after-fault',revision:'0'},drawingPersistence:true,drawingDocument:JSON.stringify(drawn.document)};
      assert.equal(await native.evaluate(e=>qihuiNativeSubmit(e),restoredEnvelope),true);
      await native.waitForFunction(()=>qihuiWebProbe.queueState().completedJobs===1&&qihuiWebProbe.summary().studyCount===2&&qihuiWebProbe.drawingState().count===4);
      assert.deepEqual(await native.evaluate(()=>qihuiWebProbe.drawingState().document),drawn.document);
      assert.equal((await native.evaluate(()=>qihuiWebProbe.state())).candleCount,3000);
      assert.deepEqual(nativeErrors,[]);
      console.log('LW_WORKER_FAULT_RELOAD_OK',JSON.stringify({browser:kind,rows:3000,drawings:4}));
      // Native bridge burst: check the actual official candle and price line
      // before yielding to Worker output, and again after the final result.
      const priceBurst=await native.evaluate(e=>{
        const api=qihuiWebProbe,market=e.market,original=market.bars.at(-1);
        const results=[];
        for(let i=1;i<=20;i++){
          const bar={...original,close:original.open+i*.025,volume:original.volume+i};
          const ok=qihuiNativeTail(market.epoch,String(i-1),String(i),bar);
          const applied=window.__qihuiTestMessages.filter(m=>m.type==='applied').at(-1);
          results.push({ok,revision:String(i),expected:bar.close,prices:api.latestPriceState(true),applied});
        }
        return {results,queue:api.queueState()};
      },restoredEnvelope);
      for(const r of priceBurst.results){
        assert.equal(r.ok,true);
        assert.deepEqual(r.prices,{candle:r.expected,line:r.expected,series:r.expected});
        assert.equal(r.applied.revision,r.revision);
        for(const k of ['sourceClose','candleClose','linePrice'])assert.equal(r.applied[k],r.expected);
      }
      assert.ok(priceBurst.queue.active!==null,'Worker must still be active during the burst');
      assert.equal(priceBurst.queue.current,'20');
      await native.waitForFunction(()=>{const q=qihuiWebProbe.queueState(),m=qihuiWebProbe.state().models;
        return q.active===null&&q.queued===null&&m.length===2&&m.every(x=>x.revision==='20'&&!x.error&&!x.lagging);});
      const finalPrice=priceBurst.results.at(-1).expected;
      assert.deepEqual(await native.evaluate(()=>qihuiWebProbe.latestPriceState(true)),{candle:finalPrice,line:finalPrice,series:finalPrice});
      console.log('LW_NATIVE_PRICE_BURST_OK',JSON.stringify({browser:kind,updates:20,finalPrice,workerIndependent:true}));
      // Acquisition gate: the production bridge sees only real viewport changes.
      const demandProbe=await native.evaluate(async({bars,market,theme,source})=>{
        const api=qihuiWebProbe;
        const run=async(epoch,revision,rows,script,inputJSON)=>{
          const start=api.queueState().completedJobs;window.__qihuiTestMessages.length=0;
          qihuiNativeSubmit({market:{...market,epoch,revision,bars:rows},studies:[
            {id:'demand',title:'Demand',placement:'overlay',cacheable:false,source:script,inputJSON}
          ],theme,warnings:[],contractPaging:true});
          const until=performance.now()+15000;
          while(api.queueState().completedJobs===start&&performance.now()<until)await new Promise(r=>requestAnimationFrame(r));
          if(api.queueState().completedJobs===start||api.summary().errors.length)throw Error('Demand evaluation failed');
          await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
          return window.__qihuiTestMessages.filter(m=>m.type==='viewport');
        };
        const rows=bars.slice(-200);
        const initial=await run('demand','0',rows,source);
        const initialCells=api.state().visuals.paintedCells;
        window.__qihuiTestMessages.length=0;
        api.setViewport({from:0,to:80});
        await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(()=>requestAnimationFrame(r))));
        const page=window.__qihuiTestMessages.filter(m=>m.type==='viewport').at(-1);
        const prior=api.visibleTimeRange();
        const prepended=await run('demand','1',bars.slice(-200-page.historyDemand),source);
        const after=api.visibleTimeRange();
        const warm=await run('long','0',rows,'//@version=6\nindicator("Warm")\nn=input.int(10,"Length")\nplot(ta.sma(close,n))','{"Length":320}');
        return {initial,initialCells,page,prior,after,prepended,warm:warm.at(-1)};
      },{bars,market,theme:envelope.theme,source:brt.source});
      assert.ok(demandProbe.initial.length&&demandProbe.initial.every(v=>v.historyDemand===0));
      assert.ok(demandProbe.initialCells>0);
      assert.equal(demandProbe.page.before,bars.at(-200).openTime/1000);
      assert.equal(demandProbe.page.historyDemand,81);
      assert.deepEqual(demandProbe.after,demandProbe.prior);
      assert.equal(demandProbe.prepended.at(-1).historyDemand,0);
      assert.equal(demandProbe.warm.historyDemand,319-Math.floor(demandProbe.warm.logicalFrom));
      assert.deepEqual(nativeErrors,[]);
      console.log('LW_DEMAND_BRIDGE_OK',JSON.stringify(demandProbe));
      await native.close();
    }
  }finally{await browser.close();server.close();}
}
main().catch(e=>{console.error(e);server.close();process.exitCode=1});
