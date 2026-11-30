"use strict";
(async()=>{
try {
 const el=document.getElementById("chart"), chart=window.klinecharts.init(el);
 if(!chart) throw new Error("KLineChart init failed");
 chart.setStyles("dark");chart.setTimezone("Asia/Shanghai");chart.setBarSpace(7);
 chart.setPeriod({span:5,type:"minute"});
 let current=[], live=null;
 const cv=b=>({timestamp:b.time*1000,open:b.open,high:b.high,low:b.low,close:b.close,volume:b.volume});
 chart.setDataLoader({getBars:({type,callback})=>callback(type==="init"?current:[],false),subscribeBar:({callback})=>{live=callback;},unsubscribeBar:()=>{live=null;}});
 chart.createIndicator("VOL");
 new ResizeObserver(()=>chart.resize()).observe(el);
 await Pilot.run("klc",{
  set(rows,symbol){current=rows.map(cv);chart.setSymbol({ticker:symbol,pricePrecision:2,volumePrecision:0});chart.resetData();chart.scrollToRealTime();},
  update(b){if(!live)throw new Error("no live subscription");live(cv(b));},
  latest(){chart.scrollToRealTime();},
  verify(b,n){const a=chart.getDataList(),v=a[n-1];return a.length===n&&v&&v.timestamp===b.time*1000&&Math.abs(v.close-b.close)<1e-6&&v.volume===b.volume&&v.open===b.open&&v.high===b.high&&v.low===b.low;},
  gaps(rows){const i=rows.length-18;const x=j=>chart.convertToPixel({timestamp:rows[j].time*1000},{paneId:"candle_pane"}).x;return [x(i)-x(i-1),x(i+1)-x(i)];}
 });
}catch(e){Pilot.report({ok:false,engine:"klc",error:String(e)});}
})();
