// Run with the assembled lightweight-web-worker directory and its Playwright.
const fs=require('node:fs'),path=require('node:path'),http=require('node:http'),assert=require('node:assert/strict');
const root=path.resolve(process.argv[2]),pw=require(require.resolve('playwright',{paths:[root]}));
const server=http.createServer((req,res)=>{
  const name=path.basename(req.url.split('?')[0])||'index.html';
  const p=path.join(root,req.url.startsWith('/PineRuntime/')?'PineRuntime':'',name);
  if(!fs.statSync(p,{throwIfNoEntry:false})?.isFile())return res.writeHead(404).end();
  res.setHeader('Content-Type',name.endsWith('html')?'text/html':'application/javascript');
  res.end(fs.readFileSync(p));
});
const studies=[];
function add(id,source,placement='overlay'){
  studies.push({id,source:source.startsWith('//@')?source:'//@version=6\nindicator("'+id+'",overlay='+(placement!=='pane')+')\n'+source,placement,cacheable:false});
}
for(const f of ['sma','ema','wma','hma','dema','tema','rma'])add(f,'plot(ta.'+f+'(close,20),color=#FDD835)');
add('boll','b=ta.sma(close,20)\nd=ta.stdev(close,20)*2\nplot(b)\nplot(b+d)\nplot(b-d)');
for(const f of ['rsi(close,14)','atr(14)','roc(close,12)'])add(f.split('(')[0],'plot(ta.'+f+')','pane');
add('sar','plot(ta.sar(0.02,0.02,0.2),style=plot.style_circles)');
add('vol','plot(volume,style=plot.style_columns,color=close>=open?color.red:color.green)','attached');
for(const f of ['macd','fills','trend-stop','uptrick-brt'])add(f,fs.readFileSync(path.join(__dirname,'../Experiments/PineTS/fixtures/'+f+'.pine'),'utf8'),f==='macd'?'pane':'overlay');
(async()=>{
 await new Promise(r=>server.listen(0,'127.0.0.1',r));
 const browser=await pw[process.argv[3]||'chromium'].launch();
 try{
 const page=await browser.newPage({viewport:{width:393,height:800}});
 const errors=[];page.on('pageerror',e=>errors.push(String(e)));
 await page.goto('http://127.0.0.1:'+server.address().port+'/?interaction=vela');
 for(const study of [...studies,null]){
 const result=await page.evaluate(async({study,studies})=>{
   const api=qihuiWebProbe,n=study?480:3000,tf=study?'15':'30',dt=Number(tf)*60000;
   const bars=Array.from({length:n},(_,i)=>{
     const openTime=1700000000000+i*dt,open=100+Math.sin(i/3);
     return {openTime,closeTime:openTime+dt,open,high:i===15?160:open+2,low:i===25?40:open-2,close:open+Math.cos(i),volume:i+1};
   });
   const jobs=study?[study]:studies.slice(0,4);
   const m={epoch:study?.id||'stress',symbol:'SHFE:rb',timeframe:tf,symbolInfo:{ticker:'rb',prefix:'SHFE',timezone:'Asia/Shanghai',mintick:1,minmove:1,pricescale:1,pointvalue:10,type:'futures',currency:'CNY'}};
   const frame=()=>new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
   const run=async(revision,bars)=>{
     const r=await api.submit({...m,revision,bars},jobs);await frame();
     for(const item of r.results)if(!item.model||item.model.unsupported.length)throw Error(item.error||JSON.stringify(item.model.unsupported));
     return r.results.map(i=>Math.round(i.computeMs));
   };
   const initial=await run('0',bars.slice(100));
   api.setViewport({from:31,to:121});await frame();
   const before=api.visibleTimeRange();
   bars.at(-1).close+=0.1;
   await run('1',bars.slice(100));
   const tick=api.visibleTimeRange();
   await run('2',bars);
   const after=api.visibleTimeRange(),axes=api.appearanceProbe().studyAxes;
   api.setViewport({from:0,to:n-1});await frame();
   const full=api.visibleTimeRange(),scale=api.interaction().price;
   const extremes=full.from===bars[0].openTime/1000&&full.to===bars.at(-1).openTime/1000&&scale.from<=40&&scale.to>=160;
   const deltas=[];
   for(let i=0;i<(study?3:30);i++){
     const start=performance.now();api.setViewport({from:i*2,to:n-1-i*3});await frame();deltas.push(Math.round(performance.now()-start));
   }
   const visible=api.visibleTimeRange();
   return {initial,extremes,stable:[tick,after].every(v=>v.from===before.from&&v.to===before.to),
     pane:axes.length>0&&axes.every(a=>a.pane===(study?.placement==='pane'?1:0)),
     series:axes.length,visible,medianTwoFrames:deltas.sort((a,b)=>a-b)[Math.floor(deltas.length/2)],heap:performance.memory?.usedJSHeapSize};
 },{study,studies}).catch(e=>({error:e.message}));
 console.log(study?.id||'stress',JSON.stringify(result));
 if(!result.extremes||!result.stable||!result.pane)process.exitCode=1;
 }
 assert.deepEqual(errors,[]);
 }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1}).finally(()=>server.close());
