const fs=require('node:fs'),path=require('node:path'),http=require('node:http'),assert=require('node:assert/strict');
const {chromium,webkit}=require('playwright');
const root=process.argv[2],kind=process.argv[3],source=fs.readFileSync(path.join(root,'uptrick-brt.pine'),'utf8');
const server=http.createServer((req,res)=>{
  const pathname=new URL(req.url,'http://localhost').pathname;
  if(pathname==='/'){res.setHeader('Content-Type','text/html');res.end('<!doctype html><title>BRT Worker diagnostic</title>');return;}
  const file=path.resolve(root,'.'+pathname);
  if(!file.startsWith(path.resolve(root)+path.sep)||!fs.existsSync(file)||!fs.statSync(file).isFile()){res.writeHead(404);res.end();return;}
  res.setHeader('Content-Type','application/javascript');res.end(fs.readFileSync(file));
});
async function main(){
  await new Promise(r=>server.listen(0,'127.0.0.1',r));
  const browser=await ({chromium,webkit}[kind]).launch({headless:true});
  try{
    const page=await browser.newPage();
    await page.goto('http://127.0.0.1:'+server.address().port);
    // First measure unchanged 5s runtime budget, then a diagnostic-only
    // ceiling to inspect full output. No modified formula or reduced history.
    for(const count of [3000,8964]){
      const results=[];
      for(const timeout of [5000,60000]){
        const r=await page.evaluate(({source,count,timeout})=>new Promise((resolve,reject)=>{
          const w=new Worker('./brt-browser-diagnostic-worker.js');
          let frames=0,maxGap=0,last=performance.now(),raf=0;
          const tick=t=>{frames++;maxGap=Math.max(maxGap,t-last);last=t;raf=requestAnimationFrame(tick);};
          raf=requestAnimationFrame(tick);
          const start=performance.now();
          const timer=setTimeout(()=>{cancelAnimationFrame(raf);w.terminate();reject(Error('Diagnostic watchdog'));},90000);
          w.onmessage=({data})=>{clearTimeout(timer);cancelAnimationFrame(raf);w.terminate();resolve({...data,wallMs:performance.now()-start,frames,maxGap});};
          w.onerror=e=>{clearTimeout(timer);cancelAnimationFrame(raf);w.terminate();reject(Error(e.message));};
          w.postMessage({source,count,timeout});
        }),{source,count,timeout});
        results.push(r);
        const {schema,...summary}=r;
        console.log('LW_BRT_BROWSER_DIAGNOSTIC',JSON.stringify({browser:kind,...summary}));
        fs.writeFileSync(path.join(root,kind+'-'+count+'-'+timeout+'.json'),JSON.stringify(r,null,2));
        if(r.kind==='error')assert.match(r.error,/deadline|timeout|timed out/i,'Do not misclassify formula or runtime failures as performance limits');
      }
      assert.equal(results[1].kind,'ok',JSON.stringify(results[1]));
      assert.ok(results[1].rawBytes>0&&results[1].projectedBytes>0&&results[1].frames>0);
    }
    console.log('LW_BRT_BROWSER_PROFILE_OK',kind);
  }finally{await browser.close();server.close();}
}
main().catch(e=>{console.error(e);server.close();process.exitCode=1;});
