// Test the real existing Worker message protocol in disposable Node workers.
// Browser/actual-app and physical-device validation remain separate gates.
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm'),assert=require('node:assert/strict');
const {Worker}=require('node:worker_threads');
const root=path.resolve(process.argv[2]),read=p=>fs.readFileSync(path.join(root,p),'utf8');
vm.runInThisContext(read('model-delta.js'),{filename:'model-delta.js'});
const source=read('uptrick-brt.pine'),dt=900000,end=Math.floor(Date.now()/dt)*dt+dt;
const meta={mintick:.25,minmove:1,pricescale:4,pointvalue:10,mincontract:null,timezone:'Asia/Shanghai',type:'futures',currency:'CNY',prefix:'SHFE',ticker:'rb',tickerid:'SHFE:rb',description:'rb'};
const bar=(i,o,c,h=Math.max(o,c)+.25,l=Math.min(o,c)-.25)=>({openTime:end+(i-3000)*dt,closeTime:end+(i-2999)*dt,open:o,close:c,high:h,low:l,volume:100+i});
const copy=x=>x.map(b=>({...b}));
const rows=Array.from({length:3000},(_,i)=>i===2998?bar(i,100,104):i===2999?bar(i,104,104):bar(i,100,100,101,99));
const trace=[];
const record=(phase,clock)=>trace.push({phase,clock,bars:copy(rows)});
record('initial',end-dt/2);
for(let i=1;i<=35;i++){
  const b=rows.at(-1);b.close=b.open+Math.sin(i/3);
  b.high=Math.max(b.high,b.close,104+i);b.low=Math.min(b.low,b.close-.25);b.volume++;
  record('tick-'+i,end-dt/2);
}
rows.at(-1).volume++;record('confirm',end+dt/2);
rows.at(-1).high=Math.max(rows.at(-1).open,rows.at(-1).close)+.25;rows.at(-1).volume++;
record('correction',end+dt/2);
rows.at(-1).high=140;rows.at(-1).volume++;rows.push(bar(3000,104,104));
record('append',end+dt/2);
const wrapper=String.raw`
 const {parentPort,workerData}=require('node:worker_threads');
 const fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
 const root=workerData.root;
 // Match existing test.cjs nodeColdReplay: force UMD browser-global mode.
 globalThis.module=globalThis.exports=globalThis.define=globalThis.require=undefined;
 globalThis.self=globalThis;
 globalThis.importScripts=(...names)=>{for(const n of names)vm.runInThisContext(fs.readFileSync(path.resolve(root,n),'utf8'),{filename:n});};
 globalThis.postMessage=x=>parentPort.postMessage(x);
 const wall=Date.now;
 vm.runInThisContext(fs.readFileSync(path.join(root,'worker.js'),'utf8'),{filename:'worker.js'});
 parentPort.on('message',m=>{const offset=m.clock-wall();Date.now=()=>wall()+offset;self.onmessage({data:m.message});});
`;
function endpoint(dir){
 const worker=new Worker(wrapper,{eval:true,workerData:{root:dir}});let prior=null,seq=0;
 function reset(){prior=null;}
 function submit(event,study,epoch,full=true){
   const revision=String(++seq),market={epoch,revision,symbol:'SHFE:rb',timeframe:'15',symbolInfo:meta,bars:copy(event.bars)};
   const request=full?{kind:'full',id:revision,market,studies:[study]}:
     {kind:'tail',id:revision,epoch,base:String(seq-1),revision,bars:copy(event.bars.slice(prior.bars-1)),studies:[study]};
   request.modelAcks=prior?{[study.id]:prior.token}:{};
   return new Promise((resolve,reject)=>{
     let data,settled=false;
     const cleanup=()=>{clearTimeout(timer);worker.off('message',message);worker.off('error',error);worker.off('exit',exit);};
     const finish=(err,result)=>{if(settled)return;settled=true;cleanup();err?reject(err):resolve(result)};
     const error=e=>finish(e),exit=c=>finish(Error('Worker exit '+c));
     const timer=setTimeout(()=>finish(Error('Worker deadline '+event.phase)),20000);
     function message(m){
       if(m.id!==revision)return;
       if(m.kind==='studyError'||m.kind==='failed')return finish(Error(event.phase+': '+m.error));
       if(m.kind==='model'){
         try{const unpack=QihuiModelDelta.unpack(prior,m.packet);
           data={...unpack,computeMs:m.computeMs,projectMs:m.projectMs,encodeMs:m.encodeMs,base:m.packet.base};
         }catch(e){finish(e);}
       }
       if(m.kind==='done'){
         if(!data)return finish(Error('Missing model'));
         prior={token:data.token,model:data.model,bars:event.bars.length};
         finish(null,{...data,stats:m.stats});
       }
     }
     worker.on('message',message);worker.on('error',error);worker.on('exit',exit);
     worker.postMessage({clock:event.clock,message:request});
   });
 }
 return {worker,submit,reset};
}
(async()=>{
 const candidate=endpoint(root),stock=endpoint(path.resolve(process.argv[3]));
 const brt={id:'brt',source,cacheable:false,placement:'overlay'},stats=[];
 let previous=null;
 try{
   for(let i=0;i<trace.length;i++){
     const event=trace[i];
     const result=await candidate.submit(event,brt,'brt',i===0);
     stock.reset();
     const expected=await stock.submit(event,brt,'cold-'+i,true);
     assert.deepEqual(result.model,expected.model,'model parity '+event.phase);
     assert.deepEqual(result.model.unsupported,[]);
     if(i>0)assert.notEqual(result.base,null,'delta baseline '+event.phase);
     const t=result.stats,delta=previous?{full:t.full-previous.full,tail:t.tail-previous.tail}:{full:t.full,tail:t.tail};
     const shouldFull=i===0||i===33;
     assert.deepEqual(delta,shouldFull?{full:1,tail:0}:{full:0,tail:1},'native reuse '+event.phase);
     previous=t;
     const tp=result.model.markers.filter(m=>m.shape==='xcross'&&m.time===trace[0].bars.at(-1).openTime/1000).length;
     if(event.phase==='confirm'||event.phase==='append')assert.equal(tp,5,'TP coverage');
     if(event.phase==='correction')assert.equal(tp,0,'TP rollback');
     stats.push({phase:event.phase,...delta,tp,computeMs:result.computeMs,projectMs:result.projectMs,encodeMs:result.encodeMs});
   }
   // A formula with the same title and ID but modified text must not
   // inherit the allowlist. A non-default input must not inherit it either.
   for(const [name,study] of [
      ['changed-source',{...brt,source:source+'\n// not exact fixture'}],
      ['changed-input',{...brt,inputJSON:JSON.stringify({'Volatility Length':20})}],
      ['unverified',{id:'brt',source:'//@version=6\nindicator("Uptrick: Bayesian Regime Trend", overlay=true)\nvar a=array.new_float(0)\na.push(close)\nplot(a.size())',cacheable:false,placement:'overlay'}]
   ]){
     candidate.reset();stock.reset();
     const a=await candidate.submit(trace[0],study,name,true);
     const b=await candidate.submit(trace[1],study,name,false);
     const expected=await stock.submit(trace[1],study,'cold-'+name,true);
     assert.deepEqual(b.model,expected.model,name);
     assert.equal(b.stats.full-a.stats.full,1,name+' full fallback');
     assert.equal(b.stats.tail-a.stats.tail,0,name+' tail forbidden');
   }
   console.log('LW_BRT_WORKER_CANDIDATE_OK '+JSON.stringify({events:stats.length,stats,scope:'exact fixture default inputs only; real worker protocol in Node; production resources unchanged'}));
 }finally{await candidate.worker.terminate();await stock.worker.terminate();}
})().catch(e=>{console.error(e);process.exitCode=1});
