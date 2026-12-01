const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
let builds=0,received=[],messages=[],chart;
class FakeChart {
  constructor(_,options){builds++;this.options=options;this.handles=[];this.data={registerProvider:(_,p)=>{this.provider=p}};this.renderer={set:(k,v)=>{if(k==='scalePriceOnly')this.scale=v}};this.drawings={getTool:()=>null};chart=this}
  registerEngine(){}
  onCrosshairMove(){}
  on(){}
  async ready(){
    const ticker=this.options.symbol.slice(3);
    this.rows=await this.provider.getBars(ticker,this.options.timeframe,{limit:1200});
    this.unsubscribe=this.provider.subscribe(ticker,this.options.timeframe,b=>received.push(b));
  }
  addIndicator(source,opts){
    const h={id:opts.id,title:opts.title,language:'pine',on(){},remove:()=>{this.handles=this.handles.filter(x=>x!==h)}};
    this.handles.push(h);return h;
  }
  indicators(){return this.handles}
  setTheme(){}
  destroy(){this.unsubscribe?.()}
}
const ctx=vm.createContext({window:{webkit:{messageHandlers:{qihuiVela:{postMessage:m=>messages.push(m)}}},addEventListener(){}},
  document:{body:{style:{}},getElementById:()=>({addEventListener(){}})},Vela:{Vela:FakeChart},VelaPinets:{PineWorkerEngine:class{}},setTimeout,clearTimeout,performance});
vm.runInContext(fs.readFileSync('ChartAssets/Vela/bridge.js','utf8'),ctx);
const bar=(time,close)=>({time,open:3200,high:Math.max(3200,close),low:Math.min(3200,close),close,volume:100});
const wait=()=>new Promise(r=>setImmediate(r));
(async()=>{
 let p={symbol:'CZCE.MA701',timeframe:'15',bars:[bar(1700000000000,3200),bar(1700000900000,3201)],studies:[],tick:1,dark:true,up:'#ff0000',down:'#00ff00',background:'#111111'};
 ctx.window.qihuiUpdate(p);await wait();
 assert.equal(builds,1);assert.equal(chart.rows.length,2);
 p={...p,bars:[p.bars[0],bar(p.bars[1].time,3210)]};
 ctx.window.qihuiUpdate(p);await wait();assert.equal(received.length,1);assert.equal(received[0].close,3210);
 p={...p,bars:[...p.bars,bar(1700001800000,3208)]};
 ctx.window.qihuiUpdate(p);await wait();assert.equal(received.length,2);
 p={...p,studies:[{id:'brt',title:'BRT',source:'//@version=6\nindicator("BRT")\nplot(close)',placement:'attached'}]};
 ctx.window.qihuiUpdate(p);await wait();assert.equal(chart.handles.length,1);assert.equal(chart.scale,true);assert.equal(builds,1);
 p={...p,studies:[]};ctx.window.qihuiUpdate(p);await wait();assert.equal(chart.handles.length,0);assert.equal(chart.scale,false);
 assert.equal(messages.filter(x=>x.type==='error').length,0);
 console.log('Native snapshot provider: tail update, append, study toggle and chart lifetime passed');
})().catch(e=>{console.error(e);process.exitCode=1});
