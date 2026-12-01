// Shared browser-bundle contract probe; no market data provider or network.
globalThis.qihuiPineProbe = async function(trendSource, macdSource, fillSource) {
  function assert(ok, msg) { if (!ok) throw new Error(msg); }
  function close(a,b) { return typeof a === 'number' && Math.abs(a-b)<1e-7; }
  const bars = Array.from({length:1200}, (_,i)=>{
    const c = 100 + i*0.025 + 8*Math.sin(i*0.23) + 2*Math.sin(i*0.61);
    const t = 1700000000000+i*1800000;
    return {open:c+0.4*Math.cos(i), high:c+1, low:c-1, close:c, volume:100+i, openTime:t, closeTime:t+1799999};
  });
  assert([...new TextEncoder().encode('A买☀😀\ud800')].join(',')==='65,228,185,176,226,152,128,240,159,152,128,239,191,189','UTF8 encoder contract');
  const ctrl = new AbortController();
  let count=0;
  ctrl.signal.addEventListener('abort',()=>count++,{once:true});
  ctrl.abort();ctrl.abort();
  assert(ctrl.signal.aborted && count===1,'AbortController contract');
  let rejected=false;
  try { await qihuiRunPine({source:'() => 1',bars,symbol:'QIHUI:TEST',timeframe:'30'}); } catch(e) {rejected=true;}
  assert(rejected,'Unversioned script accepted');
  const run = async source => {
    const start = Date.now();
    const plots=await qihuiRunPine({source,bars,symbol:'QIHUI:TEST',timeframe:'30'});
    return {plots, ms:Date.now()-start};
  };
  function series(plots,title) {
    const p = Object.values(plots).find(p=>p.title===title);
    assert(p && Array.isArray(p.data), 'Missing series '+title);
    return p;
  }
  const trend = await run(trendSource), macd = await run(macdSource);
  const stop = series(trend.plots,'Stop'), buy = series(trend.plots,'Buy'), sell = series(trend.plots,'Sell'), color = series(trend.plots,'TrendColor');
  const map = p => new Map(p.data.map(d=>[d.time,d]));
  const sm=map(stop), bm=map(buy), sem=map(sell), cm=map(color);
  let t2=null,n2=null,y=0, buys=0,sells=0;
  for (let i=2;i<bars.length;i++) {
    const p=bars[i], prev=y;
    if(p.high<bars[i-2].high && bars[i-1].high<bars[i-2].high)t2=bars[i-2].high;
    if(p.low>bars[i-2].low && bars[i-1].low>bars[i-2].low)n2=bars[i-2].low;
    if(t2!==null && p.close>t2)y=-1;
    else if(n2!==null && p.close<n2)y=1;
    if(i<8)continue;
    const windows=[1,2,3,5,8].map(n=>bars.slice(i-n+1,i+1));
    const tt=windows.reduce((a,w)=>a+Math.max(...w.map(b=>b.high)),0)/5;
    const nn=windows.reduce((a,w)=>a+Math.min(...w.map(b=>b.low)),0)/5;
    const t=p.openTime;
    assert(close(sm.get(t)?.value,y<=0?nn:tt),'Stop mismatch '+i);
    const bc=cm.get(t)?.options?.color;
    assert(typeof bc==='string' && bc.toLowerCase()===(y>=0?'#23c6c8':'#ff5b5b'),'Bar color mismatch '+i+' '+bc);
    const b=bm.get(t),s=sem.get(t);
    const isBuy=prev>=0 && y<0, isSell=prev<=0 && y>0;
    assert(Number.isFinite(b?.value)===isBuy,'Buy signal mismatch '+i);
    assert(Number.isFinite(s?.value)===isSell,'Sell signal mismatch '+i);
    if(isBuy){assert(close(b.value,nn)&&b.options?.text==='买','Buy data mismatch '+i);buys++;}
    if(isSell){assert(close(s.value,tt)&&s.options?.text==='卖','Sell data mismatch '+i);sells++;}
  }
  assert(buys>0 && sells>0,'Fixture did not trigger both signals');
  const hist=series(macd.plots,'MACD'),diff=series(macd.plots,'DIFF'),dea=series(macd.plots,'DEA');
  const dm=map(diff),em=map(dea),colors=new Set();
  for(const d of hist.data) {
    const a=dm.get(d.time)?.value,b=em.get(d.time)?.value;
    if(Number.isFinite(a)&&Number.isFinite(b)&&Number.isFinite(d.value)){
      assert(close(d.value,2*(a-b)),'MACD arithmetic mismatch');
      if(d.options?.color)colors.add(d.options.color.toLowerCase());
    }
  }
  for(const c of ['#ff5b5b','#805c60','#23c6c8','#466d70'])assert(colors.has(c),'Missing histogram color '+c);
  const glyphs={};
  for(const [title,char] of [['Sun','☀'],['Moon','☾']]){
    const p=series(macd.plots,title);
    const events=p.data.filter(d=>d.value===true || (typeof d.value==='number'&&d.value!==0&&Number.isFinite(d.value)));
    assert(events.length>0 && events.every(d=>d.options?.char===char),'Missing glyph '+title);
    glyphs[title]=events.length;
  }
  const fills=await run(fillSource);
  const band=series(fills.plots,'Band'),gradient=series(fills.plots,'Gradient');
  assert(band.options?.style==='fill' && band.data.some(d=>typeof d.options?.color==='string'),'Missing dynamic fill');
  assert(gradient.options?.gradient===true && gradient.data.some(d=>Number.isFinite(d.options?.top_value)&&typeof d.options?.top_color==='string'&&typeof d.options?.bottom_color==='string'),'Missing gradient payload');
  const pack=plots=>({entries:Object.entries(plots).map(([id,payload])=>({id,payload}))});
  globalThis.qihuiProbeFrames={trend:pack(trend.plots),macd:pack(macd.plots),fills:pack(fills.plots)};
  return {fillMs:fills.ms,bars:bars.length,trendMs:trend.ms,macdMs:macd.ms,buys,sells,glyphs,colors:[...colors],trendPlotKeys:Object.keys(trend.plots),macdPlotKeys:Object.keys(macd.plots)};
};
