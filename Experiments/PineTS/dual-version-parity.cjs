// Compare the two dependency versions with identical Pine inputs. This is
// a necessary arithmetic check, not yet actual Vela worker/Swift host parity.
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const host = fs.readFileSync(path.join(__dirname, 'offline-runtime.js'), 'utf8');
const versions = ['0.13.1','0.14.0'];
const bundles = process.argv.slice(2).map(p => fs.readFileSync(p,'utf8'));
if(bundles.length !== 2) throw Error('Expected the two pinned browser bundles');
const bars = Array.from({length:1200},(_,i)=>{
  const close = Math.round((100+0.025*i+8*Math.sin(i*0.23)+2*Math.sin(i*0.61))*100)/100;
  const open = Math.round((close+0.4*Math.cos(i))*100)/100;
  const t=1700000000000+i*1800000;
  return {open,high:Math.max(open,close)+1,low:Math.min(open,close)-1,close,volume:100+i,openTime:t,closeTime:t+1800000};
});
const info={tickerid:'QIHUI:TEST',mintick:0.01,minmove:1,pricescale:100,pointvalue:1,mincontract:1,timezone:'Asia/Shanghai',type:'futures',currency:'CNY',prefix:'QIHUI',ticker:'TEST',description:'Synthetic test only'};
const fixtures = [
  ['LINE1','//@version=6\nindicator("LINE1", overlay=true)\nplot(ta.ema(ta.ema(close,20),50),"LINE1")'],
  ['ROC','//@version=6\nindicator("ROC")\nplot(ta.roc(close,12),"ROC")'],
  ...['macd','trend-stop','fills','uptrick-brt'].map(n=>[n,fs.readFileSync(path.join(__dirname,'fixtures',n+'.pine'),'utf8')])
];
async function run(bundle,source,rows) {
  const ctx=vm.createContext({console});
  vm.runInContext(host,ctx);
  vm.runInContext(bundle,ctx);
  ctx.input=structuredClone({source,bars:rows,info});
  const result=await vm.runInContext(`(async()=>{
    const provider={
      getMarketData:async()=>input.bars,
      getSymbolInfo:async()=>input.info
    };
    const engine=new PineTSLib.PineTS(provider,'QIHUI:TEST','30',input.bars.length);
    if(typeof engine.setExecutionTimeout==='function')engine.setExecutionTimeout(5000);
    const indicator=new PineTSLib.Indicator(input.source);
    const result=await engine.run(indicator);
    return JSON.stringify(result.plots);
  })()`,ctx);
  return JSON.parse(result);
}
function same(a,b) {
  if(typeof a==='number'&&typeof b==='number')return Math.abs(a-b)<=1e-9*Math.max(1,Math.abs(a),Math.abs(b));
  return a===b;
}
function comparable(plots) {
  return Object.entries(plots).filter(([k])=>!/^__.*__$/.test(k)).map(([id,p])=>{
    const rows=(p.data||[]).map(d=>({time:d.time,value:typeof d.value==='object'&&d.value!==null?JSON.stringify(d.value):d.value??null,
      color:d.options?.color??p.options?.color??null,top:d.options?.top_value??null,bottom:d.options?.bottom_value??null,
      topColor:d.options?.top_color??null,bottomColor:d.options?.bottom_color??null,
      text:d.options?.text??null,char:d.options?.char??null}));
    return {id,title:p.title??id,style:p.options?.style??null,rows};
  });
}
function compare(a,b) {
  let differences=0,compared=0;
  const examples=[];
  const mismatch=(where,x,y)=>{differences++;if(examples.length<10)examples.push({where,a:x,b:y});};
  const A=comparable(a), B=comparable(b);
  const keys=p=>p.title+'|'+p.style;
  const mb=new Map(B.map(p=>[keys(p),p]));
  if(A.length!==B.length)mismatch('series count',A.length,B.length);
  for(const p of A){
    const q=mb.get(keys(p));if(!q){mismatch('missing series',keys(p),null);continue;}
    if(p.rows.length!==q.rows.length)mismatch(p.title+' sample count',p.rows.length,q.rows.length);
    for(let i=0;i<Math.min(p.rows.length,q.rows.length);i++){
      const x=p.rows[i],y=q.rows[i];compared++;
      for(const k of Object.keys(x)){
        // Exact timestamps and boolean/signal values. Numeric prices use the tolerance;
        // no tolerance across zero for a discrete trend state.
        const exact=k==='time'||(k==='value'&&/trend state|confirmed|signal|^buy$|^sell$/i.test(p.title));
        if(!(exact?x[k]===y[k]:same(x[k],y[k])))mismatch(p.title+'['+i+'].'+k,x[k],y[k]);
      }
    }
  }
  // Compare drawing object payloads verbatim for now. Any change (including
  // object ID changes) requires inspection; never declare signal parity from
  // a numeric-only check.
  for(const key of new Set([...Object.keys(a),...Object.keys(b)].filter(k=>/^__.*__$/.test(k)))){
    if(JSON.stringify(a[key])!==JSON.stringify(b[key]))mismatch(key+' payload','different','different');
  }
  if(!compared)mismatch('no samples compared',0,0);
  return {compared,differences,examples};
}
async function main(){
  let failed=0;
  const tailStart=Date.now()-10000;
  const forming={...bars.at(-1),openTime:tailStart,closeTime:tailStart+1800000};
  const cases=[['closed',bars],['forming',[...bars,forming]],['forming revision',[...bars,{...forming,close:forming.close+0.25}]]];
  for(const [name,source] of fixtures){
    for(const [phase,rows] of cases){
      try{
        const [a,b]=await Promise.all(bundles.map(bundle=>run(bundle,source,rows)));
        const result=compare(a,b);
        console.log(JSON.stringify({name,phase,versions,...result}));
        if(result.differences)failed++;
      }catch(error){failed++;console.error(JSON.stringify({name,phase,error:String(error)}));}
    }
  }
  if(failed)throw Error(failed+' version comparison cases require investigation');
  console.log('PINE_DEPENDENCY_VERSION_DIFFERENTIAL_OK');
}
main().catch(e=>{console.error(e);process.exitCode=1});
