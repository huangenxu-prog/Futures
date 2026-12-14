// Test-only independent cold replay. Same JS engine, no session, caching,
// market adapter or renderer. Identical numerical precision is required.
importScripts('./PineRuntime/offline-runtime.js','./PineRuntime/pinets.js','./vela-objects.js','./projection.js');
self.onmessage=async({data:{market:m,study}})=>{
  try{
    const ind=new PineTSLib.Indicator(study.source);
    if(study.inputJSON)for(const [k,v] of Object.entries(JSON.parse(study.inputJSON)))ind.input[k]=v;
    const engine=new PineTSLib.PineTS({async getMarketData(){return m.bars;},async getSymbolInfo(){return {...m.symbolInfo,tickerid:m.symbol};}},m.symbol,m.timeframe,m.bars.length);
    engine.setExecutionTimeout(5000);engine.setMaxLoops(500000);
    const result=await engine.run(ind,undefined,undefined,{sourceMode:'nativePine'});
    const model=QihuiProject({entries:Object.entries(result.plots).map(([id,payload])=>({id,payload})),metadata:{title:result.indicator.title,overlay:result.indicator.overlay===true}},m.bars);
    postMessage({kind:'ok',model});
  }catch(e){postMessage({kind:'error',error:String(e)});}
};
