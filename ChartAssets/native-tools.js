"use strict";
// The controls expose the pinned library's registry and delegate every chart
// calculation, drawing, selection and edit operation to its public API.
const QihuiNativeTools = (() => {
  function attach(chart, lib, report) {
    const group="qihui_native", prefix="native_", $=id=>document.getElementById(id);
    const indicatorNames=lib.getSupportedIndicators().filter(n=>n!=="QIHUI_EXTERNAL_VALUES");
    const overlayNames=lib.getSupportedOverlays();
    const titles={fibonacciLine:"黄金分割",horizontalRayLine:"水平射线",horizontalSegment:"水平线段",horizontalStraightLine:"水平线",parallelStraightLine:"平行线",priceChannelLine:"价格通道",priceLine:"价格线",rayLine:"射线",segment:"线段",straightLine:"直线",verticalRayLine:"垂直射线",verticalSegment:"垂直线段",verticalStraightLine:"垂直线",simpleAnnotation:"标注",simpleTag:"标签",brush:"自由画线"};
    let scope=null, selected=null, pending=null, restoring=false, migratedIds=new Set();
    function fill(el,values,title,labels={}) {
      el.replaceChildren(new Option(title,""),...values.map(v=>new Option(labels[v]??v,v)));
    }
    fill($("native-indicator"),indicatorNames,"内置指标");
    fill($("native-overlay"),overlayNames,"画线工具",titles);
    const mainNames=new Set(["MA","EMA","SMA","BOLL","SAR","BBI","AVP"]);
    const ownIndicators=()=>chart.getIndicators().filter(i=>i.id.startsWith(prefix));
    const completed=()=>chart.getOverlays({groupId:group}).filter(o=>o.currentStep===-1);
    function snapshot(){
      return {migratedIds:[...migratedIds],indicators:ownIndicators().map(i=>({name:i.name,overlay:i.paneId==="candle_pane",params:i.calcParams})),
        overlays:completed().map(o=>({id:o.id,name:o.name,points:o.points.map(p=>({timestamp:p.timestamp,value:p.value})),lock:o.lock,visible:o.visible,styles:o.styles??null,extendData:o.extendData??null}))
          .filter(o=>o.points.length&&o.points.every(p=>Number.isFinite(p.timestamp)&&Number.isFinite(p.value)))};
    }
    function save(){if(scope&&!restoring)report({kind:"nativePreferences",scope,preferences:JSON.stringify(snapshot())});}
    function refresh(){
      fill($("native-active"),ownIndicators().map(i=>i.name),"已选指标");
      $("native-remove-drawing").disabled=!selected;
      $("native-lock-drawing").disabled=!selected;
    }
    function addIndicator(name,overlay,params){
      if(!indicatorNames.includes(name))return null;
      const id=prefix+name;
      if(chart.getIndicators({id}).length)return id;
      const options={name,id,paneId:overlay?"candle_pane":prefix+"pane_"+name};
      if(Array.isArray(params)&&params.length)options.calcParams=params;
      return chart.createIndicator(options,true);
    }
    function createDrawing(name,record={}){
      if(!overlayNames.includes(name))return null;
      const options={...record,name,groupId:group,paneId:"candle_pane",
        onDrawEnd:({overlay})=>{pending=null;selected=overlay.id;refresh();save();},
        onPressedMoveEnd:()=>save(),
        onSelected:({overlay})=>{selected=overlay.id;refresh();},
        onDeselected:({overlay})=>{if(selected===overlay.id)selected=null;refresh();},
        onRemoved:({overlay})=>{if(selected===overlay.id)selected=null;if(pending===overlay.id)pending=null;refresh();save();}
      };
      return chart.createOverlay(options);
    }
    function changeScope(next,raw){
      if(next===scope)return;
      restoring=true;
      try{
        chart.removeOverlay({groupId:group});
        for(const i of ownIndicators())chart.removeIndicator({id:i.id});
        scope=next;selected=null;pending=null;
        let saved={};
        try{saved=JSON.parse(raw||"{}");}catch{}
        migratedIds=new Set(saved.migratedIds??[]);
        for(const i of saved.indicators??[])addIndicator(i.name,i.overlay,i.params);
        for(const o of saved.overlays??[])if(o.points?.length)createDrawing(o.name,o);
      }finally{restoring=false;refresh();}
    }
    $("native-indicator").onchange=e=>{
      const n=e.target.value;if(!n)return;
      addIndicator(n,mainNames.has(n));e.target.value="";refresh();save();
    };
    $("native-active").onchange=e=>{
      const i=ownIndicators().find(i=>i.name===e.target.value);
      $("native-params").value=i?i.calcParams.join(","):"";
      $("native-placement").value=i?.paneId==="candle_pane"?"main":"sub";
    };
    $("native-apply").onclick=()=>{
      const n=$("native-active").value,i=ownIndicators().find(i=>i.name===n);if(!i)return;
      const text=$("native-params").value.trim();
      const params=text?text.split(/[,，\s]+/).map(Number):[];
      if(params.length!==i.calcParams.length||params.some(v=>!Number.isFinite(v)||v<=0||v>10000)){
        $("native-status").textContent="参数数量或范围不正确";return;
      }
      $("native-status").textContent="";
      const overlay=$("native-placement").value==="main";
      if(overlay!==(i.paneId==="candle_pane")){
        chart.removeIndicator({id:i.id});addIndicator(n,overlay,params);
      }else chart.overrideIndicator({id:i.id,calcParams:params});
      refresh();save();
    };
    $("native-remove-indicator").onclick=()=>{const n=$("native-active").value;if(n)chart.removeIndicator({id:prefix+n});refresh();save();};
    $("native-overlay").onchange=e=>{
      const name=e.target.value;if(!name)return;
      if(pending)chart.removeOverlay({id:pending});
      pending=createDrawing(name);e.target.value="";
    };
    $("native-cancel").onclick=()=>{if(pending)chart.removeOverlay({id:pending});pending=null;};
    $("native-remove-drawing").onclick=()=>{if(selected)chart.removeOverlay({id:selected});selected=null;refresh();save();};
    $("native-lock-drawing").onclick=()=>{const o=chart.getOverlays({id:selected})[0];if(o){chart.overrideOverlay({id:o.id,lock:!o.lock});save();}};
    let clearArmed=false;
    $("native-clear").onclick=()=>{
      if(!clearArmed){
        clearArmed=true;$("native-clear").textContent="确认清空";
        setTimeout(()=>{clearArmed=false;$("native-clear").textContent="清空画线";},4000);
        return;
      }
      clearArmed=false;$("native-clear").textContent="清空画线";
      chart.removeOverlay({groupId:group});selected=null;pending=null;refresh();save();
    };
    $("native-live").onclick=()=>chart.scrollToRealTime();
    refresh();
    let replayProbe=null;
    function probe(rows){
      if(replayProbe||rows.length<2)return replayProbe;
      const name=indicatorNames.includes("MA")?"MA":indicatorNames[0];
      const line=overlayNames.includes("segment")?"segment":overlayNames[0];
      restoring=true;
      try{
        const id=addIndicator(name,true);
        const a=rows.at(-2),b=rows.at(-1);
        const oid=createDrawing(line,{points:[{timestamp:a.timestamp,value:a.close},{timestamp:b.timestamp,value:b.close}]});
        replayProbe={indicatorCount:indicatorNames.length,overlayCount:overlayNames.length,indicatorCreated:!!id&&chart.getIndicators({id}).length===1,overlayCreated:!!oid&&chart.getOverlays({id:oid}).length===1};
        if(id)chart.removeIndicator({id});if(oid)chart.removeOverlay({id:oid});
      }finally{restoring=false;refresh();}
      return replayProbe;
    }
    function importLegacy(records, rows){
      // Only exact semantic mappings and anchors present in the actual window.
      const map={horizontalLine:["horizontalStraightLine",1],trendLine:["segment",2],
        ray:["rayLine",2],verticalLine:["verticalStraightLine",1]};
      const timestamps=new Set(rows.map(b=>b.timestamp));
      let imported=0, deferred=0, unsupported=0;
      restoring=true;
      try{
        for(const r of records){
          if(migratedIds.has(r.id))continue;
          const target=map[r.kind];
          if(!target||!overlayNames.includes(target[0])||r.points.length!==target[1]){unsupported++;continue;}
          if(!r.points.every(p=>timestamps.has(p.time*1000)&&Number.isFinite(p.value))){deferred++;continue;}
          const line={size:r.width,style:r.dash.length?"dashed":"solid",dashedValue:r.dash};
          if(r.color)line.color=r.color;
          const id=createDrawing(target[0],{id:r.id,points:r.points.map(p=>({timestamp:p.time*1000,value:p.value})),
            lock:r.locked,styles:{line}});
          if(id){migratedIds.add(r.id);imported++;}
        }
      }finally{restoring=false;}
      if(imported){refresh();save();}
      return {imported,deferred,unsupported};
    }
    return {changeScope,probe,indicatorNames,overlayNames,importLegacy};
  }
  return {attach};
})();
