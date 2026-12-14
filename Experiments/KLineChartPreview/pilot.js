/* Independent preview only. KLineChart v10 official loader owns chart data.
   PineTS executes the unmodified formula; this adapter maps plot samples only. */
window.startKLineChartPreview = function({element, symbol, period, loadHistory, subscribe, source, symbolInfo}) {
  let release;
  const chart = klinecharts.init(element, {
    locale: 'zh-CN', timezone: 'Asia/Shanghai',
    styles: {candle:{type:'candle_up_stroke',bar:{upColor:'#ef5350',downColor:'#26a69a',noChangeColor:'#b0b0b0'}}}
  });
  const mapBar = ({time,open,high,low,close,volume}) =>
    ({timestamp:time*1000,open,high,low,close,volume});
  chart.setDataLoader({
    async getBars({type,timestamp,callback}) {
      const page = await loadHistory({type,before:timestamp == null ? null : timestamp/1000});
      callback(page.bars.map(mapBar),page.more);
    },
    subscribeBar({callback}) { release=subscribe(bar=>callback(mapBar(bar))); },
    unsubscribeBar() { release?.(); release=undefined; }
  });
  // Only visual output mapping. No BRT math, no updateTail or new scheduler.
  const names=['Center Line','Trail Outer','Band Center','Bearish Upper Band','Bullish Lower Band','Entry Price','TP1 Level','TP2 Level','TP3 Level','TP4 Level','TP5 Level'];
  let outputs;
  klinecharts.registerIndicator({
    name:'QIHUI_BRT_PREVIEW',shortName:'BRT',series:'price',
    figures:names.map((name,i)=>({key:'p'+i,title:name+' ',type:'line'})),
    async calc(data) {
      const bars=data.map(b=>({openTime:b.timestamp,closeTime:b.timestamp+period.span*60000,
        open:b.open,high:b.high,low:b.low,close:b.close,volume:b.volume}));
      const provider={async getMarketData(){return bars;},async getSymbolInfo(){return {...symbolInfo,tickerid:symbol};}};
      const pine=new PineTSLib.PineTS(provider,symbol,String(period.span),bars.length);
      const ctx=await pine.run(new PineTSLib.Indicator(source),undefined,undefined,{sourceMode:'nativePine'});
      outputs=ctx.plots;
      const result={};
      names.forEach((name,i)=>{
        for(const point of outputs[name]?.data??[]){
          if(typeof point.value!=='number'||!Number.isFinite(point.value)) continue;
          (result[point.time]??={})['p'+i]=point.value;
        }
      });
      return result;
    }
  });
  chart.setSymbol({ticker:symbol,pricePrecision:1,volumePrecision:0});
  chart.setPeriod(period);
  chart.createIndicator('MA',true);
  chart.createIndicator('VOL');
  chart.createIndicator({name:'QIHUI_BRT_PREVIEW',paneId:'candle_pane'},true);
  return {chart,plots:()=>outputs,dispose:()=>klinecharts.dispose(element)};
};
