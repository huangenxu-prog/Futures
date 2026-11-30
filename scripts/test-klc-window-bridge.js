"use strict";
// Exercise the actual bridge script against a minimal public-API harness.
// This tests transport sequencing, not upstream rendering or touch behavior.
const assert=require("node:assert/strict"),fs=require("node:fs"),vm=require("node:vm");
let loader, data=[], reports=[], symbol, resets=0, liveCalls=0, styles=[];
const chart={
  setLocale(){},setTimezone(){},setBarSpace(){},setOffsetRightDistance(){},setStyles(s){styles.push(s);},resize(){},
  setDataLoader(x){loader=x;},subscribeAction(){},setPeriod(){},
  setSymbol(s){symbol=s.ticker;this.resetData();},
  resetData(){resets++;loader.unsubscribeBar();loader.getBars({type:"init",callback:r=>data=r.slice()});
    loader.subscribeBar({callback:b=>{liveCalls++;if(data.at(-1)?.timestamp===b.timestamp)data[data.length-1]=b;else data.push(b);}});},
  getDataList(){return data;},getVisibleRange(){return {to:data.length};},
  scrollToRealTime(){},scrollToTimestamp(){}
};
const el={hidden:false},document={getElementById:()=>el,body:{style:{}}};
const window={klinecharts:{init:()=>chart},webkit:{messageHandlers:{chartCandidate:{postMessage:x=>reports.push(x)}}},addEventListener(){}};
const context={window,document,ResizeObserver:class{observe(){}},QihuiNativeTools:{attach:()=>({changeScope(){},syncSettings(){},probe(){return null;}})},QihuiIndicatorBridge:{attach:()=>({sync:()=>0})}};
vm.runInNewContext(fs.readFileSync(require.resolve("../ChartAssets/chart.js"),"utf8"),context);
const api=window.QihuiChart,bar=(time,close=10)=>({time,open:10,high:20,low:5,close,volume:1});
const palette={dark:true,hollow:true,up:"#ff0000",down:"#00ff00",doji:"#ffffff",background:"#000000"};
const frame=(symbol,bars,hasMoreHistory=true)=>({symbol,period:300,precision:0,palette,bars,hasMoreHistory,nativeIndicators:[],indicators:[]});
const times=()=>data.map(b=>b.timestamp/1000);
api.apply(frame("A",[bar(100),bar(400),bar(700)]));
assert.equal(symbol,"A");assert.deepEqual(Array.from(times()),[100,400,700]);
api.apply(frame("A",[bar(100),bar(400),bar(700,11)]));
assert.equal(liveCalls,1);assert.equal(data.at(-1).close,11);
loader.getBars({type:"forward",timestamp:100000,callback:(r,m)=>{data=[...r,...data];assert.equal(m.forward,false);}});
const req=reports.findLast(r=>r.kind==="history");
assert.equal(req.scope,"A/300");assert.equal(req.before,100);
api.apply(frame("A",[bar(100),bar(400),bar(700,12),bar(1000)]));
assert.equal(data.at(-1).close,11);
assert.equal(api.finishHistory(req.id,{bars:[bar(10),bar(50)],more:false}),true);
assert.deepEqual(Array.from(times()),[10,50,100,400,700,1000]);assert.equal(data[4].close,12);
assert.equal(api.finishHistory(req.id,{bars:[bar(1)],more:false}),false);
api.apply(frame("B",[bar(2000),bar(2300)]));
loader.getBars({type:"forward",timestamp:2000000,callback:r=>{data=[...r,...data];}});
const stale=reports.findLast(r=>r.kind==="history");
api.apply(frame("C",[bar(4000),bar(4300)]));
assert.equal(api.finishHistory(stale.id,{bars:[bar(1000)],more:false}),false);
assert.equal(symbol,"C");assert.deepEqual(Array.from(times()),[4000,4300]);
assert.equal(reports.filter(r=>r.kind==="error").length,0);
assert.equal(styles.some(s=>s?.candle?.tooltip?.showRule==="none"),false);
api.apply({...frame("PREVIEW",[bar(5000),bar(5300)],false),preview:true});
const previewStyle=styles.at(-1);
assert.equal(previewStyle.candle.tooltip.showRule,"none");
assert.equal(previewStyle.indicator.tooltip.showRule,"none");
assert.equal(previewStyle.candle.priceMark.show,false);
assert.equal(previewStyle.crosshair.show,false);
const count=styles.length;
api.apply({...frame("PREVIEW",[bar(5000),bar(5300,12)],false),preview:true});
assert.equal(styles.length,count);
api.apply(frame("D",[bar(6000),bar(6300)],false));
assert.equal(styles.at(-2),"dark");
assert.equal(styles.at(-1).candle.tooltip,undefined);
assert.equal(reports.filter(r=>r.kind==="error").length,0);
console.log("KLineChart transport: tail update, queued history, real timestamp gaps and stale scope rejection passed");
