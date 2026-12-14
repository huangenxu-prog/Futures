// Minimal upstream-only reproducer. No Qihui session or wire adapter.
// Exit success only when the known defect is reproduced, and print the
// complete comparison. A future fixed upstream release needs a new gate.
const assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const ctx=vm.createContext({console});
vm.runInContext(fs.readFileSync(path.join(__dirname,'offline-runtime.js'),'utf8'),ctx);
vm.runInContext(fs.readFileSync(process.argv[2],'utf8'),ctx);
const source=[
  '//@version=6','indicator("Array rollback")',
  'var array<float> state = array.new_float(1, 0.0)',
  'if bar_index == 31 and close <= open',
  '    array.set(state, 0, 1.0)',
  'plot(array.get(state, 0), title="State")',
].join('\n');
const bars=Array.from({length:32},(_,i)=>{
  const open=100+Math.sin(i/3),openTime=1700000000000+i*60000;
  return {open,high:open+2,low:open-2,close:open,volume:i,openTime,closeTime:openTime+60000};
});
const info={mintick:1,minmove:1,pricescale:1,pointvalue:10,mincontract:null,
  timezone:'Asia/Shanghai',type:'futures',currency:'CNY',prefix:'SHFE',ticker:'rb',tickerid:'SHFE:rb',description:'rb'};
function provider(read){
  return {
    async getMarketData(symbol,timeframe,limit,start,end){
      assert.equal(symbol,'SHFE:rb');
      assert.equal(timeframe,'1');
      return read().filter(b=>(start==null||b.openTime>=start)&&(end==null||b.openTime<=end));
    },
    async getSymbolInfo(){return {...info};}
  };
}
function engine(read){
  const result=new ctx.PineTSLib.PineTS(provider(read),'SHFE:rb','1',32);
  result.setExecutionTimeout(5000);result.setMaxLoops(500000);
  return result;
}
const point=(context,time)=>{
  const plot=Object.values(context.plots).find(p=>p.title==='State');
  assert.ok(plot,'State plot missing');
  const points=plot.data.filter(p=>p.time===time);
  assert.ok(points.length,'No current point');
  return {last:points.at(-1).value,points:points.map(p=>p.value)};
};
async function main(){
  let history=bars.map(b=>({...b}));
  const runtime=engine(()=>history);
  const context=await runtime.run(new ctx.PineTSLib.Indicator(source));
  const time=history.at(-1).openTime;
  const initial=point(context,time);
  const b=history.at(-1);
  history=[...history.slice(0,-1),{...b,close:b.open+0.1,volume:b.volume+1}];
  assert.equal(await runtime.updateTail(context),true);
  const tail=point(context,time);
  const independent=engine(()=>history);
  const full=point(await independent.run(new ctx.PineTSLib.Indicator(source)),time);
  const comparison={initial,tail,full,parity:tail.last===full.last};
  console.log('UPSTREAM_ARRAY_ROLLBACK_REPRO',JSON.stringify(comparison));
  assert.equal(initial.last,1);
  assert.equal(full.last,0);
  assert.equal(tail.last,1,'Known defect may be fixed; re-evaluate the conservative custom-Pine policy');
  console.log('KNOWN_UPSTREAM_ARRAY_ROLLBACK_DEFECT_CONFIRMED');
}
main().catch(e=>{console.error(e);process.exitCode=1});
