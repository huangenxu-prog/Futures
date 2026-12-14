// Simulator-only fixture; uses the identical shipped experiment host and Worker.
// No synthetic DOM gestures are generated here.
(()=>{
  const events={maxTouches:0,touchMoves:0,errors:0,everCrosshair:false},contacts=new Set(),trace=[];
  let activeStart=null;
  let ready=false,error=null,computeMs=null;
  const brt=new URLSearchParams(location.search).get('fixture')==='brt';
  window.addEventListener('error',e=>{events.errors++;error=String(e.message||e.error||'error');});
  window.addEventListener('unhandledrejection',e=>{events.errors++;error=String(e.reason);});
  const surface=document.getElementById('vela-input-surface');
  if(surface){
    const note=(e,extra={})=>{trace.push({event:e.type,id:e.pointerId,primary:e.isPrimary,x:Math.round(e.clientX),y:Math.round(e.clientY),at:Math.round(performance.now()),...extra});if(trace.length>18)trace.shift();};
    surface.addEventListener('pointerdown',e=>{if(e.pointerType==='touch'){
      contacts.add(e.pointerId);events.maxTouches=Math.max(events.maxTouches,contacts.size);
      if(contacts.size===1)activeStart={id:e.pointerId,x:e.clientX,y:e.clientY,at:performance.now(),maxTravel:0};
      else activeStart=null;
      note(e);
    }},true);
    surface.addEventListener('pointermove',e=>{if(e.pointerType==='touch'){
      events.touchMoves++;if(activeStart?.id===e.pointerId)activeStart.maxTravel=Math.max(activeStart.maxTravel,Math.hypot(e.clientX-activeStart.x,e.clientY-activeStart.y));
    }},true);
    for(const type of ['pointerup','pointercancel','lostpointercapture'])surface.addEventListener(type,e=>{
      if(e.pointerType!=='touch')return;
      if(activeStart?.id===e.pointerId){note(e,{heldMs:Math.round(performance.now()-activeStart.at),maxTravel:activeStart.maxTravel});activeStart=null;}else note(e);
      contacts.delete(e.pointerId);
    },true);
  }
  window.qihuiIOSProbe=()=>{
    const api=window.qihuiWebProbe,i=api?.interaction();
    if(i?.crosshair)events.everCrosshair=true;
    const summary=api?.summary();
    return {ready,error,range:api?.viewport(),pending:i?.pending,animation:i?.animation,
      crosshair:i?.crosshair,bars:ready?summary?.candleCount:0,
      studies:ready?summary?.studyCount:0,visuals:summary?.visuals,computeMs,
      nativePaneFocus:i?.nativePaneFocus,focusedPane:i?.focusedPane,paneVisibility:i?.paneVisibility,panes:i?.panes,
      paneWeights:api?.appearanceProbe().panes.map(p=>p.weight),workerJobs:api?.queueState().sentJobs,
      engineVersion:LightweightCharts.version(),
      offline:location.protocol==='file:',cursorAttempts:i?.cursorAttempts,cursorActivations:i?.cursorActivations,cursorRejects:i?.cursorRejects,lastCursorReject:i?.lastCursorReject,activeTouches:contacts.size,trace:trace.slice(),...events};
  };
  // Observe the short-lived crosshair even if native XCTest queries after lift.
  setInterval(()=>{if(window.qihuiWebProbe?.interaction()?.crosshair)events.everCrosshair=true;},40);
  const bars=Array.from({length:3000},(_,i)=>{
    const open=100+Math.sin(i/3),openTime=1700000000000+i*60000;
    return {open,high:open+2,low:open-2,close:open,volume:i,openTime,closeTime:openTime+60000};
  });
  const metadata={mintick:1,minmove:1,pricescale:1,pointvalue:10,mincontract:null,timezone:'Asia/Shanghai',type:'futures',currency:'CNY',prefix:'SHFE',ticker:'rb',description:'rb'};
  const jobs=brt?[{id:'brt',source:globalThis.QihuiBRTFixtureSource,cacheable:false,placement:'overlay'}]:[{id:'ema',source:'//@version=6\nindicator("Fixture")\nplot(ta.ema(close,20))',cacheable:true,placement:'overlay'},
    {id:'roc',source:'//@version=6\nindicator("Fixture")\nplot(ta.roc(close,12))',cacheable:true,placement:'pane'}];
  window.qihuiWebProbe.submit({epoch:'ios',revision:'0',symbol:'SHFE:rb',timeframe:'1',symbolInfo:metadata,bars},jobs).then(r=>{
    if(r.done?.kind!=='done'||r.results.filter(x=>x.kind==='model').length!==jobs.length)throw Error(JSON.stringify(r.results.map(x=>({kind:x.kind,error:x.error}))));
    if(brt){
      const item=r.results[0],m=item.model;
      if(m.unsupported.length||m.paints.length!==3000||!m.labels.length||!m.tables.length)throw Error('Incomplete BRT visual output: '+JSON.stringify(m.unsupported));
      computeMs=item.computeMs;
    }
    ready=true;
  }).catch(e=>{events.errors++;error=String(e);});
})();
