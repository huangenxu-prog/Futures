// node run.cjs <verified, prepared LightweightWebWorker directory>
const fs=require('node:fs'),vm=require('node:vm'),path=require('node:path'),crypto=require('node:crypto');
const root=path.resolve(process.argv[2]);
const read=p=>fs.readFileSync(path.join(root,p),'utf8');
if(crypto.createHash('sha256').update(read('PineRuntime/pinets.js')).digest('hex')!=='0566f4af419ec9cbed3f7dbcd8957d051c85948ea388cd6c528fa9af6e517259')throw Error('Unexpected runtime');
for(const f of ['PineRuntime/offline-runtime.js','PineRuntime/pinets.js','PineRuntime/lightweight-session-runtime.js','vela-objects.js','projection.js'])
 vm.runInThisContext(read(f),{filename:f});
for(const name of ['isolation.js','cases.js'])vm.runInThisContext(fs.readFileSync(path.join(__dirname,name),'utf8'),{filename:name});
runStateLab(read('uptrick-brt.pine'),process.argv[3]||'all',console.log).then(r=>{
 console.log(JSON.stringify(r));if(!r.ok)process.exitCode=1;
}).catch(e=>{console.error(e);process.exitCode=1;});
