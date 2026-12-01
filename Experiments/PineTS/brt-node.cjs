const fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const ctx=vm.createContext({console});
for(const file of [path.join(__dirname,'offline-runtime.js'),process.argv[2],path.join(__dirname,'brt-probe.js')])
  vm.runInContext(fs.readFileSync(file,'utf8'),ctx,{timeout:10000});
ctx.qihuiBRTProbe(fs.readFileSync(path.join(__dirname,'fixtures/uptrick-brt.pine'),'utf8')).then(r=>console.log('BRT output contract passed')).catch(e=>{console.error(e);process.exitCode=1;});
