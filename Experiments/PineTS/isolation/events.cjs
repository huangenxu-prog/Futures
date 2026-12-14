// Independent PineTS 0.14.0 lab. Never included in App resources.
const fs=require('node:fs'),vm=require('node:vm'),path=require('node:path'),crypto=require('node:crypto');
const root=path.resolve(process.argv[2]),read=p=>fs.readFileSync(path.join(root,p),'utf8');
if(crypto.createHash('sha256').update(read('PineRuntime/pinets.js')).digest('hex')!=='0566f4af419ec9cbed3f7dbcd8957d051c85948ea388cd6c528fa9af6e517259')throw Error('Unexpected runtime');
for(const f of ['PineRuntime/offline-runtime.js','PineRuntime/pinets.js','PineRuntime/lightweight-session-runtime.js','vela-objects.js','projection.js'])
 vm.runInThisContext(read(f),{filename:f});
vm.runInThisContext(fs.readFileSync(path.join(__dirname,'isolation.js'),'utf8'),{filename:'isolation.js'});
const lib=PineTSLib,wall=Date.now,dt=900000,end=Math.floor(wall()/dt)*dt+dt;
const meta={mintick:0.25,minmove:1,pricescale:4,pointvalue:10,mincontract:null,timezone:'Asia/Shanghai',type:'futures',currency:'CNY',prefix:'SHFE',ticker:'rb',tickerid:'SHFE:rb',description:'rb'};
const symbol='SHFE:rb',timeframe='15';
const copy=bars=>bars.map(b=>({...b}));
const bar=(i,open,close,high=Math.max(open,close)+0.25,low=Math.min(open,close)-0.25)=>({openTime:end+(i-3000)*dt,closeTime:end+(i-2999)*dt,open,close,high,low,volume:100+i});
const forming=end-dt/2,confirmed=end+dt/2;
const t=bar(2999,104,104).openTime;
const brtBars=Array.from({length:3000},(_,i)=>i===2998?bar(i,100,104):i===2999?bar(i,104,104):bar(i,100,100,101,99));
const snap=(name,bars,clock)=>({name,bars:copy(bars),clock});
const trace=[snap('initial',brtBars,forming)];
brtBars.at(-1).high=130;brtBars.at(-1).volume++;
trace.push(snap('forming-spike',brtBars,forming));
brtBars.at(-1).high=131;brtBars.at(-1).volume++;
trace.push(snap('forming-repeat',brtBars,forming));
brtBars.at(-1).volume++;
trace.push(snap('confirm-hit',brtBars,confirmed));
// An official correction to the latest closed bar must undo discarded TP state.
brtBars.at(-1).high=104.25;brtBars.at(-1).volume++;
trace.push(snap('confirmed-correction',brtBars,confirmed));
brtBars.at(-1).high=131;brtBars.at(-1).volume++;
brtBars.push(bar(3000,104,104));
trace.push(snap('append-revised-confirmed',brtBars,confirmed));
brtBars.at(-1).close=103.5;brtBars.at(-1).low=103.25;brtBars.at(-1).volume++;
trace.push(snap('next-forming',brtBars,confirmed));

const nestedSource='//@version=6\nindicator("Nested rollback")\n'+[
 'type Point','    float v','type Holder','    Point inner','    array<float> values',
 'var Holder h = Holder.new(Point.new(0.0), array.new_float(1, 0.0))',
 'var Point alias = h.inner',
 'var map<string,float> totals = map.new<string,float>()',
 'if barstate.isfirst','    map.put(totals, "k", 0.0)',
 'alias.v := alias.v + close',
 'array.set(h.values, 0, array.get(h.values, 0) + close)',
 'map.put(totals, "k", map.get(totals, "k") + close)',
 'if close > open','    h.inner := Point.new(close)',
 'plot(h.inner.v, "Inner")','plot(alias.v, "Alias")',
 'plot(array.get(h.values, 0), "NestedArray")','plot(map.get(totals, "k"), "MapAccumulation")'
].join('\n');
const nestedBars=Array.from({length:64},(_,i)=>bar(2936+i,100,100));
const nestedTrace=[snap('initial',nestedBars,forming)];
nestedBars.at(-1).close=101;nestedBars.at(-1).high=101.25;nestedBars.at(-1).volume++;
nestedTrace.push(snap('replace-child',nestedBars,forming));
nestedBars.at(-1).close=99;nestedBars.at(-1).low=98.75;nestedBars.at(-1).volume++;
nestedTrace.push(snap('discard-replacement',nestedBars,forming));
nestedBars.at(-1).close=101;nestedBars.at(-1).volume++;
nestedTrace.push(snap('replace-again',nestedBars,forming));
nestedBars.push(bar(3000,100,100));
nestedTrace.push(snap('append',nestedBars,confirmed));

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
function canonical(frame,bars){
 const model=QihuiProject(frame,bars);
 if(model.unsupported.length)throw Error('Unsupported '+model.unsupported.join(','));
 return {model,ordinary:frame.entries.filter(e=>!e.id.startsWith('__'))};
}
function countTP(result){
 return result.model.markers.filter(m=>m.shape==='xcross'&&m.time===t/1000).length;
}
function setClock(clock){const offset=clock-wall();Date.now=()=>wall()+offset;}
async function reference(source,event){
 setClock(event.clock);
 const engine=new lib.PineTS({async getMarketData(){return copy(event.bars)},async getSymbolInfo(){return {...meta}}},symbol,timeframe,event.bars.length);
 engine.setExecutionTimeout(5000);engine.setMaxLoops(500000);
 const c=await engine.run(new lib.Indicator(source),undefined,undefined,{sourceMode:'nativePine'});
 return canonical({entries:Object.entries(c.plots).map(([id,payload])=>({id,payload})),metadata:{title:c.indicator.title,overlay:c.indicator.overlay===true}},event.bars);
}
async function run(name,source,events){
 const references=[];
 for(const e of events)references.push(await reference(source,e));
 const tp=name==='BRT';
 const oracleTP=tp?references.map(countTP):[];
 // Never call the case passed just because both executions omit signals.
 const coverage=!tp||(oracleTP[0]===0&&oracleTP[1]===0&&oracleTP[2]===0&&oracleTP[3]>0&&oracleTP[4]===0&&oracleTP[5]>0&&oracleTP[6]===oracleTP[5]&&references[0].model.labels.length>0);
 console.log('LW_ISOLATION_ORACLE '+JSON.stringify({name,coverage,oracleTP,initialLabels:references[0].model.labels.length}));
 const results=[];
 for(const patched of [false,true]){
   const id=name+(patched?'Candidate':'Stock'),undo=patched?installIsolationExperiment(lib.PineTS):()=>{};
   const result={id,rows:[],errors:[],full:0,tail:0};
   try{
     for(let i=0;i<events.length;i++){
       const e=events[i];setClock(e.clock);
       qihuiLWInstall({epoch:id,revision:e.name,symbol,symbolInfo:meta,timeframe,bars:copy(e.bars)});
       const before=qihuiLWStats(),start=performance.now();
       const raw=await qihuiLWEvaluate({id,source,cacheable:false},true,true);
       const after=qihuiLWStats(),actual=canonical(raw,e.bars);
       const d=firstDiff(references[i],actual);
       result.full+=after.full-before.full;result.tail+=after.tail-before.tail;
       result.rows.push({phase:e.name,ms:Math.round((performance.now()-start)*100)/100,full:after.full-before.full,tail:after.tail-before.tail,tp:tp?countTP(actual):undefined,difference:d});
       if(d)result.errors.push(e.name);
     }
   }catch(e){result.errors.push(String(e));}
   finally{undo();Date.now=wall;}
   result.pass=coverage&&result.rows.length===events.length&&result.errors.length===0&&result.full===1&&result.tail===events.length-1;
   results.push(result);console.log('LW_ISOLATION_EVENTS '+JSON.stringify(result));
 }
 return {name,coverage,results,pass:results[1].pass};
}
(async()=>{
 const results=[];
 try{
   // Continue BRT independently if nested UDT exposes another unsupported path.
   for(const [name,source,events] of [['Nested',nestedSource,nestedTrace],['BRT',read('uptrick-brt.pine'),trace]]){
     try{results.push(await run(name,source,events));}
     catch(e){results.push({name,pass:false,error:String(e)});console.error(name,e);}
     finally{Date.now=wall;}
   }
   const pass=results.length===2&&results.every(r=>r.pass);
   console.log('LW_ISOLATION_EVENT_RESULT '+JSON.stringify({pass,results}));
   if(!pass)process.exitCode=1;
 }finally{Date.now=wall;}
})().catch(e=>{console.error(e);process.exitCode=1;});
