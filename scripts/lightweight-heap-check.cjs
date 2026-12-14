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
 const client=await page.context().newCDPSession(page);
 for(const size of [0,1,4,7,1,0,7,0]){
 const stats=await page.evaluate(async({size,studies})=>{
   const api=qihuiWebProbe;
   const bars=Array.from({length:3000},(_,i)=>{
     const openTime=1700000000000+i*900000,open=100+Math.sin(i/3);
     return {openTime,closeTime:openTime+900000,open,high:open+2,low:open-2,close:open+Math.cos(i),volume:i+1};
   });
   const jobs=studies.filter(s=>!['dema','tema'].includes(s.id)).slice(0,size);
   const m={epoch:'stress',revision:String(performance.now()),bars,symbol:'SHFE:rb',timeframe:'15',symbolInfo:{ticker:'rb',prefix:'SHFE',timezone:'Asia/Shanghai',mintick:1,minmove:1,pricescale:1,pointvalue:10,type:'futures',currency:'CNY'}};
   const res=await api.submit(m,jobs);
   if(res.results.some(x=>!x.model))throw Error('calculation');
   const dt=[];
   for(let i=0;i<40;i++){
     const start=performance.now();api.setViewport({from:i*5,to:2999-i*3});await new Promise(r=>requestAnimationFrame(r));dt.push(performance.now()-start);
   }
   dt.sort((a,b)=>a-b);
   return {series:api.appearanceProbe().studyAxes.length,median:dt[20],p95:dt[37]};
 },{size,studies});
 await client.send('HeapProfiler.collectGarbage');
 console.log(size,stats,(await client.send('Runtime.getHeapUsage')).usedSize);
 }
 assert.deepEqual(errors,[]);
 }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1}).finally(()=>server.close());
