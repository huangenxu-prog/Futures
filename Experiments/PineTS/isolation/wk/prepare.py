#!/usr/bin/env python3
"""Package the exact Linux event test body into a disposable WKWebView Worker.
No changes to production libraries, formula, or timeout."""
import hashlib
import json
import pathlib
import sys

repo = pathlib.Path(__file__).resolve().parents[4]
root = pathlib.Path(sys.argv[1]).resolve()
root.mkdir(parents=True, exist_ok=True)
stock = root / "PineRuntime" / "pinets.js"
assert hashlib.sha256(stock.read_bytes()).hexdigest() == "0566f4af419ec9cbed3f7dbcd8957d051c85948ea388cd6c528fa9af6e517259"
lab = repo / "Experiments/PineTS/isolation"
src = (lab / "events.cjs").read_text()
marker = "const lib=PineTSLib,wall=Date.now,"
assert src.count(marker) == 1
body = src[src.index(marker):]
needle = "read('uptrick-brt.pine')"
assert body.count(needle) == 1
body = body.replace(needle, "globalThis.__BRT_FIXTURE__")
fixture = (repo / "Experiments/PineTS/fixtures/uptrick-brt.pine").read_text()
head = """
const process = {exitCode:0};
const originalLog=console.log.bind(console);
console.log=(...args)=>{
  originalLog(...args);
  const line=args.map(String).join(' ');
  if(line.startsWith('LW_ISOLATION_EVENT_RESULT ')){
    const report=JSON.parse(line.slice('LW_ISOLATION_EVENT_RESULT '.length));
    self.postMessage({done:true,pass:report.pass,report});
  }else if(line.startsWith('LW_ISOLATION_ORACLE ')||line.startsWith('LW_ISOLATION_EVENTS ')){
    self.postMessage({progress:line});
  }
};
"""
parts = [
    (root / "PineRuntime/offline-runtime.js").read_text(),
    stock.read_text(),
    (root / "PineRuntime/lightweight-session-runtime.js").read_text(),
    (repo / "Experiments/LightweightWebWorker/vela-objects.js").read_text(),
    (repo / "Experiments/LightweightWebWorker/projection.js").read_text(),
    (lab / "isolation.js").read_text(),
    head,
    "globalThis.__BRT_FIXTURE__=" + json.dumps(fixture, ensure_ascii=True) + ";",
    body,
]
worker = "\n;\n".join(parts)
# A local bundled JS string + blob Worker, matching the offline host mechanism.
(root / "worker-source.js").write_text("window.qihuiLabSource="+json.dumps(worker,ensure_ascii=True)+";\n")
(root / "index.html").write_text("""<!doctype html><meta charset="utf-8"><title>PineTS isolation lab</title>
<body><p>Independent PineTS parity test</p><script src="worker-source.js"></script><script>
window.labState={done:false,pass:false,progress:[]};
try {
  const url=URL.createObjectURL(new Blob([window.qihuiLabSource],{type:'text/javascript'}));
  const worker=new Worker(url);
  worker.onmessage=e=>{
    if(e.data.progress)window.labState.progress.push(e.data.progress);
    if(e.data.done){window.labState={...window.labState,...e.data};worker.terminate();URL.revokeObjectURL(url);}
  };
  worker.onerror=e=>{window.labState={done:true,pass:false,error:String(e.message)};worker.terminate();URL.revokeObjectURL(url);};
  worker.onmessageerror=()=>{window.labState={done:true,pass:false,error:'Worker message error'};worker.terminate();URL.revokeObjectURL(url);};
} catch(e){window.labState={done:true,pass:false,error:String(e)};}
</script></body>""")
print("WK_EVENT_BODY_SHA256",hashlib.sha256(body.encode()).hexdigest())
