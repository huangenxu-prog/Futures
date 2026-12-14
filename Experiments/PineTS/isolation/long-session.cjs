// Separate, offline lab; never import into production.
const fs=require('node:fs'),vm=require('node:vm'),path=require('node:path'),crypto=require('node:crypto');
const root=path.resolve(process.argv[2]),read=p=>fs.readFileSync(path.join(root,p),'utf8');
const stock=read('PineRuntime/pinets.js');
if(crypto.createHash('sha256').update(stock).digest('hex')!=='0566f4af419ec9cbed3f7dbcd8957d051c85948ea388cd6c528fa9af6e517259')throw Error('Unexpected stock runtime');
for(const f of ['PineRuntime/offline-runtime.js','PineRuntime/pinets.js','vela-objects.js','projection.js'])
 vm.runInThisContext(read(f),{filename:f});
vm.runInThisContext(fs.readFileSync(path.join(__dirname,'isolation.js'),'utf8'),{filename:'isolation.js'});
const adapter=read('PineRuntime/lightweight-session-runtime.js');
const cap='s.updates<32';
if(adapter.split(cap).length!==2)throw Error('Unexpected adapter cap');
// This in-memory-only change is necessary to exercise the same session beyond
// 32 tails. The production cap is unchanged and cannot be removed on this test alone.
vm.runInThisContext(adapter.replace(cap,'s.updates<128'),{filename:'lab-adapter-extended-limit.js'});
const lib=PineTSLib,wall=Date.now,dt=900000,end=Math.floor(wall()/dt)*dt+dt;
const symbol='SHFE:rb',timeframe='15';
const info={mintick:0.25,minmove:1,pricescale:4,pointvalue:10,mincontract:null,timezone:'Asia/Shanghai',type:'futures',currency:'CNY',prefix:'SHFE',ticker:'rb',tickerid:symbol,description:'rb'};
const copy=rows=>rows.map(x=>({...x}));
const bar=(i,o,c,h=Math.max(o,c)+0.25,l=Math.min(o,c)-0.25)=>({openTime:end+(i-3000)*dt,closeTime:end+(i-2999)*dt,open:o,close:c,high:h,low:l,volume:100+i});
const forming=end-dt/2,confirmed=end+dt/2;
const setClock=clock=>{const offset=clock-wall();Date.now=()=>wall()+offset;};
const snapshot=(name,bars,clock)=>({name,bars:copy(bars),clock});
function firstDiff(a,b,p='root'){
 if(Object.is(a,b))return null;
 if(!a||!b||typeof a!=='object'||typeof b!=='object')return {path:p,expected:String(a),actual:String(b)};
 const ak=Object.keys(a),bk=Object.keys(b);
 if(ak.length!==bk.length)return {path:p,expectedKeys:ak.length,actualKeys:bk.length};
 for(const k of ak){
   if(!Object.hasOwn(b,k))return {path:p,missing:k};
   const d=firstDiff(a[k],b[k],p+'.'+k);if(d)return d;
 }
 return null;
}
function canonical(raw,bars){
 const model=QihuiProject(raw,bars);
 if(model.unsupported.length)throw Error('Unsupported '+model.unsupported.join(','));
 return {model,ordinary:raw.entries.filter(e=>!e.id.startsWith('__'))};
}
async function cold(source,event){
 setClock(event.clock);
 const p=new lib.PineTS({async getMarketData(){return copy(event.bars)},async getSymbolInfo(){return {...info}}},symbol,timeframe,event.bars.length);
 p.setExecutionTimeout(5000);p.setMaxLoops(500000);
 const c=await p.run(new lib.Indicator(source),undefined,undefined,{sourceMode:'nativePine'});
 return canonical({entries:Object.entries(c.plots).map(([id,payload])=>({id,payload})),metadata:{title:c.indicator.title,overlay:c.indicator.overlay===true}},event.bars);
}
async function update(id,source,e){
 setClock(e.clock);
 qihuiLWInstall({epoch:id,revision:e.name,symbol,symbolInfo:info,timeframe,bars:copy(e.bars)});
 const before=qihuiLWStats(),start=performance.now();
 const raw=await qihuiLWEvaluate({id,source,cacheable:false},true,true);
 const elapsed=performance.now()-start,after=qihuiLWStats();
 return {raw,ms:Math.round(elapsed*100)/100,full:after.full-before.full,tail:after.tail-before.tail};
}
function makeTrace(n,brt){
 const rows=Array.from({length:n},(_,i)=>{
   const idx=3000-n+i;
   return brt?(idx===2998?bar(idx,100,104):idx===2999?bar(idx,104,104):bar(idx,100,100,101,99)):bar(idx,100,100);
 });
 const trace=[snapshot('initial',rows,forming)];
 for(let k=1;k<=50;k++){
   const last=rows.at(-1);
   last.close=last.open+Math.sin(k/3);
   last.high=Math.max(last.high,last.close,brt?104+k*0.6:100.25);
   last.low=Math.min(last.low,last.close-0.25);
   last.volume++;
   trace.push(snapshot('tick-'+k,rows,forming));
 }
 rows.at(-1).volume++;
 trace.push(snapshot('confirm',rows,confirmed));
 rows.push(bar(3000,rows.at(-1).close,rows.at(-1).close));
 trace.push(snapshot('append',rows,confirmed));
 rows.at(-1).close+=0.25;rows.at(-1).high=Math.max(rows.at(-1).high,rows.at(-1).close);rows.at(-1).volume++;
 trace.push(snapshot('next-tick',rows,confirmed));
 return trace;
}
function stats(times){
 const s=times.slice().sort((a,b)=>a-b),q=p=>s[Math.max(0,Math.ceil(s.length*p)-1)];
 return {n:s.length,p50:q(.5),p95:q(.95),p99:q(.99),max:s.at(-1)};
}
async function brt(){
 const events=makeTrace(3000,true),source=read('uptrick-brt.pine'),id='BRTLongCandidate';
 // Compute stock oracles before installing the candidate; retain only exact
 // canonical digests and TP coverage, not fifty large live contexts.
 function normalize(v){
   if(v===undefined)return {__labValue:'undefined'};
   if(typeof v==='number'&&!Number.isFinite(v))return {__labValue:String(v)};
   if(typeof v==='number'&&Object.is(v,-0))return {__labValue:'-0'};
   if(Array.isArray(v))return v.map(normalize);
   if(v&&typeof v==='object')return Object.fromEntries(Object.keys(v).sort().map(k=>[k,normalize(v[k])]));
   return v;
 }
 const digest=v=>crypto.createHash('sha256').update(JSON.stringify(normalize(v))).digest('hex');
 let full=0,tail=0,initialMs=null,coverage=0;const times=[],errors=[],references=[];
 const t=events[0].bars.at(-1).openTime/1000;
 for(const e of events){
   const expected=await cold(source,e);
   references.push({digest:digest(expected),tp:expected.model.markers.filter(m=>m.shape==='xcross'&&m.time===t).length});
 }
 const undo=installIsolationExperiment(lib.PineTS);
 try{
   for(let i=0;i<events.length;i++){
     const e=events[i],expected=references[i],u=await update(id,source,e);
     const actual=canonical(u.raw,e.bars),hash=digest(actual);
     full+=u.full;tail+=u.tail;
     if(i===0)initialMs=u.ms;else times.push(u.ms);
     const tp=expected.tp;
     if(e.name==='confirm')coverage=tp;
     const difference=expected.digest===hash?null:{expected:expected.digest,actual:hash};
     if(difference)errors.push({phase:e.name,difference});
     console.log('LW_LONG_BRT_EVENT '+JSON.stringify({phase:e.name,ms:u.ms,full:u.full,tail:u.tail,tp,difference}));
   }
 }finally{undo();Date.now=wall;}
 const report={pass:coverage>0&&errors.length===0&&full===1&&tail===events.length-1,events:events.length,full,tail,initialMs,updates:stats(times),confirmedTP:coverage,errors};
 console.log('LW_LONG_BRT_RESULT '+JSON.stringify(report));return report;
}
const ipSource='//@version=6\nindicator("Intrabar explicit trace")\n'+[
 'var int plain=0','varip int intra=0','varip int total=0','varip array<int> seen=array.new_int(1,0)',
 'if barstate.isnew','    intra := 0','    array.set(seen,0,0)',
 'plain += 1','intra += 1','total += 1','array.set(seen,0,array.get(seen,0)+1)',
 'plot(plain,"Plain")','plot(intra,"Intrabar")','plot(total,"Total")','plot(array.get(seen,0),"Persistent")'
].join('\n');
function values(raw,time){
 const result={};
 for(const {payload} of raw.entries){
   if(['Plain','Intrabar','Total','Persistent'].includes(payload.title)){
     result[payload.title]=payload.data.find(x=>x.time===time)?.value;
   }
 }
 return result;
}
async function intrabar(){
 const events=makeTrace(64,false),id='IPLongCandidate';
 const oldTime=events[0].bars.at(-1).openTime,errors=[];
 let full=0,tail=0;
 // A cold final OHLC replay is not the oracle for varip. This explicit live
 // event sequence counts one script execution per delivered update. Closing
 // tick already ran; appending must not count that same old bar again.
 const undo=installIsolationExperiment(lib.PineTS);
 try{
   for(let i=0;i<events.length;i++){
     const e=events[i],u=await update(id,ipSource,e);full+=u.full;tail+=u.tail;
     const current=e.bars.at(-1).openTime;
     const intra=i<=51?i+1:i-51;
     const expected={Plain:e.bars.length,Intrabar:intra,Total:64+i,Persistent:intra};
     const actual=values(u.raw,current),difference=firstDiff(expected,actual);
     const oldExpected={Plain:64,Intrabar:52,Total:115,Persistent:52};
     const previous=i>=52?firstDiff(oldExpected,values(u.raw,oldTime)):null;
     if(difference||previous)errors.push({phase:e.name,difference,previous});
     if(i===0||i>=50||difference||previous)console.log('LW_LONG_IP_EVENT '+JSON.stringify({phase:e.name,actual,expected,difference,previous}));
   }
 }finally{undo();Date.now=wall;}
 const report={pass:errors.length===0&&full===1&&tail===events.length-1,events:events.length,full,tail,errors};
 console.log('LW_LONG_IP_RESULT '+JSON.stringify(report));return report;
}
(async()=>{
 const reports={};
 for(const [name,fn] of [['brt',brt],['intrabar',intrabar]]){
   try{reports[name]=await fn()}catch(e){reports[name]={pass:false,error:String(e)};console.error(name,e)}finally{Date.now=wall;}
 }
 const pass=Object.values(reports).every(r=>r.pass);
 console.log('LW_LONG_SESSION_RESULT '+JSON.stringify({pass,reports}));
 if(!pass)process.exitCode=1;
})().catch(e=>{console.error(e);process.exitCode=1});
