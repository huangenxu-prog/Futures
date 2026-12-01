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
const close=bars.map(b=>b.close);
const mean=a=>a.reduce((x,y)=>x+y,0)/a.length;
const rolling=(a,n,fn)=>a.map((_,i)=>i<n-1||a.slice(i-n+1,i+1).some(x=>x==null)?null:fn(a.slice(i-n+1,i+1)));
const sma=(a,n)=>rolling(a,n,mean);
const wma=(a,n)=>rolling(a,n,x=>x.reduce((v,e,i)=>v+e*(i+1),0)/(n*(n+1)/2));
const ema=(a,n)=>{let last=null;return a.map(x=>x==null?null:(last=last==null?x:last+(x-last)*2/(n+1)))};
const hma=(a,n)=>{const fast=wma(a,Math.floor(n/2)),slow=wma(a,n);return wma(a.map((_,i)=>fast[i]==null||slow[i]==null?null:2*fast[i]-slow[i]),Math.floor(Math.sqrt(n)))};
const diff=ema(close,12).map((x,i)=>x-ema(close,26)[i]);
const dea=ema(diff,9);
const middle=sma(close,20),dev=rolling(close,20,a=>Math.sqrt(mean(a.map(x=>(x-mean(a))**2))));
let k=50,d=50;const ks=[],ds=[],js=[];
for(let i=0;i<bars.length;i++){
  if(i<8){ks.push(null);ds.push(null);js.push(null);continue}
  const range=bars.slice(i-8,i+1),h=Math.max(...range.map(b=>b.high)),l=Math.min(...range.map(b=>b.low));
  const r=h===l?50:100*(bars[i].close-l)/(h-l);k+=(r-k)/3;d+=(k-d)/3;
  ks.push(k);ds.push(d);js.push(3*k-2*d);
}
const expected={MA20:[sma(close,20)],EMA20:[ema(close,20)],WMA20:[wma(close,20)],HMA20:[hma(close,20)],
  MACD:[diff,dea,diff.map((x,i)=>2*(x-dea[i]))],
  BOLL:[middle,middle.map((x,i)=>x==null?null:x+2*dev[i]),middle.map((x,i)=>x==null?null:x-2*dev[i])],KDJ:[ks,ds,js]};
(async()=>{
  const browser=await browsers[browserName].launch({headless:true});
  console.log('VELA_TEST_BROWSER',browserName);
  try{
    const page=await browser.newPage({viewport:{width:390,height:844}});
    await page.setContent('<html><body><div id="chart" style="width:380px;height:600px"></div></body></html>');
    await page.evaluate(()=>{window.nativeEvents=[];window.webkit={messageHandlers:{qihuiVela:{postMessage:m=>window.nativeEvents.push(m)}}}});
    for(const file of ['vela.global.min.js','vela-pinets.global.min.js'])await page.addScriptTag({path:path.resolve('ChartAssets/Vela',file)});
    await page.addScriptTag({path:path.resolve('ChartAssets/Vela/bridge.js')});
    const firstFrame=await page.evaluate(async bars=>{
      const p={symbol:'CZCE.MA701',timeframe:'15',bars:[],studies:[],tick:1,dark:true,hollow:true,up:'#ff0000',down:'#00ff00',background:'#111111',drawingToolbar:false};
      await window.qihuiUpdate(p);
      await window.qihuiUpdate({...p,bars});
      const range=chart.getVisibleRange();
      return {range,errors:window.nativeEvents.filter(e=>e.type==='error')};
    },bars);
    assert.ok(firstFrame.range&&firstFrame.range.to>firstFrame.range.from,'Real Vela initial snapshot did not create a visible range');
    assert.deepEqual(firstFrame.errors,[],'Real Vela bridge errors');
    console.log('REAL_VELA_FIRST_FRAME_OK',firstFrame.range);
    const brtSource=fs.readFileSync('Experiments/PineTS/fixtures/uptrick-brt.pine','utf8');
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
        const q={...p,symbol:'CFFEX.IF2612',bars:p.bars.map(b=>({...b,open:b.open+100,high:b.high+100,low:b.low+100,close:b.close+100}))};
        await window.qihuiUpdate(q);
        if(chart===owner)throw new Error('New market did not replace chart');
        await until(()=>chart.inspect().indicators.some(i=>i.id===brt.id&&i.tables>0),'BRT did not restore on market switch');
        return {before,after,ticks,errors:window.nativeEvents.filter(e=>e.type==='error')};
      }finally{if(typeof off==='function')off()}
    },{bars,brtSource});
    assert.ok(streaming.ticks>0,'No actual live bars');
    assert.deepEqual(streaming.errors,[],'Live BRT bridge errors');
    assert.ok(Math.abs(streaming.before.from-streaming.after.from)<=900000&&Math.abs(streaming.before.to-streaming.after.to)<=900000,
      'Viewport jumped during same-bar live corrections: '+JSON.stringify(streaming));
    console.log('REAL_VELA_LIVE_BRT_OK',streaming);
    const models=await page.evaluate(async({studies,bars})=>{
      const output=[];
      for(const study of studies){
        if(study.nativeType)continue;
        const engine=new VelaPinets.PineEngine();
        const prepared=await engine.prepare(study.source,study.id);
        let session;
        try{
          const model=await new Promise((resolve,reject)=>{
            const timeout=setTimeout(()=>reject(new Error(study.title+' execution timed out')),15000);
            const done=(fn,x)=>{clearTimeout(timeout);fn(x)};
            session=engine.execute({prepared,market:{symbol:'TQ:TEST',timeframe:'15'},bars,getBars:()=>bars,inputs:{},mode:'static'},
              {onModel:m=>done(resolve,m),onError:e=>done(reject,e)});
          });
          output.push({title:study.title,series:model.series.map(s=>({title:s.title,style:s.style,points:s.points}))});
        }finally{session?.stop()}
      }
      return output;
    },{studies,bars});
    for(const model of models){
      assert.ok(model.series.length>0,model.title+' produced no series');
      for(const series of model.series){
        assert.ok(series.points?.some(p=>Number.isFinite(p.value)),model.title+' produced no finite values');
      }
      const ref=expected[model.title];
      if(ref){
        assert.equal(model.series.length,ref.length,model.title+' series count');
        for(let j=0;j<ref.length;j++){
          const actual=model.series[j].points;
          assert.equal(actual.length,bars.length,model.title+' length');
          // Compare the mature window: seeding variants converge, but wrong
          // formulas, period or histogram multiplier do not. KDJ must also
          // preserve its explicit eight-bar warm-up.
          const start=model.title==='KDJ'?0:180;
          for(let i=start;i<bars.length;i++){
            assert.equal(actual[i].time,bars[i].time,model.title+' time '+i);
            const want=ref[j][i],got=actual[i].value;
            if(want==null)assert.equal(got,null,model.title+' warmup '+i);
            else assert.ok(Number.isFinite(got)&&Math.abs(got-want)<1e-3,model.title+' series '+j+' bar '+i+': '+got+' vs '+want);
          }
        }
      }
      if(model.title==='EMA20'){
        const style=model.series[0].style;
        assert.equal(style.lineStyle,'dashed');
        assert.equal(style.width,2.5);
        assert.ok(/^#f1c400(?:ff)?$/i.test(style.color)||/^rgba?\(241,\s*196,\s*0(?:,\s*1(?:\.0+)?)?\)$/i.test(style.color),'EMA color '+style.color);
      }
      console.log('REAL_VELA_PINE_OK',model.title,model.series.length);
    }
    for(const title of Object.keys(expected))assert.ok(models.some(m=>m.title===title),'Missing fixture '+title);
  }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
