'use strict';
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
const dir=process.argv[2];const log={log(){},warn(){},error(){}};
const ctx=vm.createContext({console:log});
for(const f of ['offline-runtime.js','pinets.js'])vm.runInContext(fs.readFileSync(path.join(dir,f),'utf8'),ctx,{timeout:2000});
const data=JSON.parse(fs.readFileSync(0,'utf8'));
const bars=data.bars.map(([t,open,high,low,close,volume])=>({openTime:t*1000,closeTime:(t+data.period)*1000-1,open,high,low,close,volume}));
const brt=fs.readFileSync(path.join(dir,'brt.pine'),'utf8');
const source=brt+'\nplot(newLong ? 1 : 0, "AuditLong")\nplot(newShort ? 1 : 0, "AuditShort")\n';
(async()=>{
    const [prefix,ticker]=data.symbol.split('.');
    const p=await ctx.qihuiRunPine({source,bars,symbol:prefix+':'+ticker,timeframe:String(data.period/60),symbolInfo:{mintick:data.tick,minmove:1,pricescale:Math.round(1/data.tick),pointvalue:data.pointvalue,mincontract:1,timezone:'Asia/Shanghai',type:'futures',currency:'CNY',prefix,ticker,description:'Paper feed'}});
    const match=k=>{const rows=Object.values(p).find(s=>s.title===k)?.data;if(!rows||rows.length!==bars.length)throw Error('Bad output');return +rows.at(-1).value===1;};
    const long=match('AuditLong'),short=match('AuditShort');if(long&&short)throw Error('Conflicting output');
    process.stdout.write(JSON.stringify({signal:long?1:short?-1:0}));
})().catch(()=>{process.exitCode=1});
