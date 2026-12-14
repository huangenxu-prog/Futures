// Independent worker or Node process only. All trials retain 5000 ms per run.
globalThis.runStateLab=async function(brt,mode='all',report=()=>{}){
 const lib=PineTSLib,source=s=>'//@version=6\nindicator("Isolation",overlay=true)\n'+s;
 const objects=source(`type Point
    float v
var Point p = Point.new(0.0)
var array<float> a = array.new_float(1,0.0)
var array<float> alias = a
var matrix<float> m = matrix.new<float>(1,1,0.0)
var map<string,float> d = map.new<string,float>()
if barstate.isfirst
    map.put(d,"k",0.0)
f() =>
    var array<float> t = array.new_float(1,0.0)
    array.set(t,0,array.get(t,0)+close)
    array.get(t,0)
p.v := p.v + close
array.set(a,0,array.get(a,0)+close)
matrix.set(m,0,0,matrix.get(m,0,0)+close)
map.put(d,"k",map.get(d,"k")+close)
plot(array.get(alias,0),title="Array")
plot(matrix.get(m,0,0),title="Matrix")
plot(map.get(d,"k"),title="Map")
plot(p.v,title="UDT")
plot(f(),title="Local")
plot(ta.ema(close,9),title="EMA")
plot(ta.atr(14),title="ATR")`);
 const counters=source(`var int plain=0
varip int intra=0
varip array<int> seen=array.new_int(1,0)
if barstate.isnew
    intra := 0
    array.set(seen,0,0)
plain += 1
intra += 1
array.set(seen,0,array.get(seen,0)+1)
plot(plain,title="Plain")
plot(intra,title="Intrabar")
plot(array.get(seen,0),title="Persistent")`);
 const originalClock=Date.now;
 const meta={mintick:1,minmove:1,pricescale:1,pointvalue:10,mincontract:null,timezone:'Asia/Shanghai',type:'futures',currency:'CNY',prefix:'SHFE',ticker:'rb',description:'rb'};
 const rows=[];
 function diff(a,b,path=''){
   if(Object.is(a,b))return null;
   if(!a||!b||typeof a!=='object'||typeof b!=='object')return [path,String(a),String(b)];
   const ka=Object.keys(a),kb=Object.keys(b);
   if(ka.length!==kb.length)return [path,ka.length,kb.length];
   for(const k of ka){
     if(!Object.hasOwn(b,k))return [path,k,'absent'];
     const d=diff(a[k],b[k],path+'.'+k);if(d)return d;
   }
   return null;
 }
 async function cold(script,s){
   const engine=new lib.PineTS({async getMarketData(){return s.bars.map(x=>({...x}))},async getSymbolInfo(){return {...meta,tickerid:s.symbol}}},s.symbol,s.timeframe,s.bars.length);
   engine.setExecutionTimeout(5000);engine.setMaxLoops(500000);
   const c=await engine.run(new lib.Indicator(script),undefined,undefined,{sourceMode:'nativePine'});
   return {entries:Object.entries(c.plots).map(([id,payload])=>({id,payload})),metadata:{overlay:c.indicator.overlay,title:c.indicator.title}};
 }
 const dt=900000,end=Math.floor(originalClock()/dt)*dt+dt;
 const bar=i=>{const open=100+Math.sin(i/3),openTime=end+(i-3000)*dt;
   return {openTime,closeTime:openTime+dt,open,high:open+2,low:open-2,close:open,volume:i+1};};
 async function trial(name,script,n,patched){
   const id=name+(patched?'Candidate':'Stock'),study={id,source:script,cacheable:false};
   const s={epoch:id,symbol:'SHFE:rb',symbolInfo:meta,timeframe:'15',bars:Array.from({length:n},(_,i)=>bar(3000-n+i))};
   let offset=end-dt/2-originalClock();
   // Only move the market clock BETWEEN calls. Elapsed time is never frozen.
   Date.now=()=>originalClock()+offset;
   const undo=patched?installIsolationExperiment(lib.PineTS):()=>{};
   const res={id,ms:[],referenceMs:[],differences:[],values:[],tail:0};
   try{
    for(const phase of ['initial','tick1','tick2','confirm+append','tick3']){
      if(phase==='confirm+append'){offset+=dt;s.bars.push(bar(3000));}
      if(phase.startsWith('tick')){
        const b=s.bars.at(-1);b.close=b.open+(phase==='tick2'?-1.5:1.25);b.volume++;
      }
      s.revision=phase;
      qihuiLWInstall({...s,bars:s.bars.map(x=>({...x}))});
      const before=qihuiLWStats(),start=performance.now();
      const frame=await qihuiLWEvaluate(study,true,true);
      res.ms.push(Math.round((performance.now()-start)*100)/100);
      res.tail+=qihuiLWStats().tail-before.tail;
      const model=QihuiProject(frame,s.bars);
      if(model.unsupported.length)throw Error(model.unsupported.join(','));
      const values=Object.fromEntries(model.series.map(v=>[v.title,v.data.at(-1)?.value]));
      if(name==='IP'){
        const expected=[1,2,3,1,2][res.ms.length-1];
        const d=diff(values,{Plain:s.bars.length,Intrabar:expected,Persistent:expected});
        res.values.push(Object.values(values));if(d)res.differences.push([phase,...d]);
      }else{
        const t=performance.now();
        const ref=await cold(script,s);
        res.referenceMs.push(Math.round(performance.now()-t));
        const expected=QihuiProject(ref,s.bars);
        if(name==='Refs'){
          const mismatch=model.series.filter((v,i)=>diff(v,expected.series[i])).map(v=>v.title);
          if(mismatch.length)res.values.push([phase,mismatch]);
        }
        for(const key of ['series','fills','paints','markers','labels','tables','drawings','unsupported']){
          const d=diff(model[key],expected[key],key);if(d)res.differences.push([phase,...d]);
        }
        if(name==='BRT'){
          res.counts=[model.series.length,model.labels.length,model.tables.length,model.markers.length];
          // Also compare hidden signal and anchor plots, before rendering.
          const ordinary=f=>f.entries.filter(e=>!e.id.startsWith('__'));
          const d=diff(ordinary(frame),ordinary(ref),'raw');if(d)res.differences.push([phase,...d]);
        }
      }
    }
   }catch(e){res.error=String(e);}finally{undo();Date.now=originalClock;}
   rows.push(res);report(JSON.stringify(res));
 }
 for(const patched of [false,true]){
   if(mode!=='brt'){await trial('Refs',objects,64,patched);await trial('IP',counters,64,patched);}
   if(mode!=='small')await trial('BRT',brt,3000,patched);
 }
 const ok=rows.every(r=>!r.error&&r.tail===4)&&rows.filter(r=>r.id.endsWith('Candidate')).every(r=>!r.differences.length);
 return {ok,rows};
};
