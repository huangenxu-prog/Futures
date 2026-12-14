const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {chromium,webkit}=require('playwright');
const source=fs.readFileSync('Experiments/PineTS/fixtures/uptrick-brt.pine','utf8');
const flameSource=fs.readFileSync('Experiments/PineTS/fixtures/macd-flow-flame.pine','utf8');
(async()=>{
 for(const [name,engine] of [['chromium',chromium],['webkit',webkit]]){
  const browser=await engine.launch({headless:true});
  try{
   const page=await browser.newPage({viewport:{width:430,height:820}});
   const errors=[];page.on('pageerror',e=>errors.push(e.message));
   await page.setContent('<style>body{margin:0}#chart{height:820px;width:430px}</style><div id="chart"></div>');
   for(const asset of ['vela.global.min.js','vela-pinets.global.min.js'])
    await page.addScriptTag({path:path.resolve('ChartAssets/Vela',asset)});
   await page.addScriptTag({path:path.resolve('Experiments/VelaQuotePreview/adapter.js')});
   await page.evaluate(async({source,flameSource})=>{
    const symbol='SHFE.cu2701',step=900000,t=Date.parse('2026-12-14T23:30:00+08:00');
    const rows=Array.from({length:200},(_,i)=>{
      const close=90350+Math.round(Math.sin(i/10)*50);
      return {time:t-(199-i)*step,open:close,high:close+10,low:close-10,close,volume:100+i};
    });
    const initial={...rows.at(-1),open:90350,close:90350,high:90360,low:90320};
    rows[rows.length-1]=initial;
    window.expected=rows;
    window.events=[];window.errors=[];
    const port=window.port=createFormingQuotePreview({symbol,onBar:b=>onBar(b)});
    let onBar;
    const feed=new Vela.MultiProviderFeed(new Vela.BarStore());
    const owner=window.owner=new Vela.Vela('#chart',{symbol:'TQ:'+symbol,timeframe:'15',bars:200,live:true,volume:false,
      animations:{intro:false,liveBar:false}}, {dataFeed:feed});
    owner.data.registerProvider('TQ',{
      async getBars(_s,_p,range){return rows.filter(b=>(range.from==null||b.time>=range.from)&&(range.to==null||b.time<=range.to)).slice(-(range.limit??200));},
      async getSymbolInfo(){return {ticker:symbol,mintick:10,timezone:'Asia/Shanghai',type:'futures',currency:'CNY'};},
      subscribe(_s,_p,callback){onBar=callback;return ()=>{onBar=undefined;};}
    });
    owner.registerEngine('pine',new VelaPinets.PineWorkerEngine());
    owner.on('bar',b=>events.push(b));
    owner.on('indicator:error',({error})=>errors.push(String(error?.message||error)));
    await owner.ready();await owner.historyComplete();
    if(typeof onBar!=='function')throw Error('missing official subscription');
    port.kline({symbol,period:900,forming:initial});
    window.closeHandle=owner.addIndicator('//@version=6\nindicator("Price proof",overlay=true)\nplot(close,title="Price proof")',{id:'price-proof',language:'pine'});
    window.brtHandle=owner.addIndicator(source,{id:'brt-proof',language:'pine'});
    window.flameHandle=owner.addIndicator(flameSource,{id:'flame-proof',language:'pine'});
    window.probe={symbol,step,t,initial};
   },{source,flameSource});
   const verify=async(stage,value,time)=>{
    await page.waitForFunction(async({value,time})=>{
      const out=await closeHandle.context(['plots']);
      const line=out?.plots?.['Price proof'];
      return events.at(-1)?.time===time&&events.at(-1)?.close===value&&
        line?.at(-1)?.time===time&&line?.at(-1)?.value===value;
    },{value,time},{timeout:60000});
    await page.waitForFunction(()=>owner.inspect().indicators.some(x=>x.id==='brt-proof'&&x.fills>0&&x.tables>0),{},{timeout:60000});
    console.log('VELA_OFFICIAL_BAR_AND_PINE_CLOSE_OK',name,stage,value);
   };
   const {t,step}=await page.evaluate(()=>probe);
   await verify('initial',90350,t);
   await page.evaluate(()=>{const {symbol,t}=probe;port.quote({symbol,time:t+100,price:90340});});
   await verify('quote',90340,t);
   await page.evaluate(()=>{const {symbol,initial}=probe;port.kline({symbol,period:900,forming:{...initial,close:90350,volume:333}});});
   await verify('late same candle',90340,t);
   assert.equal(await page.evaluate(()=>events.at(-1).volume),333);
   await page.evaluate(()=>{const {symbol,t}=probe;port.quote({symbol,time:t+200,price:90330});});
   await verify('repeat quote',90330,t);
   const count=await page.evaluate(()=>events.length);
   await page.evaluate(()=>{const {symbol,t,step}=probe;port.quote({symbol,time:t+step,price:90360});});
   assert.equal(await page.evaluate(()=>events.length),count);
   await page.evaluate(()=>{const {symbol,t,step,initial}=probe;
     const previous={...initial,close:90330,volume:444};
     const forming={...initial,time:t+step,open:90350,close:90350,volume:1};
     port.kline({symbol,period:900,closed:[previous],forming});});
   await verify('SDK rollover',90360,t+step);
   assert.equal(await page.evaluate(()=>events.at(-1).volume),1);
   // Independent full execution of the same official BRT indicator over
   // the final projected snapshot. Compare all four named diagnostic plots.
   const result=await page.evaluate(async({source,flameSource})=>{
      const final=events.at(-1),prev={...probe.initial,close:90330,volume:444};
      const rows=[...expected.slice(0,-1),prev,final];
      const other=document.createElement('div');other.style.cssText='position:absolute;left:0;top:0;width:430px;height:820px';document.body.append(other);
      const reference=new Vela.Vela(other,{symbol:'TQ:'+probe.symbol,timeframe:'15',bars:rows.length,live:true,volume:false,
        animations:{intro:false,liveBar:false}}, {dataFeed:new Vela.MultiProviderFeed(new Vela.BarStore())});
      reference.data.registerProvider('TQ',{
        async getBars(_s,_p,range){return rows.filter(b=>(range.from==null||b.time>=range.from)&&(range.to==null||b.time<=range.to)).slice(-(range.limit??rows.length));},
        async getSymbolInfo(){return {ticker:probe.symbol,mintick:10,timezone:'Asia/Shanghai',type:'futures',currency:'CNY'};},
        subscribe(){return ()=>{};}
      });
      reference.registerEngine('pine',new VelaPinets.PineWorkerEngine());
      await reference.ready();await reference.historyComplete();
      const h=reference.addIndicator(source,{id:'reference',language:'pine'});
      const flameRef=reference.addIndicator(flameSource,{id:'flame-reference',language:'pine'});
      const names=['Bayesian Trend Score','Structural Strength','Trend State','Targets Hit'];
      const select=async(h,selected=names)=>{
        const c=await h.context(['plots']);
        return selected.map(n=>(c?.plots?.[n]??[]).map(p=>[p.time,p.value]));
      };
      // Use exactly the same comparison for assertions and diagnostics.
      // Pine warm-up values can be NaN; do not coerce missing values to numbers.
      const sameValue=(a,b)=>a===b||(Number.isNaN(a)&&Number.isNaN(b))||
        (a==null&&b==null)||(Number.isFinite(a)&&Number.isFinite(b)&&Math.abs(a-b)<1e-8);
      const samePoint=(a,b)=>!!a&&!!b&&a[0]===b[0]&&sameValue(a[1],b[1]);
      const firstDifference=(a,b)=>{
        for(let i=0;i<Math.max(a.length,b.length);i++)if(!samePoint(a[i],b[i]))return i;
        return -1;
      };
      const describe=p=>p?[p[0],p[1]===undefined?'undefined':Number.isNaN(p[1])?'NaN':
        p[1]===Infinity?'Infinity':p[1]===-Infinity?'-Infinity':p[1]]:null;
      // Guard against a false pass as well as the original false failure.
      if(!samePoint([1,NaN],[1,NaN])||!samePoint([1,null],[1,undefined])||
        !samePoint([1,1],[1,1+1e-9])||samePoint([1,NaN],[1,null])||
        samePoint([1,NaN],[1,0])||samePoint([1,Infinity],[1,-Infinity])||
        samePoint([1,1],[2,1])||samePoint([1,1],[1,1.001])||
        firstDifference([[1,NaN]],[[1,NaN]])!==-1||
        firstDifference([[1,NaN]],[[1,null]])!==0||
        firstDifference([[1,1]],[])!==0)throw Error('BRT comparator self-test failed');
      const end=Date.now()+45000;
      let diagnostic;
      try{
        while(Date.now()<end){
          const a=await select(brtHandle),b=await select(h);
          diagnostic=names.map((name,i)=>{
            const j=firstDifference(a[i],b[i]);
            return {name,actualLength:a[i].length,referenceLength:b[i].length,
              actualLast:describe(a[i].at(-1)),referenceLast:describe(b[i].at(-1)),
              firstDifference:j,actualAtDifference:j<0?null:describe(a[i][j]),
              referenceAtDifference:j<0?null:describe(b[i][j])};
          });
          if(a.every((r,i)=>r.length===rows.length&&b[i].length===rows.length&&r.at(-1)?.[0]===final.time&&b[i].at(-1)?.[0]===final.time)){
            const equal=a.every((r,i)=>firstDifference(r,b[i])===-1);
            if(equal){
              const flameNames=['MACD','DIF','DEA','ZERO','Texture','Glow1','Glow2','F','I','RSI','CCI'];
              const aFlame=await select(flameHandle,flameNames),bFlame=await select(flameRef,flameNames);
              const flameDiagnostic=flameNames.map((name,i)=>({name,actualLength:aFlame[i].length,referenceLength:bFlame[i].length,firstDifference:firstDifference(aFlame[i],bFlame[i])}));
              const scalarEqual=aFlame.every((r,i)=>r.length===rows.length&&bFlame[i].length===rows.length&&
                r.at(-1)?.[0]===final.time&&bFlame[i].at(-1)?.[0]===final.time&&firstDifference(r,bFlame[i])===-1);
              const histogram=aFlame[0];
              const bothSigns=histogram.some(p=>p[1]>0)&&histogram.some(p=>p[1]<0);
              const visual=owner.inspect().indicators.find(x=>x.id==='flame-proof');
              if(scalarEqual&&bothSigns&&visual?.fills>=2)return {equal,rows:rows.length,flameDiagnostic,flameVisual:{fills:visual.fills},bothSigns};
              diagnostic={brt:diagnostic,flame:flameDiagnostic,visual,bothSigns};
            }
          }
          await new Promise(r=>setTimeout(r,100));
        }
        throw Error('BRT final full-reference comparison did not converge: '+JSON.stringify(diagnostic));
      }finally{reference.destroy();other.remove();}
   },{source,flameSource});
   assert.equal(result.equal,true);console.log('BRT_FINAL_REFERENCE_PARITY_OK',name,result.rows);
   console.log('MACD_FLOW_FLAME_SCALAR_PARITY_OK',name,JSON.stringify(result));
   assert.deepEqual(await page.evaluate(()=>window.errors),[]);assert.deepEqual(errors,[]);
   await page.screenshot({path:'artifacts/'+name+'-quote-preview.png'});
  }finally{await browser.close();}
 }
})().catch(e=>{console.error(e);process.exitCode=1;});
