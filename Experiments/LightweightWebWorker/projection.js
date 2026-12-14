// Presentation-only projection: all values/colors are Pine output.
// This is an intentionally scoped first pass, not a generic Pine renderer.
(function(root){
  const finite=v=>typeof v==='number'&&Number.isFinite(v);
  const color=v=>typeof v==='string'?v:undefined;
  function project(frame,bars){
    const times=new Map(bars.map(b=>[b.openTime,b.openTime/1000]));
    const series=[],paints=[],unsupported=new Set();
    const styles=new Set(['style_line','style_linebr','style_stepline','style_steplinebr','style_histogram','style_columns']);
    const opt=(p,k)=>p?.options?.[k];
    for(const e of frame.entries){
      const p=e.payload,options=p.options||{},style=options.style||'style_line';
      if(e.id.startsWith('__')&&e.id.endsWith('__')){
        const objects=p.data?.at(-1)?.value;
        if(Array.isArray(objects)&&objects.some(o=>o?._deleted!==true))unsupported.add(e.id);
        continue;
      }
      if(typeof options.display==='string'&&options.display!=='all'&&!options.display.includes('pane'))continue;
      const points=p.data||[];
      if(points.some(x=>(opt(x,'offset')??options.offset??0)!==0)){unsupported.add('offset:'+e.id);continue;}
      if(styles.has(style)){
        const byTime=new Map();
        for(const x of points){
          const time=times.get(x.time);
          if(time===undefined){unsupported.add('timestamp:'+e.id);continue;}
          if(finite(x.value)){
            const point={time,value:x.value};
            const c=color(opt(x,'color')??options.color);
            if(c)point.color=c;
            byTime.set(time,point);
          }else if(style!=='style_line')byTime.set(time,{time});
        }
        const data=[...byTime.values()].sort((a,b)=>a.time-b.time);
        series.push({id:e.id,style,title:p.title||e.id,color:color(options.color),width:finite(options.linewidth)?options.linewidth:1,
          base:finite(options.histbase)?options.histbase:0,lineStyle:options.linestyle,data});
      }else if(style==='barcolor'||style==='candle'){
        for(const x of points){
          const time=times.get(x.time);
          if(time===undefined)continue;
          if(style==='barcolor'){
            const c=color(x.value)??((x.value===true||(finite(x.value)&&x.value!==0))?color(opt(x,'color')):undefined);
            if(c)paints.push({time,color:c,borderColor:c,wickColor:c});
          }else if(Array.isArray(x.value)&&x.value.length===4&&x.value.every(finite)){
            // The browser must compare these values to the authoritative
            // candle before applying color. Never substitute formula OHLC.
            const [open,high,low,close]=x.value;
            paints.push({time,open,high,low,close,color:color(opt(x,'color')??options.color),
              borderColor:color(opt(x,'bordercolor')??options.bordercolor),wickColor:color(opt(x,'wickcolor')??options.wickcolor)});
          }
        }
      }else {
        // Preserve an explicit support boundary; do not convert arbitrary
        // shapes or gradients into unrelated trading signals.
        unsupported.add(style+':'+e.id);
      }
    }
    // Structured clone preserves own undefined fields, unlike the previous
    // JSON boundary. Canonicalize only absent optional presentation keys.
    // No numeric normalization, tolerance, rounding or data-point omission.
    const present=o=>Object.fromEntries(Object.entries(o).filter(([,v])=>v!==undefined));
    return present({series:series.map(present),paints:paints.map(present),unsupported:[...unsupported].sort(),title:frame.metadata?.title,overlay:frame.metadata?.overlay===true});
  }
  root.QihuiProject=project;
})(globalThis);
