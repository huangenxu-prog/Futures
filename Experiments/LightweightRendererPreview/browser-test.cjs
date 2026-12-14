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
    const rows=Array.from({length:400},(_,i)=>{
      const open=3200+Math.sin(i/18)*70+i*.1,close=open+Math.sin(i/3)*8;
      return {time:1700000000+i*900,open,high:Math.max(open,close)+3,low:Math.min(open,close)-3,close,volume:100+i};
    }).slice(200);
    const chart=api.createChart(document.getElementById('chart'),{width:430,height:820,
      localization:{locale:'zh-CN'},layout:{background:{color:'#151515'},textColor:'#ddd'},timeScale:{timeVisible:true}});
    const main=chart.addSeries(api.CandlestickSeries,{upColor:'#ef5350',downColor:'#26a69a'});
    main.setData(rows);chart.timeScale().fitContent();
    const renderer=new api.IndicatorRenderer(chart,{mainSeries:main,onUnorderedData:x=>{throw Error('Unordered output '+JSON.stringify(x));}});
    const renderEvidence={gradients:0,texts:[]};
    // Test-only browser instrumentation, never deployed. Actual pixels are
    // rendered exclusively by upstream IndicatorRenderer / Lightweight Charts.
    const originalGradient=CanvasRenderingContext2D.prototype.createLinearGradient;
    CanvasRenderingContext2D.prototype.createLinearGradient=function(...a){renderEvidence.gradients++;return originalGradient.apply(this,a)};
    const originalText=CanvasRenderingContext2D.prototype.fillText;
    CanvasRenderingContext2D.prototype.fillText=function(s,...a){renderEvidence.texts.push(String(s));return originalText.call(this,s,...a)};
    async function render(stage){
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
        gradients:renderEvidence.gradients,series:renderer.series().length,
        pineMs:calculated-a,mapMs:mapped-calculated,renderSubmitMs:rendered-mapped};
    }
    window.pilot={render,rows,main};
   },{source});
   for(const stage of ['initial','forming-1','forming-2','rollover']){
    if(stage!=='initial')await page.evaluate(stage=>{
      const {rows,main}=pilot,prev=rows.at(-1);
      const close=prev.close+(stage==='forming-2'?-2:1),bar={...prev,close,high:Math.max(prev.high,close),low:Math.min(prev.low,close)};
      if(stage==='rollover'){bar.time+=900;bar.open=prev.close;bar.volume=1;rows.push(bar);}
      else rows[rows.length-1]=bar;
      main.update(bar);
    },stage);
    try{
      const result=await page.evaluate(stage=>pilot.render(stage),stage);
      console.log('REAL_RENDERER_BRT_OK',name,JSON.stringify(result));
      fs.writeFileSync('artifacts/'+name+'-'+stage+'.json',JSON.stringify(result,null,2));
    }finally{
      const raw=await page.evaluate(()=>window.rawOutput??null);
      if(raw)fs.writeFileSync('artifacts/'+name+'-raw-pinets.json',JSON.stringify(raw));
      await page.screenshot({path:'artifacts/'+name+'-'+stage+'.png'});
    }
   }
   assert.deepEqual(errors,[]);
  }finally{await browser.close();}
 }
})().catch(e=>{console.error(e);process.exitCode=1});
