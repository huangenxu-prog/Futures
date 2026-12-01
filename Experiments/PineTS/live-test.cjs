const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const bundle = fs.readFileSync(process.argv[2], 'utf8');
const host = fs.readFileSync(path.join(__dirname, 'offline-runtime.js'), 'utf8');
function worker() {
  const ctx = vm.createContext({console});
  vm.runInContext(host, ctx);
  vm.runInContext(bundle, ctx);
  return ctx;
}
const bars = Array.from({length:1200}, (_, i) => {
  const open = 100 + Math.sin(i/3);
  const openTime = 1700000000000 + 60000*i;
  return {open, close:open, high:open+2, low:open-2, volume:i, openTime, closeTime:openTime+60000};
});
const source = '//@version=6\nindicator("Tail")\nn=input.int(5,"Period")\nvar float total=0\ntotal+=close\nplot(total,"Sum")\nplot(ta.ema(close,n),"EMA")\nplot(barstate.isconfirmed ? 1 : 0,"Confirmed")';
async function main() {
  const engine = worker();
  let request = {source,bars,symbol:'TEST',timeframe:'1'};
  async function compare(label) {
    const start=performance.now();
    const actual=JSON.stringify(await engine.qihuiRunPine(structuredClone(request)));
    const elapsed=performance.now()-start;
    const expected=JSON.stringify(await worker().qihuiRunPine(structuredClone(request)));
    assert.ok(actual===expected,label+' output differs from fresh history');
    console.log(label, elapsed.toFixed(1)+'ms');
    return JSON.parse(actual);
  }
  await compare('cold history');
  const end=bars.length-1;
  for(let i=1;i<=5;i++){
    bars[end]={...bars[end],close:bars[end].open+i/10};
    await compare('same bar '+i);
  }
  const openTime=Date.now()-500;
  bars.push({...bars[end],openTime,closeTime:openTime+60000});
  assert.equal((await compare('new forming bar')).Confirmed.data.at(-1).value,0);
  bars[bars.length-1]={...bars.at(-1),closeTime:Date.now()-1};
  assert.equal((await compare('confirmed bar')).Confirmed.data.at(-1).value,1);
  bars[15]={...bars[15],close:bars[15].open+1};
  await compare('corrected history');
  const before=(await compare('default parameter')).EMA.data.at(-1).value;
  request={...request,inputs:{in_0:20}};
  assert.notEqual((await compare('parameter change')).EMA.data.at(-1).value,before);
  request={...request,symbol:'SECOND',timeframe:'5'};
  await compare('symbol and period change');
}
main().catch(error=>{console.error(error);process.exitCode=1;});
