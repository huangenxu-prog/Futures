const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {chromium,webkit}=require('playwright');
const source=fs.readFileSync('Experiments/PineTS/fixtures/macd-flow-flame.pine','utf8');
(async()=>{
 for(const [name,browserType] of [['chromium',chromium],['webkit',webkit]]){
  const browser=await browserType.launch({headless:true});
  try{
   for(const fullSignals of [false,true]){
   const suffix=fullSignals?'-all-signals':'-flow-flame';
   const page=await browser.newPage({viewport:{width:430,height:820},deviceScaleFactor:2,hasTouch:true,locale:'zh-CN'});
   const errors=[];page.on('pageerror',e=>errors.push(e.message));
   await page.setContent('<style>body{margin:0;background:#151515}#chart{width:430px;height:820px}</style><div id="chart"></div>');
   for(const file of ['artifacts/renderer.js','ChartAssets/PineRuntime/pinets.js','Experiments/LightweightRendererPreview/adapter.js'])
    await page.addScriptTag({path:path.resolve(file)});
   try{
    const proof=await page.evaluate(async({source,fullSignals})=>{
     const api=RendererPilot;
     const rows=Array.from({length:fullSignals?800:400},(_,i)=>{
      if(fullSignals){
       const close=100+.01*(70*Math.sin(i/18)+8*Math.sin(i/3))+.01*Math.sin(i/75)*i;
       return {time:1700000000+i*900,open:close,high:close+.02,low:close-.02,close,volume:100+i};
      }
      const close=3200+Math.sin(i/18)*70+Math.sin(i/3)*8+i*.1;
      const open=close+Math.sin(i/7);
      return {time:1700000000+i*900,open,high:Math.max(open,close)+3,low:Math.min(open,close)-3,close,volume:100+i};
     });
     const bars=rows.map(b=>({openTime:b.time*1000,closeTime:(b.time+900)*1000,
       open:b.open,high:b.high,low:b.low,close:b.close,volume:b.volume}));
     const calculate=async()=>{
      const provider={async getMarketData(){return bars.map(b=>({...b}));},
        async getSymbolInfo(){return {tickerid:'TEST',mintick:.1,timezone:'Asia/Shanghai',type:'futures',currency:'CNY'};}};
      return new PineTSLib.PineTS(provider,'TEST','15',bars.length)
        .run(new PineTSLib.Indicator(source),undefined,undefined,{sourceMode:'nativePine'});
     };
     const ctx=await calculate();
     window.flameRaw=ctx.plots;
     const before=JSON.stringify(ctx.plots);
     const {entry,result}=mapPineBrt(ctx.plots,rows,{overlay:false});
     if(before!==JSON.stringify(ctx.plots))throw Error('Projection mutated Pine output');
     const ref=await calculate();
     const names=['MACD','DIF','DEA','ZERO','Texture','Glow1','Glow2','F','I','RSI','CCI'];
     let count=0;
     for(const n of names){
       const refData=ref.plots[n]?.data;
       if(!refData?.length||result.plots[n]?.length!==rows.length)throw Error('Missing scalar '+n);
       const values=new Map(refData.map(p=>[p.time,p.value]));
       for(let i=0;i<rows.length;i++){
         const point=result.plots[n][i],v=values.get(rows[i].time*1000);
         if(point.time!==rows[i].time||(Number.isFinite(v)?Math.abs(point.value-v)>=1e-8||!Number.isFinite(point.value):!Number.isNaN(point.value)))
           throw Error('Scalar mismatch '+n+' '+i);
         count++;
       }
     }
     if(!result.plots.MACD.some(p=>p.value>0)||!result.plots.MACD.some(p=>p.value<0))throw Error('Missing both MACD signs');
     if(result.fills.length!==2||!result.fills.every(f=>f.gradient&&f.gradient.topValue.some(Number.isFinite)&&f.gradient.bottomValue.some(Number.isFinite)))
       throw Error('Missing red/blue gradient output');
     const chart=api.createChart(document.getElementById('chart'),{width:430,height:820,
       localization:{locale:'zh-CN'},layout:{background:{color:'#151515'},textColor:'#ddd'},timeScale:{timeVisible:true}});
     const main=chart.addSeries(api.CandlestickSeries,{upColor:'#ef5350',downColor:'#26a69a'});
     main.setData(rows);
     const evidence={gradients:0,texts:[]};
     const gradient=CanvasRenderingContext2D.prototype.createLinearGradient;
     CanvasRenderingContext2D.prototype.createLinearGradient=function(...args){evidence.gradients++;return gradient.apply(this,args);};
     const fillText=CanvasRenderingContext2D.prototype.fillText;
     CanvasRenderingContext2D.prototype.fillText=function(value,...args){evidence.texts.push(String(value));return fillText.call(this,value,...args);};
     const renderer=new api.IndicatorRenderer(chart,{mainSeries:main,paneIndex:1,onUnorderedData:x=>{throw Error('Unordered '+JSON.stringify(x));}});
     renderer.render(entry,result,rows,{reuseSeries:true,titleVisible:true});
     chart.timeScale().fitContent();
     await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
     const series=renderer.series();
     for(const n of ['MACD','DIF','DEA','Glow1','Glow2']){
       const actual=series.find(s=>s.options().title===n);
       const mapped=result.plots[n].filter(p=>Number.isFinite(p.value));
       if(!actual||actual.getPane().paneIndex()!==1||actual.data().length!==mapped.length||
          actual.data().some((p,i)=>p.time!==mapped[i].time||p.value!==mapped[i].value))
         throw Error('Actual native subpane series mismatch '+n);
     }
     if(series.some(s=>['F','I','RSI','CCI'].includes(s.options().title)))throw Error('Hidden/data-window series visible');
     if(!evidence.gradients)throw Error('No actual gradient paint');
     const glyphs=['☼','☾'];
     for(const glyph of glyphs){
       if(!result.markers.some(m=>m.char===glyph)||!evidence.texts.includes(glyph))throw Error('Missing actual glyph '+glyph);
     }
     const eventCounts={};
     if(fullSignals){
       for(const [n,markerKey] of [['顶背离','顶背离'],['底背离','底背离'],['红二波','红二波'],['多头排列','☼'],['空头排列','☾']]){
         const expected=(ref.plots[n]?.data??[]).filter(p=>Number.isFinite(p.value));
         const actual=result.markers.filter(m=>(m.text??m.char)===markerKey);
         eventCounts[n]=actual.length;
         if(!expected.length||expected.length!==actual.length||expected.some((p,i)=>p.time/1000!==actual[i].time||Math.abs(p.value-actual[i].price)>=1e-8))throw Error('Natural signal coverage or mapping mismatch '+n+' expected '+expected.length+' actual '+actual.length);
         if(!evidence.texts.includes(markerKey))throw Error('Actual natural signal not painted '+n);
       }
     }
     return {bars:rows.length,scalarPositions:count,fills:result.fills.length,gradientPaints:evidence.gradients,eventCounts,
       markers:result.markers.length,labels:result.markers.filter(m=>m.text).map(m=>m.text),
       glyphs,pane:1,series:series.length};
    },{source,fullSignals});
    assert.equal(proof.scalarPositions,fullSignals?8800:4400);
    console.log(fullSignals?'LIGHTWEIGHT_ALL_SIGNALS_OK':'LIGHTWEIGHT_FLOW_FLAME_RENDER_OK',name,JSON.stringify(proof));
    fs.writeFileSync('artifacts/'+name+suffix+'.json',JSON.stringify(proof,null,2));
   }finally{
    const raw=await page.evaluate(()=>window.flameRaw??null);
    if(raw)fs.writeFileSync('artifacts/'+name+suffix+'-raw.json',JSON.stringify(raw));
    await page.screenshot({path:'artifacts/'+name+suffix+'.png'});
   }
   assert.deepEqual(errors,[]);
   await page.close();
   }
  }finally{await browser.close();}
 }
})().catch(e=>{console.error(e);process.exitCode=1;});
