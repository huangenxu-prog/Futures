const fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const root=__dirname;
const ctx=vm.createContext({console});
vm.runInContext(fs.readFileSync(path.join(root,'offline-runtime.js'),'utf8'),ctx,{timeout:10000});
vm.runInContext(fs.readFileSync(process.argv[2],'utf8'),ctx,{timeout:10000});
vm.runInContext(fs.readFileSync(path.join(root,'probe.js'),'utf8'),ctx,{timeout:10000});
const read=name=>fs.readFileSync(path.join(root,'fixtures',name+'.pine'),'utf8');
ctx.qihuiPineProbe(read('trend-stop'),read('macd'),read('fills')).then(result=>console.log(JSON.stringify(result,null,2))).catch(e=>{console.error(e);process.exitCode=1;});
