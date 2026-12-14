const assert=require('node:assert/strict');
const fs=require('node:fs'), vm=require('node:vm'), path=require('node:path');
const bundle=fs.readFileSync(process.argv[2],'utf8');
const read=name=>fs.readFileSync(path.join(__dirname,name),'utf8');
function worker(multi=false) {
  const ctx=vm.createContext({console});
  vm.runInContext(read('offline-runtime.js'),ctx);
  vm.runInContext(bundle,ctx);
  if(multi)vm.runInContext(read('lightweight-session-runtime.js'),ctx);
  return ctx;
}
const epoch='initial';
const bars=Array.from({length:1200},(_,i)=>{
  const open=100+Math.sin(i/3),openTime=1700000000000+i*60000;
  return {open,high:open+2,low:open-2,close:open,volume:i,openTime,closeTime:openTime+60000};
});
const metadata={mintick:1,minmove:1,pricescale:1,timezone:'Asia/Shanghai',type:'futures',currency:'CNY',prefix:'SHFE',ticker:'rb',description:'rb'};
const source=expr=>'//@version=6\nindicator("Parity")\n'+expr;
const studies=[
  {id:'EMA',source:source('plot(ta.ema(close,20),"EMA")'),cacheable:true},
  {id:'MACD',source:source('[m,s,h]=ta.macd(close,12,26,9)\nplot(m,"DIFF")\nplot(s,"DEA")\nplot(h,"MACD")'),cacheable:true},
  {id:'ROC',source:source('plot(ta.roc(close,12),"ROC")'),cacheable:true},
  {id:'BRT',source:read('fixtures/uptrick-brt.pine'),cacheable:false}
];
// PineTS allocates opaque object handles over a JSContext lifetime. A fresh
// context restarts their counters. Normalize only label/table handle IDs,
// preserving identity relationships and all values, timestamps and attributes.
function canonicalDrawingHandles(frame){
  const copy=structuredClone(frame);
  for(const entry of copy.entries){
    if(!['__labels__','__tables__'].includes(entry.id))continue;
    const ids=new Map();
    for(const sample of entry.payload.data || []){
      if(!Array.isArray(sample.value))continue;
      for(const object of sample.value){
        if(!object || typeof object.id!=='number')continue;
        if(!ids.has(object.id))ids.set(object.id,ids.size);
        object.id=ids.get(object.id);
      }
    }
  }
  return copy;
}
// Exercise host retry policy independently with a deterministic fake engine.
// Real pinned Pine parity below remains mandatory and unchanged.
async function retryPolicy(){
  let now=100000, runs=0;
  const ctx=vm.createContext({console});
  ctx.clock=()=>now;
  ctx.runCount=()=>++runs;
  vm.runInContext(`
    Date.now=clock;
    globalThis.PineTSLib={
      Indicator:class {constructor(source){this.source=source;this.input={}} getInputsMeta(){return []}},
      PineTS:class {
        setExecutionTimeout(){} setMaxLoops(){}
        async run(indicator){
          runCount();
          if(indicator.source.includes("TIMEOUT"))throw Error("Script execution deadline exceeded.");
          return {indicator:{title:"ok",overlay:false},plots:{}};
        }
      }
    };
  `,ctx);
  vm.runInContext(read('lightweight-session-runtime.js'),ctx);
  const snapshot={epoch:'retry',revision:'0',symbol:'SHFE:rb',timeframe:'1',symbolInfo:metadata,bars:bars.slice(0,3)};
  ctx.qihuiLWInstall(snapshot);
  const slow={id:'slow',source:source('// TIMEOUT'),cacheable:false};
  const fast={id:'fast',source:source('plot(close)'),cacheable:true};
  await assert.rejects(ctx.qihuiLWEvaluate(slow),/deadline/);
  assert.equal(runs,1);
  await assert.rejects(ctx.qihuiLWEvaluate(slow),/deferred/);
  assert.equal(runs,1);
  await ctx.qihuiLWEvaluate(fast);
  assert.equal(runs,2);
  now+=5001;
  await assert.rejects(ctx.qihuiLWEvaluate(slow),/deadline/);
  assert.equal(runs,3);
  now+=5001;
  await assert.rejects(ctx.qihuiLWEvaluate(slow),/deferred/);
  assert.equal(runs,3);
  ctx.qihuiLWInstall({...snapshot,epoch:'retry-new'});
  await assert.rejects(ctx.qihuiLWEvaluate(slow),/deadline/);
  assert.equal(runs,4);
  console.log('LIGHTWEIGHT_TIMEOUT_BACKOFF_OK');
}
async function arrayReplayPolicy(){
  const multi=worker(true);
  const history=bars.slice(0,32).map(b=>({...b}));
  const snapshot={epoch:'array-safe',revision:'0',symbol:'SHFE:rb',timeframe:'1',symbolInfo:metadata,bars:history};
  const script={id:'mutable',source:source([
    'var array<float> state = array.new_float(1, 0.0)',
    'if bar_index == 31 and close <= open',
    '    array.set(state, 0, 1.0)',
    'plot(array.get(state, 0), title="State")'
  ].join('\n')),cacheable:false};
  multi.qihuiLWInstall(structuredClone(snapshot));
  const value=f=>JSON.parse(f).entries.find(e=>e.payload.title==='State').payload.data.at(-1).value;
  assert.equal(value(await multi.qihuiLWEvaluate(script)),1);
  const last=history.at(-1);
  history[history.length-1]={...last,close:last.open+0.1,volume:last.volume+1};
  snapshot.revision='1';
  multi.qihuiLWInstall(structuredClone(snapshot));
  assert.equal(value(await multi.qihuiLWEvaluate(script)),0);
  const stats=multi.qihuiLWStats();
  assert.equal(stats.tail,0);
  assert.equal(stats.full,2);
  assert.equal(stats.exactReplay,1);
  assert.equal(stats.compiled,1);
  console.log('LIGHTWEIGHT_MUTABLE_ARRAY_EXACT_REPLAY_OK');
}
async function demandParity(){
  const active=worker(true),brt=studies.at(-1);
  const custom={id:'scalar',source:source('plot(ta.ema(close,20))'),cacheable:false};
  const volume={id:'volume',source:source('plot(volume)'),cacheable:true};
  const snapshot={epoch:'demand',revision:'0',symbol:'SHFE:rb',timeframe:'15',symbolInfo:metadata,
    bars:bars.slice(100,300).map(b=>({...b,openTime:b.openTime*15-14*bars[0].openTime,
      closeTime:b.closeTime*15-14*bars[0].openTime}))};
  const history=bars.slice(0,100).map(b=>({...b,openTime:b.openTime*15-14*bars[0].openTime,
    closeTime:b.closeTime*15-14*bars[0].openTime}));
  async function step(label){
    snapshot.revision=label;
    active.qihuiLWInstall(structuredClone(snapshot));
    const cold=worker(true);
    cold.qihuiLWInstall(structuredClone(snapshot));
    for(const study of [brt,custom,volume]){
      const actual=canonicalDrawingHandles(JSON.parse(await active.qihuiLWEvaluate(study)));
      const expected=canonicalDrawingHandles(JSON.parse(await cold.qihuiLWEvaluate(study)));
      assert.deepEqual(actual,expected,label+' '+study.id);
    }
    return active.qihuiLWStats();
  }
  await step('initial200');
  const duplicate=await step('same data');
  assert.equal(duplicate.hits,3);
  snapshot.bars.at(-1).volume++;
  const tick=await step('volume only');
  assert.equal(tick.hits,5);
  snapshot.bars.at(-1).close+=0.25;
  const price=await step('price');
  assert.equal(price.tail,tick.tail+2);
  assert.equal(price.full,tick.full+1);
  const last=snapshot.bars.at(-1);
  snapshot.bars.push({...last,openTime:last.closeTime,closeTime:last.closeTime+900000});
  const added=await step('rollover');
  snapshot.bars.unshift(...history);
  const back=await step('prepend100');
  assert.equal(back.full,added.full+3);
  snapshot.bars[20].close+=0.5;
  const corrected=await step('correction');
  assert.equal(corrected.full,back.full+3);
  console.log('LW_DEMAND_RECURSIVE_PARITY_OK',JSON.stringify(corrected));
}
async function main(){
  await demandParity();
  await retryPolicy();
  await arrayReplayPolicy();
  const multi=worker(true);
  let market={epoch,revision:'0',symbol:'SHFE:rb',timeframe:'1',symbolInfo:metadata,bars};
  async function compare(label, subset=studies){
    multi.qihuiLWInstall(structuredClone(market));
    for(const study of subset){
      const actual=JSON.parse(await multi.qihuiLWEvaluate(study));
      const cold=worker();
      const plots=await cold.qihuiRunPine(structuredClone({...market,source:study.source,inputJSON:study.inputJSON}));
      const expected=JSON.parse(JSON.stringify({entries:Object.entries(plots).map(([id,payload])=>({id,payload})),metadata:cold.qihuiPineMetadata()}));
      assert.deepEqual(canonicalDrawingHandles(actual),canonicalDrawingHandles(expected),label+' '+study.id);
    }
    console.log(label,JSON.stringify(multi.qihuiLWStats()));
  }
  await compare('initial');
  const before=multi.qihuiLWStats();
  await compare('same revision',studies.slice(0,3));
  assert.equal(multi.qihuiLWStats().hits-before.hits,3);
  for(let i=1;i<=3;i++){
    bars[bars.length-1]={...bars.at(-1),close:bars.at(-1).open+i/10};
    market.revision=String(i);
    await compare('tail '+i);
  }
  assert.ok(multi.qihuiLWStats().tail>=9,'native tail reuse across alternating studies');
  const t=bars.at(-1).openTime+60000;
  bars.push({...bars.at(-1),openTime:t,closeTime:t+60000});
  market.revision='4';await compare('append');
  bars[15]={...bars[15],close:bars[15].open+1};
  market.revision='5';await compare('historical correction');
  const valid=multi.qihuiLWStats().sessions;
  await assert.rejects(multi.qihuiLWEvaluate({id:'bad',source:'invalid',cacheable:false}));
  assert.equal(multi.qihuiLWStats().sessions,valid);
  market={...market,epoch:'new',revision:'0'};
  await compare('new epoch',studies.slice(0,1));
  assert.equal(multi.qihuiLWStats().sessions,1);
  console.log('LIGHTWEIGHT_MULTI_SESSION_PARITY_OK');
}
main().catch(e=>{console.error(e);process.exitCode=1;});
