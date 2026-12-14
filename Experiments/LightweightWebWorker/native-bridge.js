// Actual app DEBUG route only. No service, orders or indicator calculations here.
(()=>{
  const api=window.qihuiWebProbe;
  let epoch=null,revision=null,rangeRAF=0,lastTime=null,lastEmit=0;
  let acceptedEnvelope=null;
  const post=(type,body={})=>window.webkit?.messageHandlers?.qihuiLightweight?.postMessage({type,epoch,revision,...body});
  // A06: finite lower bounds only. A recursive series has no universal
  // warm-up length. Its state always starts at the oldest accepted real bar.
  function lookback(study){
    const vars=new Map(),src=study.source||'';
    let inputs={},need=0;
    try{inputs=JSON.parse(study.inputJSON||'{}')||{};}catch{} // Worker reports invalid input.
    const value=v=>vars.get(v)??Number(v);
    const include=n=>{if(Number.isSafeInteger(n)&&n>need)need=n;};
    for(const line of src.split(/\r?\n/)){
      const code=line.replace(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\/\/.*/g,t=>t.startsWith('//')?'':'""');
      const declared=code.match(/^\s*(?:int\s+)?(\w+)\s*=\s*input\.int\(\s*(?:defval\s*=\s*)?(\d+)\s*[,)]/);
      if(declared){
        const title=line.match(/["']([^"']*)["']/)?.[1];
        vars.set(declared[1],Number(inputs[title]??inputs[declared[1]]??declared[2]));
      }
      const constant=code.match(/^\s*(?:const\s+)?(?:int\s+)?(\w+)\s*=\s*(\d+)\s*$/);
      if(constant)vars.set(constant[1],Number(constant[2]));
      for(const m of code.matchAll(/(?:\bmax_bars_back\s*=\s*|\bmax_bars_back\([^,]+,\s*|\w+\s*\[\s*)(\w+)\s*(?=[,\])])/g))include(value(m[1]));
      for(const m of code.matchAll(/\bta\.(sma|ema|wma|hma|rma|rsi|atr|roc|highest|lowest|stdev|change|macd)\s*\(([^()]*)\)/g)){
        const args=m[2].split(',').map(a=>value(a.trim().replace(/^\w+\s*=\s*/,'')));
        const n=args.at(-1);
        if(m[1]==='macd')include(Math.max(args[1],args[2])+args[3]-2);
        else if(m[1]==='hma')include(n+Math.ceil(Math.sqrt(n))-2);
        else include(['roc','rsi','change'].includes(m[1])?n:n-1);
      }
    }
    return need;
  }
  let warmup=0;
  const viewport=()=>{
    if(rangeRAF)return;
    rangeRAF=requestAnimationFrame(()=>{
      rangeRAF=0;const r=api.visibleTimeRange();
      const logical=api.viewport();
      const bars=acceptedEnvelope?.market.bars;
      if(!bars?.length||!logical||!r||typeof r.from!=='number'||typeof r.to!=='number'||r.from>=r.to)return;
      // [项目设计] Only request missing dependency bars or one viewport
      // as the user enters its left quarter. Avoid recursive first-load fetches.
      const span=Math.ceil(logical.to-logical.from+1),left=Math.floor(logical.from);
      const missing=Math.max(0,warmup-left);
      const page=left<span/4?span+Math.max(0,-left):0;
      const historyDemand=Math.min(8964-bars.length,Math.max(page,missing));
      post('viewport',{from:r.from*1000,to:r.to*1000,logicalFrom:logical.from,
        before:bars[0].openTime/1000,historyDemand});
    });
  };
  api.installNativeCallbacks({viewport,paneWeights(weights){post('paneWeights',{weights});},crosshair(time){
    // Keep the header path light; clear on release immediately.
    const now=performance.now();
    if(time===lastTime)return;
    if(time!==null&&now-lastEmit<50)return;
    lastTime=time;lastEmit=now;post('crosshair',{time});
  }});
  let drawingEpoch=null,lastCommand=null,drawingSymbol=null,persist=false,paging=false;
  // Observe the original pointer stream, never intercept or cancel it. Swift
  // retains the existing ContractPageSwipe threshold and direction policy.
  const surface=document.getElementById('vela-input-surface');
  const contacts=new Set();let pagePress=null;
  surface?.addEventListener('pointerdown',e=>{
    if(e.pointerType!=='touch')return;
    contacts.add(e.pointerId);
    if(contacts.size!==1){pagePress=null;return;}
    const r=surface.getBoundingClientRect(),x=e.clientX-r.left,y=e.clientY-r.top;
    pagePress=paging&&x>20&&!api.drawingClaims(x,y)?{id:e.pointerId,x:e.clientX,y:e.clientY,epoch}:null;
  },true);
  for(const type of ['pointerup','pointercancel'])surface?.addEventListener(type,e=>{
    if(!contacts.has(e.pointerId))return;
    contacts.delete(e.pointerId);
    const start=pagePress;pagePress=null;
    if(type==='pointerup'&&start?.id===e.pointerId&&start.epoch===epoch&&paging&&!contacts.size)
      post('swipe',{dx:e.clientX-start.x,dy:e.clientY-start.y});
  },true);
  const drawingProbe=()=>{
    const s=api.drawingState();
    // Read-only test evidence: report actual persisted model types and anchors,
    // not a separately maintained test drawing count.
    const docs=s.document.drawings.filter(d=>['hline','trendline','box','polyline'].includes(d.type)&&d.paneId==='price');
    post('drawingProbe',{value:'tool='+String(s.tool)+';types='+docs.map(d=>d.type+':'+d.anchors.length).sort().join(',')});
  };
  api.onDrawingDocument(doc=>{if(persist&&drawingSymbol){post('drawings',{symbol:drawingSymbol,document:JSON.stringify(doc)});requestAnimationFrame(drawingProbe);}});
  window.qihuiNativeSubmit=envelope=>{
    const {market,studies,theme,warnings,drawingPersistence,drawingDocument,drawingCommand,drawingSymbol:owner,contractPaging}=envelope;
    if(epoch!==market.epoch){pagePress=null;contacts.clear();lastTime=null;lastEmit=0;persist=false;}
    if(acceptedEnvelope?.studies!==studies)
      warmup=studies.reduce((n,s)=>Math.max(n,lookback(s)),0);
    epoch=market.epoch;revision=market.revision;paging=contractPaging===true;
    api.applyAppearance(theme);
    const identity=epoch,version=revision;
    const work=api.submit(market,studies);
    // Input acknowledgement only; the indicator worker can still be running.
    acceptedEnvelope={...envelope,drawingCommand:null,drawingDocument:null};
    // Host resets on market identity; restore the saved document exactly once
    // after reset. Commands are one-shot and never replay on forming-bar ticks.
    persist=drawingPersistence===true;drawingSymbol=owner??null;
    if(drawingEpoch!==epoch){
      drawingEpoch=epoch;
      if(persist&&drawingDocument){
        try{api.loadDrawings(JSON.parse(drawingDocument));}catch(e){persist=false;post('error',{message:'画线恢复失败：'+String(e)});}
      }
      requestAnimationFrame(drawingProbe);
    }
    if(persist&&drawingCommand&&drawingCommand.id!==lastCommand){
      lastCommand=drawingCommand.id;
      if(!api.drawingCommand(drawingCommand.action))post('error',{message:'此画线工具未启用'});
      requestAnimationFrame(drawingProbe);
    }
    const latest=api.latestPriceState();
    post('applied',{time:market.bars.at(-1).openTime/1000,sourceClose:market.bars.at(-1).close,candleClose:latest.candle,linePrice:latest.line});
    viewport();
    work.then(result=>{
      if(result.superseded||epoch!==identity||revision!==version)return;
      const errors=[...warnings,...result.results.filter(x=>x.kind!=='model').map(x=>x.error||'指标计算失败')];
      for(const r of result.results.filter(x=>x.kind==='model'))if(r.model.unsupported.length){
        const title=studies.find(s=>s.id===r.studyId)?.title||'指标';
        console.warn('LW_UNSUPPORTED_VISUAL',r.studyId,r.model.unsupported);
        errors.push(title+'：部分图形待适配');
      }
      if(result.done.kind!=='done')errors.push(result.done.error||'Worker 执行失败');
      post('studies',{rows:market.bars.length,count:result.results.filter(x=>x.kind==='model').length,warning:errors.join('；')});
    }).catch(e=>{if(epoch===identity&&revision===version)post(api.queueState().terminalError?'workerFatal':'error',{message:String(e)});});
    return true;
  };
  window.qihuiNativeTail=(owner,base,next,bar)=>{
    const prior=acceptedEnvelope,market=prior?.market,last=market?.bars?.at(-1);
    if(!prior||market.renderOnly||owner!==epoch||base!==revision||
       owner!==market.epoch||base!==market.revision||typeof next!=='string'||
       !/^\d+$/.test(next)||!/^\d+$/.test(base)||BigInt(next)<=BigInt(base)||
       !last||!bar||bar.openTime!==last.openTime||bar.closeTime!==last.closeTime||
       !['open','high','low','close','volume'].every(k=>Number.isFinite(bar[k]))||
       bar.high<Math.max(bar.open,bar.close,bar.low)||bar.low>Math.min(bar.open,bar.close)||bar.volume<0||
       api.queueState().terminalError)return false;
    // Only the acknowledged tail changes. Do not replay drawings or metadata.
    return window.qihuiNativeSubmit({...prior,market:{...market,revision:next,bars:[...market.bars.slice(0,-1),bar]}});
  };
})();
