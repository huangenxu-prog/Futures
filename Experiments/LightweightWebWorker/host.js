// Browser main thread: the official chart owns all gestures and viewport state.
// There is no Swift indicator serialization or native callback in this experiment.
(()=>{
  const lw=LightweightCharts;
  const shanghai=t=>new Date(t*1000+8*3600000).toISOString();
  const formatTime=t=>typeof t==='number'?shanghai(t).slice(0,16).replace('T',' '):`${t.year}-${String(t.month).padStart(2,'0')}-${String(t.day).padStart(2,'0')}`;
  const formatTick=(t,type)=>{const s=formatTime(t);return type===0?s.slice(0,4):type===1?s.slice(0,7):type===2?s.slice(5,10):s.slice(11,16);};
  const chart=lw.createChart(document.getElementById('chart'),{
    autoSize:true,layout:{attributionLogo:false,background:{type:'solid',color:'#14161a'},textColor:'#b6bac4'},
    localization:{locale:'zh-CN',timeFormatter:formatTime},
    grid:{vertLines:{visible:false,color:'#25272b'},horzLines:{visible:true,color:'#25272b'}},
    rightPriceScale:{borderVisible:false,alignLabels:true,minimumWidth:0,tickMarkDensity:3.5,scaleMargins:{top:0.08,bottom:0.08}},
    // Public 5.4 option: permit fitting every loaded bar without sampling.
    timeScale:{minBarSpacing:0,timeVisible:true,secondsVisible:false,borderVisible:false,rightOffset:1,tickMarkFormatter:formatTick},
    handleScroll:true,handleScale:true
  });
  const candles=chart.addSeries(lw.CandlestickSeries,{upColor:'#e53935',downColor:'#00a86b',wickUpColor:'#e53935',wickDownColor:'#00a86b'});
  const fills=new QihuiVisualPrimitive('fills'),markers=new QihuiVisualPrimitive('markers');
  const objects=new QihuiVisualPrimitive('drawings');
  const labels=new QihuiVisualPrimitive('labels'),tables=new QihuiVisualPrimitive('tables');
  for(const visual of [fills,objects,markers,labels,tables])candles.attachPrimitive(visual);
  let candleCount=0;
  const drawings=QihuiVelaDrawings(chart,candles,()=>current?.market.bars||[],()=>theme);
  const interaction=new URLSearchParams(location.search).get('interaction')==='vela'?QihuiVelaInput(chart,candles,document.getElementById('chart'),()=>candleCount,drawings):null;
  // Offline iOS uses a build-generated self-contained classic Worker.
  // Official PineTS bytes are concatenated, not edited.
  let worker;
  if(typeof globalThis.QihuiBundledWorkerSource==='string'){
    const url=URL.createObjectURL(new Blob([QihuiBundledWorkerSource],{type:'application/javascript'}));
    try{worker=new Worker(url);}finally{URL.revokeObjectURL(url);}
  }else worker=new Worker('./worker.js');
  const handles=new Map(),models=new Map(),modelBaselines=new Map();
  let current=null,ack=null,serial=0,active=null,queued=null,frameRequest=0;
  let completions=[],rendered=0,stale=0,terminalError=null;
  let sentJobs=0,completedJobs=0,coalescedJobs=0,peakOutstanding=0,structure=0,monotonicAccepted=0;
  // Only same-structure forming-bar updates may publish an older completed
  // result. Structural changes, study changes and contract changes fence it.
  const compatible=(item,job)=>item&&job&&item.structure===job.structure&&item.epoch===job.market.epoch&&item.jobId<=job.id;
  const accepted=(item,job)=>compatible(item,job)&&item.jobId>=(models.get(item.studyId)?.jobId??0);
  let renderedCandles=[],candleSets=0,candleUpdates=0,visualsDirty=false;
  let theme=null,latestPriceLine=null,latestPriceKey=null,paneLayoutCount=0;
  const paneVisuals=new Map();
  const paneOf=api=>api.getPane().paneIndex();
  const placementOf=id=>current.studies.find(s=>s.id===id)?.placement;
  function studyPane(id){
    if(placementOf(id)!=='pane')return 0;
    const existing=[...handles.values()].find(s=>s.id===id&&s.placement==='pane');
    return existing?paneOf(existing.api):chart.panes().length;
  }
  function orderStudyPanes(){
    let index=1;
    for(const job of current.studies.filter(s=>s.placement==='pane')){
      const anchor=[...handles.values()].find(s=>s.id===job.id&&s.placement==='pane');
      if(anchor&&paneOf(anchor.api)!==index){interaction?.restorePaneFocus();anchor.api.getPane().moveTo(index);}
      if(anchor)index++;
    }
  }
  // Same theme tokens as the compact Vela host; official axis retains its
  // measured dynamic width and tick placement. No fixed gutter or overlay axis.
  const mixSurface=(hex,toward,amount)=>/^#[0-9a-f]{6}$/i.test(hex)?
    '#'+[1,3,5].map(i=>Math.round(parseInt(hex.slice(i,i+2),16)*(1-amount)+toward*amount).toString(16).padStart(2,'0')).join(''):hex;
  const candleTone=b=>b.close===b.open?(theme.dark?'#eeeeee':'#777777'):b.close>b.open?theme.up:theme.down;
  function updateLatestPrice(b){
    if(!theme||!b)return;
    const color=candleTone(b),key=JSON.stringify([b.close,color]);
    if(key===latestPriceKey)return;
    const options={price:b.close,color,lineWidth:1,lineStyle:lw.LineStyle.Dashed,axisLabelVisible:true,title:'',axisLabelColor:color};
    if(latestPriceLine)latestPriceLine.applyOptions(options);
    else latestPriceLine=candles.createPriceLine(options);
    latestPriceKey=key;
  }
  function syncPaneVisuals(){
    const wanted=new Map();
    for(const job of current.studies){
      if(job.placement!=='pane')continue;
      const item=models.get(job.id);
      if(!compatible(item,current)||!item.model)continue;
      // Each pane visual uses an actual series on that pane's price scale.
      const anchor=[...handles.values()].find(s=>s.id===job.id&&s.placement==='pane')?.api;
      if(anchor)wanted.set(job.id,{anchor,model:item.model});
    }
    for(const [id,entry] of paneVisuals){
      if(wanted.get(id)?.anchor===entry.anchor)continue;
      if([...handles.values()].some(s=>s.api===entry.anchor))for(const v of Object.values(entry.visuals))entry.anchor.detachPrimitive(v);
      paneVisuals.delete(id);
    }
    for(const [id,{anchor,model}] of wanted){
      let entry=paneVisuals.get(id);
      if(!entry){
        const visuals=Object.fromEntries(['fills','drawings','markers','labels','tables'].map(k=>[k,new QihuiVisualPrimitive(k)]));
        for(const v of Object.values(visuals))anchor.attachPrimitive(v);
        entry={anchor,visuals};paneVisuals.set(id,entry);
      }
      for(const [k,v] of Object.entries(entry.visuals))v.setModels((model[k]||[]).filter(x=>!x.overlay),current.market.bars);
    }
  }
  function syncPaneLayout(){
    const panes=chart.panes();
    if(panes.length===paneLayoutCount)return;
    paneLayoutCount=panes.length;
    if(panes.length<2)return;
    const saved=theme?.paneWeights;
    const weights=Array.isArray(saved)&&saved.length===panes.length&&saved.every(w=>Number.isFinite(w)&&w>0)?saved:panes.map((_,i)=>i===0?4:1);
    panes.forEach((p,i)=>p.setStretchFactor(weights[i]));
  }
  const candle=b=>{
    const row={time:b.openTime/1000,open:b.open,high:b.high,low:b.low,close:b.close};
    if(!theme)return row;
    const up=b.close>b.open,down=b.close<b.open,tone=candleTone(b);
    return {...row,color:(up&&theme.hollow)||(down&&theme.downHollow)?'transparent':tone,borderColor:tone,wickColor:tone};
  };
  const sameBar=(a,b)=>a&&b&&['openTime','closeTime','open','high','low','close','volume'].every(k=>a[k]===b[k]);
  // Own the exact renderer baseline. Never compare/mutate private fields
  // attached to user inputs by the upstream chart implementation.
  const equalCandle=(a,b)=>a&&b&&['time','open','high','low','close','color','borderColor','wickColor'].every(k=>a[k]===b[k]);
  function applyCandles(next){
    const old=renderedCandles,n=old.length;
    if(n===next.length&&old.every((p,i)=>equalCandle(p,next[i])))return;
    if(n&&next.length>=n&&old.slice(0,-1).every((p,i)=>equalCandle(p,next[i]))&&old[n-1].time===next[n-1]?.time){
      for(let i=n-1;i<next.length;i++)if(i>=n||!equalCandle(old[i],next[i])){candles.update({...next[i]});candleUpdates++;}
    }else{candles.setData(next.map(p=>({...p})));candleSets++;}
    renderedCandles=next;
  }
  function clearStudies(){
    interaction?.restorePaneFocus();
    for(const s of handles.values())chart.removeSeries(s.api);
    handles.clear();models.clear();paneVisuals.clear();paneLayoutCount=0;
    for(const visual of [fills,objects,markers,labels,tables])visual.setModels([]);
  }
  function commit(){
    frameRequest=0;
    if(!current)return;
    const dirty=[];
    for(const [id,item] of models){
      if(!compatible(item,current))continue;
      if(!item.dirty)continue;
      item.dirty=false;dirty.push(id);
      const alive=new Set();
      for(const line of item.model?.series||[]){
        const placement=line.overlay?'overlay':placementOf(id)||'overlay';
        const key=JSON.stringify([id,line.id]);alive.add(key);
        const hist=line.style==='style_histogram'||line.style==='style_columns';
        const broken=line.style==='style_linebr'||line.style==='style_steplinebr';
        let s=handles.get(key);
        if(s&&(s.style!==line.style||s.placement!==placement||s.base!==line.base)){interaction?.restorePaneFocus();chart.removeSeries(s.api);handles.delete(key);s=null;}
        if(!s){
          interaction?.restorePaneFocus();
          const options=hist?{base:line.base,color:line.color||'#b0b0b0',priceLineVisible:false,lastValueVisible:false}:{
            color:line.color||'#b0b0b0',lineWidth:Math.max(1,Math.min(4,Math.round(line.width))),
            lineType:line.style.includes('stepline')?lw.LineType.WithSteps:lw.LineType.Simple,
            lineStyle:line.lineStyle?.includes('dash')?lw.LineStyle.Dashed:line.lineStyle?.includes('dot')?lw.LineStyle.Dotted:lw.LineStyle.Solid,
            priceLineVisible:false,lastValueVisible:false
          };
          if(placement==='attached'){options.priceScaleId='attached:'+id;options.priceFormat={type:'volume'};}
          if(line.style==='style_circles'){options.lineVisible=false;options.pointMarkersVisible=true;options.pointMarkersRadius=Math.max(1,Math.min(4,line.width));}
          if(broken)options.lineVisible=false;
          const api=chart.addSeries(hist?lw.HistogramSeries:lw.LineSeries,options,line.overlay?0:studyPane(id));
          if(placement==='attached')api.priceScale().applyOptions({scaleMargins:{top:0.8,bottom:0},visible:false});
          const gapPainter=broken?new QihuiVisualPrimitive('brokenLine'):null;
          if(gapPainter)api.attachPrimitive(gapPainter);
          s={api,style:line.style,placement,base:line.base,id,points:[],gapPainter};handles.set(key,s);
        }
        const old=s.points,n=old.length,next=line.data;
        const eq=(a,b)=>a&&b&&a.time===b.time&&a.value===b.value&&a.color===b.color;
        if(n&&next.length>=n&&old.slice(0,-1).every((p,i)=>eq(p,next[i]))&&next[n-1]?.time===old[n-1].time){
          for(const p of next.slice(n-1))if(!eq(p,old[n-1]))s.api.update({...p});
        }else if(n!==next.length||!old.every((p,i)=>eq(p,next[i])))s.api.setData(next.map(p=>({...p})));
        // The official renderer may attach internal time fields to its input.
        // Keep the worker's accepted model and our comparison baseline isolated.
        s.points=next;
        s.gapPainter?.setModels([line]);
      }
      for(const [key,s] of handles)if(s.id===id&&!alive.has(key)){interaction?.restorePaneFocus();chart.removeSeries(s.api);handles.delete(key);}
    }
    // Exact formula-candle match before applying its visual colors.
    if(dirty.length||visualsDirty){
    const colors=new Map(),visibleObjects=[],visibleFills=[],visibleMarkers=[],visibleLabels=[],visibleTables=[];
    for(const job of current.studies){
      const item=models.get(job.id);
      if(!compatible(item,current))continue;
      for(const p of item.model?.paints||[])colors.set(p.time,p);
      for(const [key,out] of Object.entries({drawings:visibleObjects,fills:visibleFills,markers:visibleMarkers,labels:visibleLabels,tables:visibleTables})){
        for(const obj of item.model?.[key]||[])if(job.placement!=='pane'||obj.overlay)out.push(obj);
      }
    }
    // Only repaint candles when the accepted formula output actually changed.
    const nextPaints=current.market.bars.map(b=>{
      const row=candle(b),p=colors.get(row.time);
      if(!p||('open'in p&&['open','high','low','close'].some(k=>p[k]!==row[k])))return row;
      const {color,borderColor,wickColor}=p;
      return {...row,...(color?{color}:{}),...(borderColor?{borderColor}:{}),...(wickColor?{wickColor}:{})};
    });
    applyCandles(nextPaints);
    {
      fills.setModels(visibleFills);objects.setModels(visibleObjects,current.market.bars);
      markers.setModels(visibleMarkers.sort((a,b)=>a.time-b.time),current.market.bars);
      labels.setModels(visibleLabels.sort((a,b)=>a.time-b.time),current.market.bars);tables.setModels(visibleTables);
      rendered++;
    }
    orderStudyPanes();syncPaneVisuals();syncPaneLayout();
    visualsDirty=false;
    }
    const done=completions;completions=[];
    for(const {job,message} of done){
      if(current?.id!==job.id)job.resolve({superseded:true,done:message});
      else job.resolve({transport:job.transport,marketBytes:job.marketBytes,results:job.results,done:message,rendered,stale});
    }
  }
  function failAll(error){
    terminalError=error instanceof Error?error:Error(String(error));
    if(frameRequest)cancelAnimationFrame(frameRequest);frameRequest=0;
    if(active)active.reject(terminalError);if(queued)queued.reject(terminalError);
    for(const {job} of completions)job.reject(terminalError);
    completions=[];active=queued=null;ack=null;modelBaselines.clear();
    worker.terminate();
  }
  function requestRender(){if(!frameRequest&&!terminalError)frameRequest=requestAnimationFrame(()=>{
    try{commit();}catch(e){failAll(e);}
  });}
  function send(){
    if(terminalError||active||!queued)return;
    const job=queued;queued=null;active=job;
    const m=job.market,a=ack;
    // Explicit presentation-only jobs never enter PineTS. Clear the wire
    // acknowledgement so the next valid formula job must install a full input.
    if(m.renderOnly===true){
      ack=null;active=null;
      job.transport='render-only';job.marketBytes=0;
      completions.push({job,message:{kind:'done',epoch:m.epoch,revision:m.revision,renderOnly:true}});
      requestRender();return;
    }
    const same=a&&a.epoch===m.epoch&&a.symbol===m.symbol&&a.timeframe===m.timeframe&&
      JSON.stringify(a.symbolInfo)===JSON.stringify(m.symbolInfo);
    const n=a?.bars.length||0;
    const tail=same&&n&&m.bars.length>=n&&a.bars[n-1].openTime===m.bars[n-1].openTime&&
      a.bars.slice(0,-1).every((b,i)=>sameBar(b,m.bars[i]));
    const msg=tail?{kind:'tail',id:job.id,epoch:m.epoch,base:a.revision,revision:m.revision,bars:m.bars.slice(n-1),studies:job.studies}:
      {kind:'full',id:job.id,market:m,studies:job.studies};
    job.transport=msg.kind;job.marketBytes=JSON.stringify(msg.kind==='tail'?msg.bars:m.bars).length;
    msg.modelAcks=Object.fromEntries(job.studies.map(s=>[s.id,modelBaselines.get(s.id)?.token??null]));
    msg.measureModelWire=new URLSearchParams(location.search).get('measureWire')==='1';
    try{worker.postMessage(msg);sentJobs++;}catch(e){failAll(e);}
  }
  worker.onmessage=({data:m})=>{
    const job=active;
    if(terminalError)return;
    if(!job||m.id!==job.id){stale++;return;}
    if(m.kind==='installed'){ack=job.market;return;}
    if(m.kind==='model'||m.kind==='studyError'){
      if(m.kind==='model'){
        // Reconstruct even superseded results; acknowledgements refer only
        // to successfully received packets, never to an optimistic render.
        try{
          const decoded=QihuiModelDelta.unpack(modelBaselines.get(m.studyId),m.packet);
          modelBaselines.delete(m.studyId);modelBaselines.set(m.studyId,decoded);
          while(modelBaselines.size>8)modelBaselines.delete(modelBaselines.keys().next().value);
          const {packet,...meta}=m;
          m={...meta,model:decoded.model,modelTransport:packet.base===null?'full':'delta'};
        }catch(e){
          modelBaselines.delete(m.studyId);
          m={kind:'studyError',id:m.id,studyId:m.studyId,epoch:m.epoch,revision:m.revision,error:String(e)};
        }
      }
      job.results.push(m);
      const candidate={...m,structure:job.structure,jobId:job.id,dirty:true};
      if(m.epoch!==job.market.epoch||m.revision!==job.market.revision||!accepted(candidate,current)){stale++;return;}
      // A stale error must never replace an already successful model. The
      // current job still reports its error explicitly to the caller.
      if(current.id!==job.id){
        if(m.kind!=='model'){stale++;return;}
        monotonicAccepted++;
      }
      models.set(m.studyId,candidate);requestRender();
      return;
    }
    if(m.kind==='done'||m.kind==='failed'){
      if(m.kind==='failed')ack=null;
      active=null;completedJobs++;
      if(current?.id===job.id){completions.push({job,message:m});requestRender();}
      else job.resolve({superseded:true,done:m});
      send();
    }
  };
  worker.onerror=e=>failAll(Error(e.message||'Worker error'));
  worker.onmessageerror=()=>failAll(Error('Worker message decode error'));
  window.qihuiWebProbe={
    submit(market,studies){
      if(terminalError)return Promise.reject(terminalError);
      // Clone on entry: caller's later tick must not mutate an in-flight job.
      market=structuredClone(market);studies=structuredClone(studies);
      if(market.renderOnly===true){
        // Validate real chart data without imposing or inventing Pine fields.
        if(studies.length||market.symbolInfo!=null||!market.epoch||!market.symbol||!market.timeframe||
          typeof market.revision!=='string'||!Array.isArray(market.bars)||!market.bars.length||market.bars.length>8964)
          return Promise.reject(Error('Invalid render-only snapshot'));
        let previous=-Infinity;
        for(const b of market.bars){
          if(!['openTime','open','high','low','close','volume'].every(k=>Number.isFinite(b[k]))||
             b.openTime<=previous||b.high<Math.max(b.open,b.close,b.low)||
             b.low>Math.min(b.open,b.close)||b.volume<0)
            return Promise.reject(Error('Invalid render-only OHLCV or order'));
          previous=b.openTime;
        }
      }
      const before=current?.market;
      const newIdentity=!before||before.epoch!==market.epoch||before.symbol!==market.symbol||before.timeframe!==market.timeframe;
      const n=before?.bars.length||0;
      // Same length, exact historical prefix, same last bar timestamp,
      // metadata and study parameters. No relaxation for rollover, history,
      // input/source changes, symbol metadata or corrected historical data.
      const sameStructure=!newIdentity&&n===market.bars.length&&n>0&&
        before.bars[n-1].openTime===market.bars[n-1].openTime&&
        before.bars[n-1].closeTime===market.bars[n-1].closeTime&&
        before.bars.slice(0,-1).every((b,i)=>sameBar(b,market.bars[i]))&&
        JSON.stringify(before.symbolInfo)===JSON.stringify(market.symbolInfo)&&
        JSON.stringify(current.studies)===JSON.stringify(studies);
      if(!sameStructure)structure++;
      if(newIdentity){interaction?.reset();drawings.reset();clearStudies();}
      candleCount=market.bars.length;
      const enabled=new Set(studies.map(s=>s.id));
      for(const [id] of models)if(!enabled.has(id)){models.delete(id);visualsDirty=true;}
      for(const [key,s] of handles)if(!enabled.has(s.id)){interaction?.restorePaneFocus();chart.removeSeries(s.api);handles.delete(key);}
      const onlyTail=!newIdentity&&n&&market.bars.length>=n&&before.bars[n-1].openTime===market.bars[n-1].openTime&&before.bars.slice(0,-1).every((b,i)=>sameBar(b,market.bars[i]));
      // Preserve the current exchange-time anchor when prepending history.
      const prepend=!newIdentity&&n&&market.bars.length>=n?market.bars.findIndex(b=>b.openTime===before.bars[0].openTime):0;
      const priorRange=prepend>0?chart.timeScale().getVisibleLogicalRange():null;
      if(onlyTail){
        // Retain the accepted historical paints until new exact output
        // arrives; immediately display authoritative changed OHLC.
        const next=renderedCandles.slice(0,n-1);
        for(let i=n-1;i<market.bars.length;i++){
          const b=market.bars[i],row=candle(b),previous=renderedCandles[i];
          const unchanged=previous&&['time','open','high','low','close'].every(k=>previous[k]===row[k]);
          next.push(unchanged?previous:row);
        }
        applyCandles(next);
      }else applyCandles(market.bars.map(candle));
      updateLatestPrice(market.bars.at(-1));
      if(newIdentity)chart.timeScale().setVisibleLogicalRange({from:Math.max(0,market.bars.length-52),to:market.bars.length+1});
      else if(priorRange)chart.timeScale().setVisibleLogicalRange({from:priorRange.from+prepend,to:priorRange.to+prepend});
      return new Promise((resolve,reject)=>{
        if(queued){queued.resolve({superseded:true});coalescedJobs++;}
        current={id:++serial,structure,market,studies,resolve,reject,results:[]};queued=current;
        peakOutstanding=Math.max(peakOutstanding,Number(!!active)+Number(!!queued));
        send();
      });
    },
    drawingCommand:action=>drawings.command(action),
    drawingClaims:(x,y)=>drawings.claim(x,y),
    drawingState:()=>drawings.state(),
    loadDrawings:doc=>drawings.load(doc),
    onDrawingDocument:cb=>drawings.onDocument(cb),
    applyAppearance(next){
      if(QihuiModelDelta.equal(theme,next))return;
      theme=next;
      interaction?.setPaneResizeEnabled(next.paneResizeEnabled!==false);
      const toward=theme.dark?255:0,wenhua=theme.appearanceMode==='wenhua',light=theme.appearanceMode==='light';
      const grid=wenhua?'#431616':light?'#d0d0d0':mixSurface(theme.background,toward,theme.dark?0.035:0.06);
      const border=mixSurface(theme.background,toward,theme.dark?0.025:0.045);
      chart.applyOptions({layout:{background:{type:'solid',color:theme.background},textColor:wenhua?'#aaaaaa':light?'#7d7d7d':theme.dark?'#aab4c3':'#526074',fontSize:11,fontFamily:'-apple-system, BlinkMacSystemFont, sans-serif',panes:{separatorColor:border,separatorHoverColor:grid}},
        grid:{vertLines:{visible:false,color:grid},horzLines:{visible:true,color:grid}},
        rightPriceScale:{borderVisible:false,alignLabels:true,minimumWidth:0,tickMarkDensity:3.5},
        timeScale:{borderVisible:false,secondsVisible:false}});
      document.body.style.background=theme.background;
      const options={upColor:theme.hollow?'transparent':theme.up,downColor:theme.downHollow?'transparent':theme.down,borderUpColor:theme.up,borderDownColor:theme.down,wickUpColor:theme.up,wickDownColor:theme.down,priceLineVisible:false,lastValueVisible:false};
      if(Number.isFinite(theme.tick)&&theme.tick>0){
        const tick=theme.tick;
        const precision=Array.from({length:9},(_,i)=>i).find(i=>Math.abs(tick*10**i-Math.round(tick*10**i))<1e-7)??8;
        options.priceFormat={type:'price',minMove:tick,precision};
      }else options.priceFormat={type:'price',minMove:0.01,precision:2};
      candles.applyOptions(options);
      if(current){updateLatestPrice(current.market.bars.at(-1));visualsDirty=true;requestRender();}
    },
    installNativeCallbacks(callbacks){
      chart.timeScale().subscribeVisibleTimeRangeChange(r=>{if(r)callbacks.viewport(r);});
      chart.subscribeCrosshairMove(e=>callbacks.crosshair(typeof e.time==='number'?e.time:null));
      interaction?.onPaneWeights(callbacks.paneWeights);
    },
    appearanceProbe:()=>({gapLines:[...handles.values()].filter(s=>s.gapPainter).map(s=>({painted:s.gapPainter.painted,lineVisible:s.api.options().lineVisible,points:s.points})),grid:chart.options().grid,layout:chart.options().layout,right:chart.options().rightPriceScale,
      priceFormat:candles.options().priceFormat,latest:latestPriceLine?.options(),axisWidth:chart.priceScale('right',0).width(),
      timeSample:formatTime(1700000000),studyAxes:[...handles.values()].map(s=>({id:s.id,pane:paneOf(s.api),scale:s.api.options().priceScaleId})),
      panes:chart.panes().map(p=>({height:p.getHeight(),weight:p.getStretchFactor()})),
      subpaneVisuals:[...paneVisuals.values()].map(e=>Object.fromEntries(Object.entries(e.visuals).map(([k,v])=>[k,{models:v.models.length,painted:v.painted}])))}),
    // Read-only applied-state evidence; no history scan or indicator work.
    latestPriceState:(verifySeries=false)=>({candle:renderedCandles.at(-1)?.close??null,line:latestPriceLine?.options().price??null,
      // Test-only explicit readback of official series data; never scan on the native hot path.
      ...(verifySeries?{series:candles.data().at(-1)?.close??null}:{})}),
    visibleTimeRange:()=>chart.timeScale().getVisibleRange(),
    queueState:()=>({sentJobs,completedJobs,coalescedJobs,peakOutstanding,monotonicAccepted,structure,active:active?.market.revision??null,queued:queued?.market.revision??null,current:current?.market.revision??null,terminalError:terminalError?.message??null}),
    viewport:()=>chart.timeScale().getVisibleLogicalRange(),
    setViewport:r=>chart.timeScale().setVisibleLogicalRange(r),
    interaction:()=>interaction?.state(),
    interactionCoordinate:i=>interaction?.coordinate(i),
    summary:()=>({candleCount,studyCount:new Set([...handles.values()].map(s=>s.id)).size,
      visuals:{objects:objects.models.length,fills:fills.models.length,labels:labels.models.length,tables:tables.models.length,paintedFills:fills.painted,paintedLabels:labels.painted,paintedCells:tables.painted},errors:[...models.values()].filter(x=>x.error).map(x=>x.error)}),
    state:()=>({visuals:{objects:objects.models.length,fills:fills.models.length,markers:markers.models.length,paintedFills:fills.painted,paintedMarkers:markers.painted,labels:labels.models.length,tables:tables.models.length,paintedLabels:labels.painted,paintedCells:tables.painted},candleCount:candleCount,candleSets,candleUpdates,series:[...handles.values()].map(s=>({id:s.id,points:s.api.data()})),
      models:[...models.values()].map(x=>({id:x.studyId,revision:x.revision,jobId:x.jobId,structure:x.structure,lagging:x.jobId!==current?.id,unsupported:x.model?.unsupported,error:x.error})),rendered,stale}),
    destroy:()=>{failAll(Error('Chart disposed'));interaction?.destroy();drawings.destroy();worker.terminate();chart.remove();}
  };
})();
