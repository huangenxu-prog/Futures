"use strict";
(async()=>{
try{
 const el=document.getElementById("chart"), L=window.LightweightCharts;
 const chart=L.createChart(el,{width:el.clientWidth,height:el.clientHeight,layout:{background:{type:"solid",color:"#101010"},textColor:"#aaaaaa",attributionLogo:true},grid:{vertLines:{color:"#252525"},horzLines:{color:"#252525"}},timeScale:{timeVisible:true,secondsVisible:false,barSpacing:7},localization:{timeFormatter:t=>new Intl.DateTimeFormat("zh-CN",{timeZone:"Asia/Shanghai",month:"2-digit",day:"2-digit",hour:"2-digit",minute:"2-digit",hour12:false}).format(new Date(t*1000))}});
 chart.applyOptions({timeScale:{tickMarkFormatter:t=>new Intl.DateTimeFormat("zh-CN",{timeZone:"Asia/Shanghai",hour:"2-digit",minute:"2-digit",hour12:false}).format(new Date(t*1000))}});
 const candles=chart.addSeries(L.CandlestickSeries,{upColor:"#101010",downColor:"#19a273",borderUpColor:"#e44c4c",borderDownColor:"#19a273",wickUpColor:"#e44c4c",wickDownColor:"#19a273"});
 const volume=chart.addSeries(L.HistogramSeries,{priceFormat:{type:"volume"}},1);
 const cv=b=>({time:b.time,open:b.open,high:b.high,low:b.low,close:b.close});
 const vv=b=>({time:b.time,value:b.volume,color:b.close>=b.open?"#e44c4c":"#19a273"});
 new ResizeObserver(()=>chart.resize(el.clientWidth,el.clientHeight)).observe(el);
 const equal=(a,b)=>a&&a.time===b.time&&Math.abs(a.close-b.close)<1e-6&&a.open===b.open&&a.high===b.high&&a.low===b.low;
 await Pilot.run("tv",{
  set(rows){candles.setData(rows.map(cv));volume.setData(rows.map(vv));chart.timeScale().scrollToRealTime();},
  update(b){candles.update(cv(b));volume.update(vv(b));},
  latest(){chart.timeScale().scrollToRealTime();},
  verify(b,n){const a=candles.data(),v=volume.data();return a.length===n&&v.length===n&&equal(a[n-1],b)&&v[n-1].value===b.volume;},
  gaps(rows){const i=rows.length-18;const x=j=>chart.timeScale().timeToCoordinate(rows[j].time);return [x(i)-x(i-1),x(i+1)-x(i)];}
 });
}catch(e){Pilot.report({ok:false,engine:"tv",error:String(e)});}
})();
