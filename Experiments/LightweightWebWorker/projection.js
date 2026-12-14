// Presentation-only projection: all values/colors are Pine output.
// This is an intentionally scoped first pass, not a generic Pine renderer.
(function(root){
  const finite=v=>typeof v==='number'&&Number.isFinite(v);
  const color=v=>typeof v==='string'?v:undefined;
  function project(frame,bars){
    const times=new Map(bars.map(b=>[b.openTime,b.openTime/1000]));
    const series=[],paints=[],fills=[],markers=[],labels=[],tables=[],unsupported=new Set();
    const index=new Map(bars.map((b,i)=>[b.openTime,i]));
    const entries=new Map(frame.entries.map(e=>[e.id,e.payload]));
    const anchors=new Map();
    function anchor(id){
      if(!anchors.has(id)){
        const p=entries.get(id),rows=p?.data||[],v=rows.find(x=>finite(x.value))?.value;
        anchors.set(id,new Map(p?.options?.style==='hline'&&finite(v)?bars.map(b=>[b.openTime,v]):rows.filter(x=>finite(x.value)).map(x=>[x.time,x.value])));
      }
      return anchors.get(id);
    }
    const styles=new Set(['style_line','style_linebr','style_stepline','style_steplinebr','style_histogram','style_columns','style_circles']);
    const opt=(p,k)=>p?.options?.[k];
    for(const e of frame.entries){
      const p=e.payload,options=p.options||{},style=options.style||'style_line';
      if(e.id.startsWith('__')&&e.id.endsWith('__')){
        const objects=p.data?.at(-1)?.value;
        const live=Array.isArray(objects)?objects.filter(o=>o&&o._deleted!==true):[];
        if(e.id==='__labels__'){
          for(const o of live){
            const xloc=String(o.xloc??'bi').toLowerCase(),yloc=String(o.yloc??'pr').toLowerCase();
            const style=String(o.style??'').replace(/^style_/,'');
            const time=xloc==='bt'||xloc.includes('time')?times.get(o.x):
              xloc==='bi'||xloc.includes('index')?(Number.isInteger(o.x)?bars[o.x]?.openTime/1000:undefined):undefined;
            if(!finite(time)||!finite(o.y)||!['pr','price'].includes(yloc)){unsupported.add('label coordinates');continue;}
            if(!['label_up','label_down'].includes(style)){unsupported.add('label style:'+style);continue;}
            labels.push({time,value:o.y,text:String(o.text??''),style,color:color(o.color)||'transparent',textColor:color(o.textcolor)||'#ffffff',size:o.size??'normal'});
          }
        }else if(e.id==='__tables__'){
          for(const o of live){
            if(!Array.isArray(o.cells)||!o.cells.some(row=>row?.some(c=>c!=null)))continue;
            const position=String(o.position??'top_right');
            if(!/^(top|middle|bottom)_(left|center|right)$/.test(position)){unsupported.add('table layout:'+position);continue;}
            const rows=o.cells.length,columns=Math.max(0,...o.cells.map(r=>r.length));
            const merges=[],seen=new Set();
            for(const m of Array.isArray(o.merges)?o.merges:[]){
              const sc=m.startCol??m.start_column??m.startColumn,sr=m.startRow??m.start_row,ec=m.endCol??m.end_column??m.endColumn,er=m.endRow??m.end_row;
              if(![sc,sr,ec,er].every(Number.isInteger)||Math.min(sc,ec)<0||Math.min(sr,er)<0||Math.max(sc,ec)>=columns||Math.max(sr,er)>=rows){unsupported.add('table merge coordinates');continue;}
              const region={startCol:Math.min(sc,ec),startRow:Math.min(sr,er),endCol:Math.max(sc,ec),endRow:Math.max(sr,er)};
              const key=JSON.stringify(region);if(!seen.has(key)){seen.add(key);merges.push(region);}
            }
            // Preserve Pine's own final cell text/color/alignment, never derive
            // the displayed trade state from candle prices in the UI.
            tables.push({position,background:color(o.bgcolor)||'transparent',frameColor:color(o.frame_color)||'transparent',
              frameWidth:finite(o.frame_width)?o.frame_width:0,borderColor:color(o.border_color)||'transparent',
              borderWidth:finite(o.border_width)?o.border_width:0,
              rows,columns,merges,
              cells:o.cells.map((row,r)=>row.map((c,k)=>c?{text:String(c.text??''),color:color(c.text_color)||'#ffffff',
                background:color(c.bgcolor)||'transparent',align:c.text_halign??'center',size:c.text_size??'normal',
                valign:c.text_valign??'center',fontFamily:c.text_font_family??'default',
                bold:String(c.text_formatting??'').toLowerCase().includes('bold'),italic:String(c.text_formatting??'').toLowerCase().includes('italic'),
                width:finite(c.width)&&c.width>0?c.width:0,height:finite(c.height)&&c.height>0?c.height:0,
                merged:c._merged===true&&!merges.some(m=>m.startRow===r&&m.startCol===k),tooltip:String(c.tooltip??'')}:null))});
          }
        }else if(live.length)unsupported.add(e.id);
        continue;
      }
      if(typeof options.display==='string'&&options.display!=='all'&&!options.display.includes('pane'))continue;
      const points=p.data||[];
      if(points.some(x=>(opt(x,'offset')??options.offset??0)!==0)){unsupported.add('offset:'+e.id);continue;}
      if(style==='hline'){
        const value=points.find(x=>finite(x.value))?.value;
        if(!finite(value)){unsupported.add('hline value:'+e.id);continue;}
        const data=bars.map(b=>({time:b.openTime/1000,value}));
        anchors.set(e.id,new Map(bars.map(b=>[b.openTime,value])));
        series.push({id:e.id,style:'style_line',title:p.title||e.id,color:color(options.color),width:finite(options.linewidth)?options.linewidth:1,base:0,lineStyle:options.linestyle,data});
      }else if(styles.has(style)){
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
        // linebr must also break when the runtime omits the na row entirely.
        const broken=style==='style_linebr'||style==='style_steplinebr';
        const data=broken?bars.map(b=>byTime.get(b.openTime/1000)||{time:b.openTime/1000}):[...byTime.values()].sort((a,b)=>a.time-b.time);
        series.push({id:e.id,style,title:p.title||e.id,color:color(options.color),width:finite(options.linewidth)?options.linewidth:1,
          base:finite(options.histbase)?options.histbase:0,lineStyle:options.linestyle,data});
      }else if(style==='fill'){
        const a=p.plot1??options.plot1,b=p.plot2??options.plot2;
        if(!entries.has(a)||!entries.has(b)){unsupported.add('fill anchors:'+e.id);continue;}
        const first=anchor(a),second=anchor(b),gradient=options.gradient===true;
        const samples=[];
        for(const x of points){
          const time=times.get(x.time),i=index.get(x.time),y1=first.get(x.time),y2=second.get(x.time);
          if(time===undefined||!finite(y1)||!finite(y2))continue;
          const solid=color(opt(x,'color')??options.color);
          const top=gradient?opt(x,'top_value'):Math.max(y1,y2),bottom=gradient?opt(x,'bottom_value'):Math.min(y1,y2);
          const topColor=gradient?color(opt(x,'top_color')):solid,bottomColor=gradient?color(opt(x,'bottom_color')):solid;
          if(!finite(top)||!finite(bottom)||!topColor||!bottomColor)continue;
          samples.push({time,index:i,y1,y2,top,bottom,topColor,bottomColor});
        }
        // Gaps remain gaps. Never invent a price or interpolate across missing bars.
        fills.push({id:e.id,samples:samples.sort((a,b)=>a.index-b.index)});
      }else if(style==='char'){
        // Match the existing native projection: only Pine's own true/nonzero
        // signals produce glyphs. Top/bottom are pane positions, not prices.
        for(const x of points){
          if(!(x.value===true||(finite(x.value)&&x.value!==0)))continue;
          const time=times.get(x.time),text=opt(x,'char')??options.char;
          if(time===undefined||typeof text!=='string'||!text)continue;
          const location=String(opt(x,'location')??options.location??'').toLowerCase();
          if(!['top','bottom'].includes(location)){unsupported.add('char location:'+e.id);continue;}
          markers.push({id:e.id,time,shape:'glyph',text,location,
            color:color(opt(x,'color')??options.color)||'#ffffff',size:opt(x,'size')??options.size??'normal'});
        }
      }else if(style==='shape'){
        for(const x of points){
          if(!finite(x.value))continue;
          const location=String(opt(x,'location')??options.location??'').toLowerCase();
          const shape=String(opt(x,'shape')??options.shape??'').toLowerCase();
          const time=times.get(x.time);
          if(!['absolute','location_absolute','location.absolute'].includes(location)){unsupported.add('shape location:'+e.id);continue;}
          if(time===undefined)continue;
          const c=color(opt(x,'color')??options.color);
          if(!c){unsupported.add('shape color:'+e.id);continue;}
          if(['shape_xcross','xcross','shape_cross','cross'].includes(shape)){
            markers.push({id:e.id,time,value:x.value,shape,color:c});
          }else if(['shape_label_up','shape_label_down','shape_labelup','labelup','shape_labeldown','labeldown'].includes(shape)){
            labels.push({time,value:x.value,text:String(opt(x,'text')??options.text??''),
              style:shape.endsWith('up')?'label_up':'label_down',color:c,
              textColor:color(opt(x,'textcolor')??options.textcolor)||'#ffffff',size:opt(x,'size')??options.size??'normal'});
          }else unsupported.add('shape:'+e.id);
        }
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
    return present({series:series.map(present),paints:paints.map(present),fills,markers:markers.sort((a,b)=>a.time-b.time),labels:labels.sort((a,b)=>a.time-b.time),tables,unsupported:[...unsupported].sort(),title:frame.metadata?.title,overlay:frame.metadata?.overlay===true});
  }
  root.QihuiProject=project;
})(globalThis);
