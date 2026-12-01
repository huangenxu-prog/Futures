const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ctx = vm.createContext({console});
for (const file of [path.join(__dirname,'offline-runtime.js'), process.argv[2]]) {
  vm.runInContext(fs.readFileSync(file,'utf8'),ctx);
}
const bars = Array.from({length:400},(_,i)=>{
  const close=100+15*Math.sin(i/10), openTime=1700000000000+i*60000;
  return {open:close,high:close+1,low:close-1,close,volume:i+10,openTime,closeTime:openTime+60000};
});
async function run(file) {
  const source=fs.readFileSync(path.join(process.argv[3],file+'.pine'),'utf8');
  return ctx.qihuiRunPine({source,bars,symbol:'TEST:FIXTURE',timeframe:'1'});
}
async function main() {
  const obv=await run('volume/on_balance_volume');
  let total=0;
  for (let i=1;i<bars.length;i++) {
    total+=Math.sign(bars[i].close-bars[i-1].close)*bars[i].volume;
    assert.equal(obv.OBV.data[i].value,total);
  }
  assert.equal(new Set(obv.OBV.data.map(p=>p.options.color)).size,2);
  const weighted=await run('movings/sine_weighted_moving_average');
  const weights=Array.from({length:14},(_,i)=>Math.sin((i+1)*Math.PI/15));
  const sum=weights.reduce((s,v)=>s+v);
  for(let i=0;i<bars.length;i++){
    const reference=weights.reduce((s,v,j)=>s+v*(bars[i-j]?.close??bars[i].close),0)/sum;
    assert.ok(Math.abs(weighted.SWMA.data[i].value-reference)<1e-7,'SWMA at '+i);
  }
  const stop=await run('trailing_stops/chandelier_exit');
  let atr,prevLong,prevShort,dir=1;
  const buy=[],sell=[],ranges=[];
  for(let i=0;i<bars.length;i++){
    const b=bars[i],prior=bars[i-1]?.close??b.close;
    ranges.push(Math.max(b.high-b.low,Math.abs(b.high-prior),Math.abs(b.low-prior)));
    if(i<21)continue;
    atr=atr===undefined?ranges.reduce((s,v)=>s+v)/22:(atr*21+ranges[i])/22;
    const closes=bars.slice(i-21,i+1).map(k=>k.close);
    let long=Math.max(...closes)-3*atr,short=Math.min(...closes)+3*atr;
    const baseLong=prevLong??long,baseShort=prevShort??short;
    if(prior>baseLong)long=Math.max(long,baseLong);
    if(prior<baseShort)short=Math.min(short,baseShort);
    const next=b.close>baseShort?1:b.close<baseLong?-1:dir;
    if(next!==dir)(next===1?buy:sell).push(b.openTime);
    const value=stop[next===1?'Long Stop':'Short Stop'].data[i].value;
    assert.ok(Math.abs(value-(next===1?long:short))<1e-7,'stop at '+i);
    dir=next;prevLong=long;prevShort=short;
  }
  for(const [title,expected] of [['Buy Label',buy],['Sell Label',sell]]){
    assert.ok(expected.length>0);
    assert.deepEqual(Array.from(stop[title].data.filter(p=>Number.isFinite(p.value)),p=>p.time),expected);
  }
  console.log('Public originals: OBV and SWMA numerical series, Chandelier stop and signals passed',buy.length,sell.length);
}
main().catch(e=>{console.error(e);process.exitCode=1;});
