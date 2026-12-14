const assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const ctx=vm.createContext({console});
const read=name=>fs.readFileSync(path.join(__dirname,name),'utf8');
vm.runInContext(read('lightweight-wire-delta.js'),ctx);
vm.runInContext(read('offline-runtime.js'),ctx);
vm.runInContext(fs.readFileSync(process.argv[2],'utf8'),ctx);
vm.runInContext(read('lightweight-session-runtime.js'),ctx);
const delta=new ctx.QihuiWireDelta();
let accepted=null;
const clean=v=>JSON.parse(JSON.stringify(v));
function round(frame,key='test',ack=accepted?.token){
  const full=clean(frame);
  const packet=clean(delta.encode(key,frame,ack));
  accepted=clean(ctx.QihuiWireDelta.reconstruct(accepted,packet));
  assert.deepEqual(accepted.frame,full);
  return {bytes:Buffer.byteLength(JSON.stringify(packet)),full:Buffer.byteLength(JSON.stringify(full)),packet};
}
async function main(){
  let f={metadata:{title:'fixture'},entries:[
    {id:'line',payload:{options:{color:'red'},data:[{time:1,value:1},{time:2,value:2}]}},
    {id:'__labels__',payload:{data:[{time:1,value:[{id:1,text:'x'}]}]}}]};
  round(f);
  f.entries[0].payload.data[1].value=3;
  f.entries[0].payload.data.push({time:3,value:4});
  assert.equal(round(f).packet.entries[0].retain,1);
  f.entries[0].payload.data[0].value=9;
  f.entries[1].payload.data[0].value=[];
  let correction=round(f).packet;
  assert.equal(correction.entries[0].retain,0);
  assert.equal(correction.entries[1].retain,0);
  f.entries.splice(1,1);
  f.entries[0].payload.data.length=1;
  round(f);
  let resync=round(f,'test','wrong-token');
  assert.equal(resync.packet.base,null);
  delta.reset();accepted=null;
  const bars=Array.from({length:1200},(_,i)=>{
    const open=100+Math.sin(i/3),openTime=1700000000000+i*60000;
    return {open,high:open+2,low:open-2,close:open,volume:i,openTime,closeTime:openTime+60000};
  });
  const info={mintick:1,minmove:1,pricescale:1,timezone:'Asia/Shanghai',type:'futures',currency:'CNY',prefix:'SHFE',ticker:'rb',description:'rb'};
  const study={id:'BRT',source:read('fixtures/uptrick-brt.pine'),cacheable:false};
  const snapshot={epoch:'wire-test',revision:'0',symbol:'SHFE:rb',timeframe:'1',symbolInfo:info,bars};
  ctx.qihuiLWInstall(clean(snapshot));
  const initial=round(JSON.parse(await ctx.qihuiLWEvaluate(study)),'brt');
  const old=bars.at(-1);bars[bars.length-1]={...old,close:old.open+0.1,volume:old.volume+1};
  snapshot.revision='1';ctx.qihuiLWInstall(clean(snapshot));
  const tail=round(JSON.parse(await ctx.qihuiLWEvaluate(study)),'brt');
  console.log('LW_WIRE_PARITY',JSON.stringify({initialBytes:initial.bytes,tailBytes:tail.bytes,fullBytes:tail.full,entries:tail.packet.entries.length}));
  assert.ok(tail.bytes<tail.full,'tail should reduce transmitted bytes');
  console.log('LIGHTWEIGHT_LOSSLESS_WIRE_PARITY_OK');
}
main().catch(e=>{console.error(e);process.exitCode=1});
