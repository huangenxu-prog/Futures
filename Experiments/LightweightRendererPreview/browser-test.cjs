const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {chromium,webkit}=require('playwright');
const source=fs.readFileSync('Experiments/PineTS/fixtures/uptrick-brt.pine','utf8');
(async()=>{
 for(const [name,browserType] of [['chromium',chromium],['webkit',webkit]]){
  const browser=await browserType.launch({headless:true});
  try{
   const page=await browser.newPage({viewport:{width:430,height:820},deviceScaleFactor:2,hasTouch:true,locale:'zh-CN'});
   const errors=[];page.on('pageerror',e=>{errors.push(e.message);console.error('PAGE_ERROR',e.message)});
   await page.setContent('<style>body{margin:0;background:#151515}#chart{width:430px;height:820px}</style><div id="chart"></div>');
   for(const file of ['artifacts/renderer.js','ChartAssets/PineRuntime/pinets.js','Experiments/LightweightRendererPreview/adapter.js'])
    await page.addScriptTag({path:path.resolve(file)});
   await page.evaluate(({source})=>{
    const api=RendererPilot;
    const history=Array.from({length:400},(_,i)=>{
      const open=3200+Math.sin(i/18)*70+i*.1,close=open+Math.sin(i/3)*8;
      return {time:1700000000+i*900,open,high:Math.max(open,close)+3,low:Math.min(open,close)-3,close,volume:100+i};
    });
    const rows=history.slice(200);
    const chart=api.createChart(document.getElementById('chart'),{width:430,height:820,
      localization:{locale:'zh-CN'},layout:{background:{color:'#151515'},textColor:'#ddd'},timeScale:{timeVisible:true}});
    const main=chart.addSeries(api.CandlestickSeries,{upColor:'#ef5350',downColor:'#26a69a'});
    // The library may attach originalTime to objects passed to update().
    // Keep authoritative rows isolated from all native series input objects.
    const nativeBar=({time,open,high,low,close})=>({time,open,high,low,close});
    main.setData(rows.map(nativeBar));chart.timeScale().fitContent();
    const renderer=new api.IndicatorRenderer(chart,{mainSeries:main,onUnorderedData:x=>{throw Error('Unordered output '+JSON.stringify(x));}});
    const renderEvidence={gradients:0,texts:[]};
    // Test-only browser instrumentation, never deployed. Actual pixels are
    // rendered exclusively by upstream IndicatorRenderer / Lightweight Charts.
    const originalGradient=CanvasRenderingContext2D.prototype.createLinearGradient;
    CanvasRenderingContext2D.prototype.createLinearGradient=function(...a){renderEvidence.gradients++;return originalGradient.apply(this,a)};
    const originalText=CanvasRenderingContext2D.prototype.fillText;
    CanvasRenderingContext2D.prototype.fillText=function(s,...a){renderEvidence.texts.push(String(s));return originalText.call(this,s,...a)};
    function mainEvidence(){
      const actual=main.data(),expected=rows;
      const keys=['time','open','high','low','close'];
      let first=-1;
      for(let i=0;i<Math.max(actual.length,expected.length);i++){
        if(!actual[i]||!expected[i]||keys.some(k=>actual[i][k]!==expected[i][k])){first=i;break;}
      }
      const row=b=>b?Object.fromEntries(keys.map(k=>[k,b[k]])):null;
      return {actualLength:actual.length,expectedLength:expected.length,first,
        actualAtDifference:first<0?null:row(actual[first]),expectedAtDifference:first<0?null:row(expected[first]),
        actualTail:actual.slice(-2).map(row),expectedTail:expected.slice(-2).map(row)};
    }
    async function render(stage){
      const beforeRenderer=mainEvidence();
      window.mainEvidence={stage,beforeRenderer};
      const bars=rows.map(b=>({openTime:b.time*1000,closeTime:(b.time+900)*1000,open:b.open,high:b.high,low:b.low,close:b.close,volume:b.volume}));
      const provider={async getMarketData(){return bars;},async getSymbolInfo(){return {tickerid:'TEST',mintick:.1,timezone:'Asia/Shanghai',type:'futures',currency:'CNY'};}};
      const a=performance.now();
      const pine=new PineTSLib.PineTS(provider,'TEST','15',bars.length);
      const ctx=await pine.run(new PineTSLib.Indicator(source),undefined,undefined,{sourceMode:'nativePine'});
      const calculated=performance.now();
      window.rawOutput=ctx.plots;
      const snapshot=JSON.stringify(ctx.plots);
      const {entry,result}=mapPineBrt(ctx.plots,rows);
      if(snapshot!==JSON.stringify(ctx.plots))throw Error('Projection changed original Pine results');
      const mapped=performance.now();
      renderer.render(entry,result,rows,{reuseSeries:true,titleVisible:true});
      const rendered=performance.now();
      chart.timeScale().fitContent();
      await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
      // Fresh independent full Pine execution over a copy of the authoritative
      // test bars; never use the mapped indicator as its own reference.
      const referenceBars=bars.map(b=>({...b}));
      const referenceProvider={async getMarketData(){return referenceBars;},
        async getSymbolInfo(){return {tickerid:'TEST',mintick:.1,timezone:'Asia/Shanghai',type:'futures',currency:'CNY'};}};
      const reference=await new PineTSLib.PineTS(referenceProvider,'TEST','15',referenceBars.length)
        .run(new PineTSLib.Indicator(source),undefined,undefined,{sourceMode:'nativePine'});
      const names=['Center Line','Trail Outer','Band Center','Bearish Upper Band','Bullish Lower Band',
        'Entry Price','TP1 Level','TP2 Level','TP3 Level','TP4 Level','TP5 Level',
        'Bayesian Trend Score','Structural Strength','Trend State','Targets Hit'];
      const same=(a,b)=>a===b||(Number.isNaN(a)&&Number.isNaN(b))||
        (Number.isFinite(a)&&Number.isFinite(b)&&Math.abs(a-b)<1e-8);
      let checked=0;
      for(const name of names){
        const ref=reference.plots[name]?.data;
        const mappedSeries=result.plots[name];
        if(!Array.isArray(ref)||!ref.length||mappedSeries?.length!==rows.length)
          throw Error('Missing BRT reference or mapped series '+name);
        const byTime=new Map(ref.map(p=>[p.time,p.value]));
        for(let i=0;i<rows.length;i++){
          const t=rows[i].time,v=byTime.get(t*1000),expected=Number.isFinite(v)?v:NaN;
          if(mappedSeries[i].time!==t||!same(expected,mappedSeries[i].value))
            throw Error('BRT reference mismatch '+name+' row '+i+' expected '+expected+' got '+mappedSeries[i].value);
          checked++;
        }
      }
      const afterRenderer=mainEvidence();
      window.mainEvidence={stage,beforeRenderer,afterRenderer};
      if(beforeRenderer.first!==-1||afterRenderer.first!==-1)
        throw Error('Native main series history/price mismatch '+JSON.stringify(window.mainEvidence));
      const band=result.plots['Band Center'].filter(x=>Number.isFinite(x.value));
      const actual=renderer.series().find(s=>s.options().title==='Band Center')?.data()??[];
      if(!band.length||actual.length!==band.length||actual.some((x,i)=>x.time!==band[i].time||x.value!==band[i].value))throw Error('Rendered Band Center numeric mismatch');
      const candle=result.plotCandles['Trend Candles']?.filter(x=>Number.isFinite(x.close))??[];
      const drawnCandle=renderer.series().find(s=>s.seriesType()==='Candlestick')?.data()??[];
      if(!candle.length||!drawnCandle.some(x=>x.time===candle.at(-1).time&&x.close===candle.at(-1).close))throw Error('Trend Candles were not supplied to actual native series');
      const tableTexts=[...document.querySelectorAll('.chart-table-overlay td')].map(e=>e.textContent);
      if(!result.tables.length||!result.tables[0].cells.some(c=>c.text&&tableTexts.includes(c.text)))throw Error('Actual table absent');
      const labels=result.labels.map(x=>x.text);
      if(!labels.length||!labels.some(t=>renderEvidence.texts.includes(t)))throw Error('Actual BRT label paint absent');
      if(!result.markers.length||!result.fills.some(f=>f.gradient?.topValue.some(Number.isFinite))||!renderEvidence.gradients)throw Error('BRT markers or gradient not exercised');
      return {stage,bars:rows.length,band:band.length,candles:candle.length,labels:labels.length,markers:result.markers.length,tables:result.tables.length,
        gradients:renderEvidence.gradients,series:renderer.series().length,referencePoints:checked,referenceSeries:names.length,
        pineMs:calculated-a,mapMs:mapped-calculated,renderSubmitMs:rendered-mapped};
    }
    window.pilot={render,rows,main,history,nativeBar};
   },{source});
   for(const stage of ['initial','forming-1','forming-2','rollover','history-prepend']){
    if(stage!=='initial')await page.evaluate(stage=>{
      const {rows,main,history,nativeBar}=pilot,prev=rows.at(-1);
      if(stage==='history-prepend'){
        rows.unshift(...history.slice(0,200));
        // Official Lightweight Charts history replacement API, no custom
        // production paging/merge policy in this isolated test.
        main.setData(rows.map(nativeBar));
        return;
      }
      const close=prev.close+(stage==='forming-2'?-2:1),bar={...prev,close,high:Math.max(prev.high,close),low:Math.min(prev.low,close)};
      if(stage==='rollover'){bar.time+=900;bar.open=prev.close;bar.volume=1;rows.push(bar);}
      else rows[rows.length-1]=bar;
      assertNativeInput(bar);
      main.update(nativeBar(bar));
      assertNativeInput(bar);
      function assertNativeInput(row){if(Object.hasOwn(row,'originalTime'))throw Error('Native metadata leaked into authoritative rows');}
    },stage);
    try{
      const result=await page.evaluate(stage=>pilot.render(stage),stage);
      assert.equal(result.bars,stage==='history-prepend'?401:stage==='rollover'?201:200);
      assert.equal(result.referencePoints,result.bars*15);
      console.log('REAL_RENDERER_BRT_OK',name,JSON.stringify(result));
      console.log('BRT_FULL_REFERENCE_PARITY_OK',name,stage,result.referencePoints);
      fs.writeFileSync('artifacts/'+name+'-'+stage+'.json',JSON.stringify(result,null,2));
    }finally{
      const evidence=await page.evaluate(()=>window.mainEvidence??null);
      if(evidence)fs.writeFileSync('artifacts/'+name+'-'+stage+'-main-evidence.json',JSON.stringify(evidence,null,2));
      const raw=await page.evaluate(()=>window.rawOutput??null);
      if(raw)fs.writeFileSync('artifacts/'+name+'-raw-pinets.json',JSON.stringify(raw));
      await page.screenshot({path:'artifacts/'+name+'-'+stage+'.png'});
    }
   }
   assert.deepEqual(errors,[]);
  }finally{await browser.close();}
 }
})().catch(e=>{console.error(e);process.exitCode=1});
