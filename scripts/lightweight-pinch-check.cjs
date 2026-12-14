// Usage: node scripts/lightweight-pinch-check.cjs <prepared browser directory>
const path=require('node:path'),fs=require('node:fs'),http=require('node:http'),assert=require('node:assert/strict');
const root=path.resolve(process.argv[2]),{chromium}=require(require.resolve('playwright',{paths:[root]}));
const server=http.createServer((req,res)=>{
  const u=new URL(req.url,'http://localhost'),p=path.resolve(root,'.'+(u.pathname==='/'?'/index.html':u.pathname));
  if(!p.startsWith(root+path.sep)||!fs.statSync(p,{throwIfNoEntry:false})?.isFile())return res.writeHead(404).end();
  res.setHeader('Content-Type',p.endsWith('.html')?'text/html':'application/javascript');res.end(fs.readFileSync(p));
});
(async()=>{
 await new Promise(r=>server.listen(0,'127.0.0.1',r));
 const browser=await chromium.launch();
 try{
  const page=await browser.newPage({viewport:{width:393,height:800},deviceScaleFactor:3});
  const issues=[];page.on('pageerror',e=>issues.push(e.message));
  await page.goto('http://127.0.0.1:'+server.address().port+'/?interaction=vela');
  await page.evaluate(()=>{
    window.messages=[];
    window.webkit={messageHandlers:{qihuiLightweight:{postMessage:m=>messages.push(m)}}};
  });
  await page.addScriptTag({url:'/native-bridge.js'});
  const data=await page.evaluate(async()=>{
    const api=qihuiWebProbe,el=document.getElementById('vela-input-surface');
    const bars=Array.from({length:3000},(_,i)=>{
      const openTime=1700000000000+i*1800000;
      return {openTime,closeTime:openTime+1800000,open:100,close:101,low:i===20?40:99,high:i===10?160:102,volume:1};
    });
    qihuiNativeSubmit({market:{epoch:'pinch',revision:'0',symbol:'SHFE:rb',timeframe:'30',bars,
      symbolInfo:{ticker:'rb',timezone:'Asia/Shanghai',mintick:1,pricescale:1,minmove:1,type:'futures'}},
      studies:[],warnings:[],theme:{dark:true,up:'#ff0000',down:'#00ff00',tick:1,background:'#151515'},contractPaging:true});
    const settle=()=>new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(()=>requestAnimationFrame(r))));
    await settle();
    const fire=(type,id,x,y)=>el.dispatchEvent(new PointerEvent('pointer'+type,{pointerType:'touch',bubbles:true,pointerId:id,isPrimary:id===1,clientX:x,clientY:y,buttons:type==='up'?0:1}));
    const swipes=()=>messages.filter(m=>m.type==='swipe').length;
    const spans=[];
    for(let i=0;i<8;i++){
      fire('down',1,i%2?4:40,190);fire('down',2,310,190);
      fire('move',1,145,270);fire('move',2,178,270);
      fire('up',i%2?1:2,160,270);fire('up',i%2?2:1,160,360);
      await settle();
      const v=api.viewport();spans.push(v.to-v.from+1);
    }
    const pinchSwipes=swipes(),range=api.visibleTimeRange(),prices=api.interaction().price;
    fire('down',1,100,160);fire('move',1,100,350);fire('up',1,100,350);
    const single=swipes();fire('down',1,4,220);fire('up',1,160,220);
    return {spans,pinchSwipes,single,afterEdge:swipes(),range,prices,first:bars[0].openTime/1000,last:bars.at(-1).openTime/1000};
  });
  console.log(JSON.stringify(data));assert.deepEqual(issues,[]);
  assert.equal(data.pinchSwipes,0);assert.equal(data.single,1);assert.equal(data.afterEdge,1);
  assert.ok(data.spans.at(-1)>2999);assert.deepEqual(data.range,{from:data.first,to:data.last});
  assert.ok(data.prices.from<=40&&data.prices.to>=160);
 }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1}).finally(()=>server.close());
