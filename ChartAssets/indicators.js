"use strict";
// Only display already calculated Swift indicator values, aligned by exchange
// timestamps. No indicators are recalculated in JavaScript.
const QihuiIndicatorBridge = (() => {
  function project(data, figures) {
    const byTime=figures.map(f=>new Map(f.points.map(p=>[p.time*1000,p])));
    return data.map(bar=>{
      const row={};
      byTime.forEach((map,i)=>{
        const p=map.get(bar.timestamp);
        if(p&&Number.isFinite(p.value)){row["v"+i]=p.value;if(p.color)row["c"+i]=p.color;}
      });
      return row;
    });
  }
  function attach(chart, library) {
    const name="QIHUI_EXTERNAL_VALUES", active=new Map();
    library.registerIndicator({
      name,
      calc:(data, indicator)=>project(data,indicator.extendData?.figures??[]),
      shouldUpdate:()=>({calc:true,draw:true})
    });
    function sync(indicators) {
      const desired=new Set(indicators.filter(i=>i.figures.length).map(i=>i.id));
      for(const [id] of active) if(!desired.has(id)){chart.removeIndicator({id});active.delete(id);}
      for(const item of indicators){
        if(!desired.has(item.id))continue;
        const serialized=JSON.stringify(item);
        if(active.get(item.id)===serialized)continue;
        const figures=item.figures.map((f,i)=>({
          key:"v"+i,title:f.name?f.name+": ":"",type:f.kind,baseValue:f.baseline,
          styles:({data})=>(f.kind==="bar"||f.kind==="circle")
            ? {color:data?.current?.["c"+i]??f.color,style:"fill",size:f.width}
            : {color:f.color,size:f.width,style:f.dash.length?"dashed":"solid",dashedValue:f.dash,smooth:false}
        }));
        const options={id:item.id,name,shortName:item.name,paneId:item.overlay?"candle_pane":"qihui_"+item.id,
          series:item.overlay?"price":"normal",figures,extendData:{figures:item.figures},
          minValue:item.minimum??null,maxValue:item.maximum??null};
        if(active.has(item.id))chart.overrideIndicator(options);
        else if(!chart.createIndicator(options,true))throw Error("cannot create indicator "+item.name);
        active.set(item.id,serialized);
      }
      return active.size;
    }
    return {sync};
  }
  return {project,attach};
})();
if(typeof module!=="undefined")module.exports=QihuiIndicatorBridge;
