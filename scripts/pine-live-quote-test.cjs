const assert=require('node:assert/strict'), vm=require('node:vm'),fs=require('node:fs'),path=require('node:path');
const assets=process.argv[2]||'ChartAssets/Vela';
const source=fs.readFileSync('docs/indicators/live-quote-panel.pine','utf8');
const bridge=fs.readFileSync('ChartAssets/Vela/bridge.js','utf8');
const start=bridge.indexOf('let pineLiveQuote=null;'),end=bridge.indexOf('// Visual-only detail theme:',start);
assert(start>=0&&end>start);
const c={sourceKey:'X/1',compactDetail:true,studies:[{source}]};
function handle(language,inputs){
  let values={},calls=0;
  return {language,inputs,inputValues:()=>({...values}),setInputs(v){Object.assign(values,v);calls++},get calls(){return calls}};
}
const h=handle('pine',[{key:'qv',type:'string',title:'QIHUI_LIVE_VOLUME'},{key:'qi',type:'string',title:'QIHUI_LIVE_INTEREST'},{key:'qd',type:'string',title:'QIHUI_LIVE_INTEREST_CHANGE'},{key:'pos',type:'string',title:'位置'}]);
const other=handle('pine',[{key:'length',type:'int',title:'周期'}]);
const native=handle('native',h.inputs);
const ctx=vm.createContext({window:{},chart:{},current:c,studies:new Map([['h',{handle:h}],['o',{handle:other}],['n',{handle:native}]])});
vm.runInContext(bridge.slice(start,end),ctx);
const q={sourceKey:'X/1',volume:443936,interest:597519,interestChange:-25940};
ctx.window.qihuiPineLiveQuote(q);
assert.deepEqual(h.inputValues(),{qv:'443936',qi:'597519',qd:'-25940'});
assert.equal(h.calls,1);assert.equal(other.calls,0);assert.equal(native.calls,0);
ctx.window.qihuiPineLiveQuote(q);assert.equal(h.calls,1);
ctx.window.qihuiPineLiveQuote({...q,volume:null,interestChange:2});
assert.deepEqual(h.inputValues(),{qv:'--',qi:'597519',qd:'2'});
ctx.current={...c,sourceKey:'Y/2'};vm.runInContext('syncPineLiveQuote()',ctx);
assert.deepEqual(h.inputValues(),{qv:'--',qi:'--',qd:'--'});
ctx.window.qihuiPineLiveQuote(null);assert.equal(h.calls,3);
console.log('PINE_LIVE_QUOTE_BRIDGE_OK');
const x=vm.createContext({console,setTimeout,clearTimeout,setInterval,clearInterval,performance,TextEncoder,TextDecoder,URL,URLSearchParams,structuredClone,Blob});
x.window=x;x.self=x;
for(const file of ['vela.global.min.js','vela-pinets.global.min.js'])vm.runInContext(fs.readFileSync(path.join(assets,file),'utf8'),x);
(async()=>{
 const engine=new x.VelaPinets.PineEngine();
 const prepared=await engine.prepare(source,'panel');
 const keys=Object.fromEntries(prepared.inputs.map(i=>[i.title,i.key]));
 assert(prepared.meta.overlay);
 assert.equal(prepared.props.find(p=>p.key==='calc_bars_count').defval,1);
 const bars=Array.from({length:1500},(_,i)=>({time:1700000000000+i*60000,open:1,high:2,low:1,close:2,volume:1}));
 for(const [pos,loc,delta,expected] of [['左上','top_left','-25940','-25940'],['右上','top_right','25940','+25940'],['左下','bottom_left','0','0'],['右下','bottom_right','--','--']]){
  const inputs={[keys.QIHUI_LIVE_VOLUME]:'443936',[keys.QIHUI_LIVE_INTEREST]:'597519',[keys.QIHUI_LIVE_INTEREST_CHANGE]:delta,[keys.位置]:pos};
  const model=await new Promise((resolve,reject)=>engine.execute({prepared,bars,market:{symbol:'TEST',timeframe:'1'},inputs,props:{},mode:'static',instanceId:'panel'},{onModel:resolve,onError:reject}));
  assert.equal(model.tables.length,1);
  const t=model.tables[0];assert.equal(t.position,loc);assert.equal(t.rows,3);assert.equal(t.columns,2);
  assert.equal(t.cells[0][1].text,'443936');assert.equal(t.cells[1][1].text,'597519');assert.equal(t.cells[2][1].text,expected);
 }
 const inputs={[keys.QIHUI_LIVE_VOLUME]:'1',[keys.QIHUI_LIVE_INTEREST]:'2',[keys.QIHUI_LIVE_INTEREST_CHANGE]:'-3',[keys.位置]:'左上'};
 // The same runtime as the worker; verify its official session update receives
 // an updated quote without replacing the user's location or other inputs.
 await new Promise((resolve,reject)=>{
  let session,stage=0;
  const timeout=setTimeout(()=>{session?.stop();reject(new Error('live quote update timed out'))},12000);
  session=engine.execute({prepared,bars,market:{symbol:'TEST',timeframe:'1'},inputs,props:{},mode:'live',instanceId:'panel-live'},{onModel:m=>{
   try{
    const t=m.tables?.[0];if(!t)return;
    if(stage===0&&t.cells[0][1].text==='1'){
     stage=1;setTimeout(()=>session.update({[keys.QIHUI_LIVE_VOLUME]:'444',[keys.QIHUI_LIVE_INTEREST_CHANGE]:'4'}),0);
    }else if(stage===1&&t.cells[0][1].text==='444'){
     assert.equal(t.position,'top_left');assert.equal(t.cells[1][1].text,'2');assert.equal(t.cells[2][1].text,'+4');
     clearTimeout(timeout);session.stop();resolve();
    }
   }catch(e){clearTimeout(timeout);session?.stop();reject(e)}
  },onError:e=>{clearTimeout(timeout);session?.stop();reject(e)}});
 });
 console.log('REAL_PINETS_TABLE_OK: four corners; 3 live fields, signed values, missing values, live session update.');
})().catch(e=>{console.error(e);process.exit(1)});
