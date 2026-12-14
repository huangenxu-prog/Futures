// Actual app DEBUG route only. No service, orders or indicator calculations here.
(()=>{
  const api=window.qihuiWebProbe;
  let epoch=null,revision=null,rangeRAF=0,lastTime=null,lastEmit=0;
  const post=(type,body={})=>window.webkit?.messageHandlers?.qihuiLightweight?.postMessage({type,epoch,revision,...body});
  const viewport=()=>{
    if(rangeRAF)return;
    rangeRAF=requestAnimationFrame(()=>{
      rangeRAF=0;const r=api.visibleTimeRange();
      const logical=api.viewport();
      if(r&&typeof r.from==='number'&&typeof r.to==='number'&&r.from<r.to)post('viewport',{from:r.from*1000,to:r.to*1000,logicalFrom:logical?.from??null});
    });
  };
  api.installNativeCallbacks({viewport,crosshair(time){
    // Keep the header path light; clear on release immediately.
    const now=performance.now();
    if(time===lastTime)return;
    if(time!==null&&now-lastEmit<50)return;
    lastTime=time;lastEmit=now;post('crosshair',{time});
  }});
  window.qihuiNativeSubmit=({market,studies,theme,warnings})=>{
    epoch=market.epoch;revision=market.revision;
    api.applyAppearance(theme);
    const identity=epoch,version=revision;
    const work=api.submit(market,studies);
    post('applied',{time:market.bars.at(-1).openTime/1000});
    viewport();
    work.then(result=>{
      if(result.superseded||epoch!==identity||revision!==version)return;
      const errors=[...warnings,...result.results.filter(x=>x.kind!=='model').map(x=>x.error||'指标计算失败')];
      for(const r of result.results.filter(x=>x.kind==='model'))if(r.model.unsupported.length)errors.push(r.studyId+': '+r.model.unsupported.join(','));
      if(result.done.kind!=='done')errors.push(result.done.error||'Worker 执行失败');
      post('studies',{rows:market.bars.length,count:result.results.filter(x=>x.kind==='model').length,warning:errors.join('；')});
    }).catch(e=>post('error',{message:String(e)}));
    return true;
  };
})();
