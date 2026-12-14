/* Offline device preview only. The upstream library handles display,
   scaling and crosshair; no network, order, custom drawing or tick policy. */
(async()=>{
  const report = data => window.webkit?.messageHandlers?.candidate?.postMessage(data);
  const error = e => report({kind:'error',message:String(e?.message??e)});
  window.addEventListener('error',e=>error(e.message));
  window.addEventListener('unhandledrejection',e=>error(e.reason));
  try{
    const api=RendererPilot,el=document.getElementById('chart');
    const history=Array.from({length:400},(_,i)=>{
      const open=3200+Math.sin(i/18)*70+i*.1,close=open+Math.sin(i/3)*8;
      return {time:1700000000+i*900,open,high:Math.max(open,close)+3,low:Math.min(open,close)-3,close,volume:100+i};
    });
    const chart=api.createChart(el,{autoSize:true,localization:{locale:'zh-CN'},
      layout:{background:{color:'#151515'},textColor:'#ddd'},timeScale:{timeVisible:true}});
    const main=chart.addSeries(api.CandlestickSeries,{upColor:'#ef5350',downColor:'#26a69a',
      borderUpColor:'#ef5350',borderDownColor:'#26a69a',wickUpColor:'#ef5350',wickDownColor:'#26a69a'});
    const brt=new api.IndicatorRenderer(chart,{mainSeries:main,onUnorderedData:x=>{throw Error('Unordered BRT '+JSON.stringify(x));}});
    const flame=new api.IndicatorRenderer(chart,{mainSeries:main,paneIndex:1,onUnorderedData:x=>{throw Error('Unordered flame '+JSON.stringify(x));}});
    const nativeBar=({time,open,high,low,close})=>({time,open,high,low,close});
    let rows=history.slice(200), busy=false;
    async function render(snapshot){
      const bars=snapshot.map(b=>({openTime:b.time*1000,closeTime:(b.time+900)*1000,
        open:b.open,high:b.high,low:b.low,close:b.close,volume:b.volume}));
      async function calculate(source,overlay){
        const provider={async getMarketData(){return bars.map(b=>({...b}));},
          async getSymbolInfo(){return {tickerid:'OFFLINE',mintick:.1,timezone:'Asia/Shanghai',type:'futures',currency:'CNY'};}};
        const ctx=await new PineTSLib.PineTS(provider,'OFFLINE','15',bars.length)
          .run(new PineTSLib.Indicator(source),undefined,undefined,{sourceMode:'nativePine'});
        return mapPineBrt(ctx.plots,snapshot,{overlay});
      }
      const a=await calculate(window.BRT_SOURCE,true),b=await calculate(window.FLAME_SOURCE,false);
      main.setData(snapshot.map(nativeBar));
      brt.render(a.entry,a.result,snapshot,{reuseSeries:true,titleVisible:true});
      flame.render(b.entry,b.result,snapshot,{reuseSeries:true,titleVisible:true});
      const actual=main.data();
      if(actual.length!==snapshot.length||actual.some((p,i)=>['time','open','high','low','close'].some(k=>p[k]!==snapshot[i][k])))
        throw Error('Native OHLC mismatch');
    }
    chart.subscribeCrosshairMove(param=>{
      const bar=param.seriesData.get(main);
      report({kind:'crosshair',time:typeof param.time==='number'?param.time:null,close:bar?.close??null});
    });
    await render(rows);
    chart.timeScale().fitContent();
    window.candidateCommand=async(action)=>{
      if(action==='latest'){chart.timeScale().scrollToRealTime();return true;}
      if(action==='history'){
        if(busy||rows.length===history.length)return false;
        busy=true;
        try{await render(history);rows=history;return true;}
        finally{busy=false;}
      }
      throw Error('Unsupported preview command '+action);
    };
    report({kind:'ready',tools:[]});
  }catch(e){error(e);throw e;}
})();
