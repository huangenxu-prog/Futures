const assert=require('node:assert/strict');
const fs=require('node:fs'),path=require('node:path');
const {chromium,webkit}=require('playwright');
// Independent reference execution is a test oracle only, not app scheduling.
async function verifyFlameParity(page,source,expectedRows,stage){
 const expected=await page.evaluate(async({source,rows})=>{
  const bars=rows.map(b=>({openTime:b.time*1000,closeTime:(b.time+900)*1000,
    open:b.open,high:b.high,low:b.low,close:b.close,volume:b.volume}));
  const provider={async getMarketData(){return bars;},async getSymbolInfo(){return {
    mintick:.1,timezone:'Asia/Shanghai',type:'futures',currency:'CNY',tickerid:'TEST'
  };}};
  const pine=new PineTSLib.PineTS(provider,'TEST','15',bars.length);
  const ctx=await pine.run(new PineTSLib.Indicator(source),undefined,undefined,{sourceMode:'nativePine'});
  const names=['MACD','DIF','DEA','ZERO','Texture','Glow1','Glow2','F','I','RSI','CCI'];
  return Object.fromEntries(names.map(name=>{
    if(!ctx.plots[name]?.data?.length)throw Error('Missing reference '+name);
    const map=new Map(ctx.plots[name].data.map(p=>[p.time,p.value]));
    return [name,rows.map(r=>Number.isFinite(map.get(r.time*1000))?map.get(r.time*1000):null)];
  }));
 },{source,rows:expectedRows});
 assert(expected.MACD.some(x=>x>0)&&expected.MACD.some(x=>x<0),'fixture must exercise both MACD signs');
 await page.waitForFunction(({expected,rows})=>{
  const ind=preview.chart.getIndicators({name:'QIHUI_FLOW_FLAME_PREVIEW'})[0];
  if(!ind||ind.paneId==='candle_pane'||ind.result?.length!==rows.length)return false;
  const equal=(a,b)=>a===null?b==null:Number.isFinite(b)&&Math.abs(a-b)<1e-8;
  return Object.entries(expected).every(([name,values])=>values.every((v,i)=>equal(v,ind.result[i][name])));
 },{expected,rows:expectedRows},{timeout:60000});
 console.log('KLINECHART_FLOW_FLAME_SCALAR_PARITY_OK',stage,expectedRows.length*11);
}
async function verifyPineParity(page,source,expectedRows,stage){
 const expected=await page.evaluate(async({source,rows})=>{
  const bars=rows.map(b=>({openTime:b.time*1000,closeTime:(b.time+900)*1000,
    open:b.open,high:b.high,low:b.low,close:b.close,volume:b.volume}));
  const provider={async getMarketData(){return bars;},async getSymbolInfo(){return {
    mintick:.1,timezone:'Asia/Shanghai',type:'futures',currency:'CNY',tickerid:'TEST'
  };}};
  const pine=new PineTSLib.PineTS(provider,'TEST','15',bars.length);
  const ctx=await pine.run(new PineTSLib.Indicator(source),undefined,undefined,{sourceMode:'nativePine'});
  const names=['Center Line','Trail Outer','Band Center','Bearish Upper Band','Bullish Lower Band','Entry Price','TP1 Level','TP2 Level','TP3 Level','TP4 Level','TP5 Level'];
  const byTime=new Map(rows.map((r,i)=>[r.time*1000,i]));
  const values=rows.map(()=>names.map(()=>null));
  names.forEach((name,n)=>{
    for(const point of ctx.plots[name]?.data??[]){
      const i=byTime.get(point.time);
      if(i!==undefined&&Number.isFinite(point.value))values[i][n]=point.value;
    }
  });
  const scalarNames=['Bayesian Trend Score','Structural Strength','Trend State','Targets Hit'];
  const scalars=Object.fromEntries(scalarNames.map(name=>[name,(ctx.plots[name]?.data??[]).map(p=>[p.time,Number.isFinite(p.value)?p.value:null])]));
  return {values,scalars};
 },{source,rows:expectedRows});
 assert(expected.values.some(r=>r.some(Number.isFinite)),stage+' missing reference values');
 await page.waitForFunction(({expected,rows})=>{
  const actual=preview.chart.getDataList();
  if(actual.length!==rows.length||actual.some((b,i)=>b.timestamp!==rows[i].time*1000||
    ['open','high','low','close','volume'].some(k=>b[k]!==rows[i][k])))return false;
  const result=preview.chart.getIndicators({name:'QIHUI_BRT_PREVIEW'})[0]?.result;
  if(result?.length!==rows.length)return false;
  const equal=(a,b)=>a===null?b==null:typeof b==='number'&&Math.abs(a-b)<=1e-9*Math.max(1,Math.abs(a));
  if(!expected.values.every((r,i)=>r.every((v,n)=>equal(v,result[i]['p'+n]))))return false;
  for(const [name,reference] of Object.entries(expected.scalars)){
    const samples=preview.plots()?.[name]?.data??[];
    if(samples.length!==reference.length||samples.some((p,i)=>p.time!==reference[i][0]||
      !equal(reference[i][1],Number.isFinite(p.value)?p.value:null)))return false;
  }
  return true;
 },{expected,rows:expectedRows},{timeout:60000});
 console.log('BRT_FULL_REFERENCE_PARITY_OK',stage,expectedRows.length);
}
async function main(){
 const source=fs.readFileSync('Experiments/PineTS/fixtures/uptrick-brt.pine','utf8');
 const flameSource=fs.readFileSync('Experiments/PineTS/fixtures/macd-flow-flame.pine','utf8');
 for(const [name,browserType] of [['chromium',chromium],['webkit',webkit]]){
  const browser=await browserType.launch({headless:true});
  try{
   const page=await browser.newPage({viewport:{width:430,height:820},deviceScaleFactor:2,hasTouch:true});
   const errors=[];page.on('pageerror',e=>{errors.push(e.message);console.error('PAGE_ERROR',e.message);});
   await page.setContent('<style>body{margin:0;background:#fff}#chart{width:430px;height:820px}</style><div id="chart"></div>');
   const packagePath=require.resolve('klinecharts/package.json');
   const manifest=require(packagePath);
   assert.equal(manifest.version,'10.1.1');
   const browserBundle=path.resolve(path.dirname(packagePath),manifest.unpkg);
   assert(fs.existsSync(browserBundle),'Missing official UMD: '+browserBundle);
   console.log('KLINECHART_OFFICIAL_UMD',manifest.version,manifest.unpkg);
   await page.addScriptTag({path:browserBundle});
   await page.addScriptTag({path:path.resolve('ChartAssets/PineRuntime/pinets.js')});
   await page.addScriptTag({path:path.resolve('Experiments/KLineChartPreview/pilot.js')});
   await page.evaluate(({source,flameSource})=>{
    const rows=Array.from({length:400},(_,i)=>{
     const open=3200+Math.sin(i/18)*70+i*.1,close=open+Math.sin(i/3)*8;
     return {time:1700000000+i*900,open,high:Math.max(open,close)+3,low:Math.min(open,close)-3,close,volume:100+i};
    });
    window.rows=rows;window.historyRequests=[];
    // Hold only the test history response so the pre-load viewport can be
    // observed. Production loader and chart scrolling remain untouched.
    const forwardGate=new Promise(resolve=>{window.releaseForward=resolve;});
    window.preview=startKLineChartPreview({element:document.getElementById('chart'),symbol:'TEST',period:{type:'minute',span:15},source,flameSource,
      symbolInfo:{mintick:.1,timezone:'Asia/Shanghai',type:'futures',currency:'CNY'},
      async loadHistory({type,before}){historyRequests.push(type);
        if(type==='forward')await forwardGate;
        return {bars:type==='init'?rows.slice(200):type==='forward'?rows.filter(b=>b.time<before):[],more:type==='init'?{forward:true,backward:false}:false};},
      subscribe(callback){window.pushBar=callback;return ()=>{window.pushBar=undefined;};}});
   },{source,flameSource});
   await page.waitForFunction(()=>window.pushBar&&preview.plots()&&preview.chart.getDataList().length>=200,{},{timeout:60000});
   // A computed Pine context alone is not a render pass. Require actual
   // native indicator rows and non-empty visible gradient drawing.
   await page.waitForFunction(()=>{
    const ind=preview.chart.getIndicators({name:'QIHUI_BRT_PREVIEW'})[0];
    return ind?.result?.length===preview.chart.getDataList().length &&
      preview.visualCounts().lines>0 && preview.visualCounts().gradients>0;
   },{},{timeout:60000});
   const first=await page.evaluate(()=>({count:preview.chart.getDataList().length,keys:Object.keys(preview.plots()),last:preview.chart.getDataList().at(-1).close,visuals:preview.visualCounts(),
    values:preview.chart.getIndicators({name:'QIHUI_BRT_PREVIEW'})[0].result.filter(r=>Object.keys(r.lineStyles).length).length}));
   assert(first.values>0);assert(first.visuals.gradients>0);
   assert(first.keys.includes('Trend State'));assert(first.keys.includes('Bayesian Trend Score'));
   const sourceRows=await page.evaluate(()=>rows);
   let expectedRows=sourceRows.slice(200);
   await verifyPineParity(page,source,expectedRows,name+' initial');
   await verifyFlameParity(page,flameSource,expectedRows,name+' initial');
   // Repeated updates of the same forming candle use only the official
   // subscribeBar callback; verify independently recomputed Pine values.
   for(const delta of [1,-2,3]){
    const previous=expectedRows.at(-1);
    const update={...previous,close:previous.close+delta,
      high:Math.max(previous.high,previous.close+delta),
      low:Math.min(previous.low,previous.close+delta)};
    await page.evaluate(bar=>pushBar(bar),update);
    expectedRows[expectedRows.length-1]=update;
    await verifyPineParity(page,source,expectedRows,name+' forming '+delta);
    await verifyFlameParity(page,flameSource,expectedRows,name+' forming '+delta);
   }
   const previous=expectedRows.at(-1);
   const opened={...previous,time:previous.time+900,open:previous.close,volume:1};
   await page.evaluate(bar=>pushBar(bar),opened);
   expectedRows.push(opened);
   await verifyPineParity(page,source,expectedRows,name+' rollover');
   await verifyFlameParity(page,flameSource,expectedRows,name+' rollover');
   // Let the official component request its own older data. Do not call
   // any custom window merge or reset to make the test pass.
   await page.evaluate(()=>preview.chart.scrollToDataIndex(0,0));
   await page.waitForFunction(()=>historyRequests.includes('forward')&&preview.chart.getDataList().length===201,{},{timeout:60000});
   const anchor=await page.evaluate(async()=>{
     await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
     const chart=preview.chart,data=chart.getDataList(),range=chart.getVisibleRange();
     const index=Math.max(0,Math.min(data.length-1,Math.floor((range.from+range.to)/2)));
     const timestamp=data[index].timestamp;
     const x=chart.convertToPixel({timestamp},{paneId:'candle_pane'}).x;
     return {timestamp,x,range};
   });
   assert(Number.isFinite(anchor.x),'native before-prepend anchor unavailable');
   await page.evaluate(()=>releaseForward());
   await page.waitForFunction(()=>preview.chart.getDataList().length===401,{},{timeout:60000});
   expectedRows=[...sourceRows.slice(0,200),...expectedRows];
   await verifyPineParity(page,source,expectedRows,name+' native history');
   await verifyFlameParity(page,flameSource,expectedRows,name+' native history');
   const after=await page.evaluate(async timestamp=>{
     await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
     const chart=preview.chart;
     return {x:chart.convertToPixel({timestamp},{paneId:'candle_pane'}).x,range:chart.getVisibleRange()};
   },anchor.timestamp);
   assert(Number.isFinite(after.x),'native after-prepend anchor unavailable');
   const drift=Math.abs(after.x-anchor.x);
   console.log('KLINECHART_NATIVE_HISTORY_ANCHOR',name,JSON.stringify({before:anchor,after,drift}));
   assert(drift<=2,'Native historical prepend shifted the same timestamp by '+drift+' CSS px');
   await page.evaluate(()=>preview.chart.scrollToDataIndex(preview.chart.getDataList().length-1,0));
   // Inspect the actual Pine output schema before implementing the remaining
   // visual elements, instead of guessing fields or calculating them ourselves.
   const schema=await page.evaluate(()=>{
    const p=preview.plots();
    const sample=p['Trend Candles']?.data?.find(x=>x.value!=null);
    const tables=p.__tables__?.data?.at(-1)?.value;
    return {candle:sample, tables};
   });
   fs.writeFileSync('artifacts/'+name+'-remaining-visual-output.json',JSON.stringify(schema,null,2));
   await page.waitForFunction(()=>preview.visualCounts().gradients>0,{},{timeout:60000});
   await page.screenshot({path:'artifacts/'+name+'-brt-visual-preview.png'});
   const flameSchema=await page.evaluate(()=>{
     const plots=preview.flamePlots();
     return Object.fromEntries(['Fire','Ice','顶背离','底背离','红二波','多头排列','空头排列'].map(n=>[n,{
       options:plots?.[n]?.options,sample:plots?.[n]?.data?.find(p=>Number.isFinite(p.value))??plots?.[n]?.data?.[0],
       count:plots?.[n]?.data?.filter(p=>Number.isFinite(p.value)).length
     }]));
   });
   fs.writeFileSync('artifacts/'+name+'-flow-flame-schema.json',JSON.stringify(flameSchema,null,2));
   const coverage=await page.evaluate(()=>{
     const plots=preview.flamePlots(),chart=preview.chart;
     const ind=chart.getIndicators({name:'QIHUI_FLOW_FLAME_PREVIEW'})[0];
     const data=chart.getDataList(),rows=ind.result,indices=new Map(data.map((b,i)=>[b.timestamp,i]));
     const events={};
     for(const n of ['顶背离','底背离','红二波','多头排列','空头排列']){
       const expected=(plots[n]?.data??[]).filter(p=>Number.isFinite(p.value));
       const mapped=rows.flatMap((r,i)=>[...r.labels.filter(x=>x.name===n).map(x=>[i,x.y]),...r.markers.filter(x=>x.name===n).map(x=>[i,x.value])]);
       if(expected.length!==mapped.length||expected.some((p,i)=>indices.get(p.time)!==mapped[i][0]||p.value!==mapped[i][1]))
         throw Error('Flame signal mapping mismatch '+n);
       events[n]={count:mapped.length,index:mapped.at(-1)?.[0]??null};
     }
     const fills=Object.fromEntries(['Fire','Ice'].map(n=>[n,rows.reduce((out,r,i)=>r.fills[n]&&r.fills[n].top!==r.fills[n].bottom?i:out,-1)]));
     return {events,fills};
   });
   for(const n of ['Fire','Ice']){
     assert(coverage.fills[n]>=1,'Missing mapped nonzero '+n+' gradient');
     await page.evaluate(i=>preview.chart.scrollToDataIndex(i,0),coverage.fills[n]);
     await page.waitForFunction(n=>preview.flameVisualCounts().fillsByName[n]>0,n,{timeout:60000});
     await page.screenshot({path:'artifacts/'+name+'-flow-'+n+'.png'});
   }
   for(const [n,glyph] of [['多头排列','☼'],['空头排列','☾']]){
     assert(coverage.events[n].count>0,'Fixture must exercise '+n);
     await page.evaluate(i=>preview.chart.scrollToDataIndex(i,0),coverage.events[n].index);
     await page.waitForFunction(glyph=>preview.flameVisualCounts().glyphs[glyph]>0,glyph,{timeout:60000});
   }
   for(const n of ['顶背离','底背离','红二波']){
     if(!coverage.events[n].count)continue;
     await page.evaluate(i=>preview.chart.scrollToDataIndex(i,0),coverage.events[n].index);
     await page.waitForFunction(n=>preview.flameVisualCounts().labelsByText[n]>0,n,{timeout:60000});
   }
   console.log('KLINECHART_FLOW_FLAME_VISUAL_OK',name,JSON.stringify(coverage));
   fs.writeFileSync('artifacts/'+name+'-flow-flame-coverage.json',JSON.stringify(coverage,null,2));
   console.log(name,JSON.stringify(first), 'KLINECHART_NATIVE_TAIL_AND_NEW_BAR_OK');
   // Additional synthetic price path chosen to exercise the unmodified
   // formula's absolute red-wave threshold and both divergence directions.
   // Do not inject indicator outputs, alter thresholds or replace the existing regression.
   await page.evaluate(({source,flameSource})=>{
     preview.dispose();
     const rows=Array.from({length:800},(_,i)=>{
       const close=100+.01*(70*Math.sin(i/18)+8*Math.sin(i/3))+.01*Math.sin(i/75)*i;
       return {time:1700000000+i*900,open:close,high:close+.02,low:close-.02,close,volume:100+i};
     });
     window.signalRows=rows;
     window.preview=startKLineChartPreview({element:document.getElementById('chart'),symbol:'SIGNALS',
       period:{type:'minute',span:15},source,flameSource,
       symbolInfo:{mintick:.001,timezone:'Asia/Shanghai',type:'futures',currency:'CNY'},
       async loadHistory({type}){return {bars:type==='init'?rows:[],more:false};},
       subscribe(){return ()=>{};}});
   },{source,flameSource});
   await page.waitForFunction(()=>preview.chart.getIndicators({name:'QIHUI_FLOW_FLAME_PREVIEW'})[0]?.result?.length===800,{},{timeout:60000});
   const signalProof=await page.evaluate(()=>{
     const plots=preview.flamePlots(),chart=preview.chart;
     const rows=chart.getIndicators({name:'QIHUI_FLOW_FLAME_PREVIEW'})[0].result;
     const indices=new Map(chart.getDataList().map((b,i)=>[b.timestamp,i]));
     return Object.fromEntries(['顶背离','底背离','红二波','多头排列','空头排列'].map(n=>{
       const expected=(plots[n]?.data??[]).filter(p=>Number.isFinite(p.value));
       const mapped=rows.flatMap((r,i)=>[...r.labels.filter(x=>x.name===n).map(x=>[i,x.y]),...r.markers.filter(x=>x.name===n).map(x=>[i,x.value])]);
       if(expected.length!==mapped.length||expected.some((p,i)=>indices.get(p.time)!==mapped[i][0]||p.value!==mapped[i][1]))throw Error('Signal mismatch '+n);
       return [n,{count:mapped.length,index:mapped.at(-1)?.[0]??null}];
     }));
   });
   console.log('KLINECHART_ALL_SIGNAL_COUNTS',name,JSON.stringify(signalProof));
   for(const n of ['顶背离','底背离','红二波','多头排列','空头排列'])assert(signalProof[n].count>0,'No natural signal '+n);
   for(const n of ['顶背离','底背离','红二波']){
     await page.evaluate(i=>preview.chart.scrollToDataIndex(i,0),signalProof[n].index);
     await page.waitForFunction(n=>preview.flameVisualCounts().labelsByText[n]>0,n,{timeout:60000});
     await page.screenshot({path:'artifacts/'+name+'-signal-'+n+'.png'});
   }
   console.log('KLINECHART_ALL_SIGNAL_LABELS_OK',name,JSON.stringify(signalProof));
   assert.deepEqual(errors,[]);
  }finally{await browser.close();}
 }
}
main().catch(e=>{console.error(e);process.exitCode=1;});
