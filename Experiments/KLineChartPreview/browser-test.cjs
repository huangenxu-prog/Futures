const assert=require('node:assert/strict');
const fs=require('node:fs'),path=require('node:path');
const {chromium,webkit}=require('playwright');
async function main(){
 const source=fs.readFileSync('Experiments/PineTS/fixtures/uptrick-brt.pine','utf8');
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
   await page.evaluate(({source})=>{
    const rows=Array.from({length:400},(_,i)=>{
     const open=3200+Math.sin(i/18)*70+i*.1,close=open+Math.sin(i/3)*8;
     return {time:1700000000+i*900,open,high:Math.max(open,close)+3,low:Math.min(open,close)-3,close,volume:100+i};
    });
    window.rows=rows;window.historyRequests=[];
    window.preview=startKLineChartPreview({element:document.getElementById('chart'),symbol:'TEST',period:{type:'minute',span:15},source,
      symbolInfo:{mintick:.1,timezone:'Asia/Shanghai',type:'futures',currency:'CNY'},
      async loadHistory({type,before}){historyRequests.push(type);return {bars:type==='init'?rows.slice(200):type==='forward'?rows.filter(b=>b.time<before):[],more:type==='init'?{forward:true,backward:false}:false};},
      subscribe(callback){window.pushBar=callback;return ()=>{window.pushBar=undefined;};}});
   },{source});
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
   const next=await page.evaluate(()=>{const bar=rows.at(-1);const update={...bar,close:bar.close+1,high:bar.high+1};pushBar(update);return update.close;});
   await page.waitForFunction(close=>preview.chart.getDataList().at(-1).close===close,next);
   await page.evaluate(()=>{const bar=rows.at(-1);pushBar({...bar,time:bar.time+900});});
   await page.waitForFunction(()=>preview.chart.getDataList().at(-1).timestamp===(rows.at(-1).time+900)*1000);
   await page.waitForFunction(()=>{
    const ind=preview.chart.getIndicators({name:'QIHUI_BRT_PREVIEW'})[0];
    return ind?.result?.length===preview.chart.getDataList().length &&
      preview.visualCounts().gradients>0;
   },{},{timeout:60000});
   await page.screenshot({path:'artifacts/'+name+'-brt-visual-preview.png'});
   console.log(name,JSON.stringify(first), 'KLINECHART_NATIVE_TAIL_AND_NEW_BAR_OK');
   assert.deepEqual(errors,[]);
  }finally{await browser.close();}
 }
}
main().catch(e=>{console.error(e);process.exitCode=1;});
