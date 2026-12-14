/* Presentation-only BRT compatibility pilot. NOT bundled in the app.
 * PineTS 0.14.0 -> IndicatorRenderer 0.29.1 public output contract.
 * No indicator math, Canvas drawing, scheduler, cache, or native chart overrides.
 * Reference: deepentropy/lightweight-charts-indicators@b986fb1655e066daab69bc0b3184f4f192defeb4
 */
window.mapPineBrt = function(plots, bars, {overlay=true}={}) {
  const byTime = new Map(bars.map((b,i)=>[b.time*1000,i]));
  const entries={overlay,plotConfig:[]};
  const result={plots:{},fills:[],markers:[],labels:[],plotCandles:{},tables:[]};
  const finite=Number.isFinite;
  const opt=(p,x,k)=>x?.options?.[k]??p.options?.[k];
  const active=p=>(p?.data?.at(-1)?.value??[]).filter(o=>o&&!o._deleted);
  const time=x=>{const i=byTime.get(x);if(i===undefined)throw Error('Unmapped Pine timestamp '+x);return bars[i].time;};
  const lineStyles=new Set(['line','linebr','stepline','steplinebr','histogram','columns','circles','cross','area','areabr']);
  for(const [id,p] of Object.entries(plots)){
    if(id.startsWith('__'))continue;
    const o=p.options??{},style=String(o.style??'style_line').replace(/^style_/,'');
    if(!lineStyles.has(style))continue;
    const values=new Map((p.data??[]).map(x=>[time(x.time),x]));
    // Explicit NaN slots preserve Pine gaps and keep hidden fill anchors aligned.
    result.plots[id]=bars.map(b=>{
      const x=values.get(b.time);
      return {time:b.time,value:finite(x?.value)?x.value:NaN,color:opt(p,x,'color')};
    });
    const display=String(o.display??'all').replace(/^display[._]/,'');
    entries.plotConfig.push({id,title:p.title??id,style,color:o.color,lineWidth:o.linewidth,
      display:display==='none'||display==='data_window'||display==='status_line'?display:'all'});
  }
  for(const [id,p] of Object.entries(plots)){
    if(id.startsWith('__'))continue;
    const o=p.options??{},style=String(o.style??'style_line').replace(/^style_/,'');
    if(lineStyles.has(style))continue;
    if(style==='fill'){
      const plot1=p.plot1??o.plot1,plot2=p.plot2??o.plot2;
      if(!result.plots[plot1]||!result.plots[plot2])throw Error('Unmapped fill anchors '+id);
      const points=new Map((p.data??[]).map(x=>[time(x.time),x]));
      const f={plot1,plot2,options:{color:o.color}};
      if(o.gradient===true){
        f.gradient={topValue:[],bottomValue:[],topColor:[],bottomColor:[]};
        for(const b of bars){
          const x=points.get(b.time);
          for(const [to,from] of [['topValue','top_value'],['bottomValue','bottom_value'],['topColor','top_color'],['bottomColor','bottom_color']])
            f.gradient[to].push(x?opt(p,x,from)??null:null);
        }
      }else f.colors=bars.map(b=>points.has(b.time)?opt(p,points.get(b.time),'color')??null:null);
      result.fills.push(f);
    }else if(style==='shape'||style==='char'){
      for(const x of p.data??[]){
        if(!finite(x.value))continue;
        const location=String(opt(p,x,'location')??'').toLowerCase().replace(/^location[._]/,'');
        const shape=String(opt(p,x,'shape')??'').toLowerCase().replace(/^shape[._]/,'');
        const character=opt(p,x,'char');
        const shapeMap={xcross:'xcross',labelup:'labelUp',labeldown:'labelDown',label_up:'labelUp',label_down:'labelDown'};
        const mappedShape=style==='char'?'circle':shapeMap[shape];
        if(location!=='absolute'||!mappedShape||(style==='char'&&typeof character!=='string'))
          throw Error('Pilot does not support marker '+id+': '+location+'/'+shape+'/'+style);
        result.markers.push({time:time(x.time),price:x.value,
          position:mappedShape==='labelUp'?'atPriceBottom':mappedShape==='labelDown'?'atPriceTop':'atPriceMiddle',
          shape:mappedShape,color:opt(p,x,'color'),size:opt(p,x,'size'),
          ...(style==='char'?{char:character}:{text:opt(p,x,'text'),textColor:opt(p,x,'textcolor')})});
      }
    }else if(style==='candle'){
      result.plotCandles[id]=(p.data??[]).map(x=>{
        const values=Array.isArray(x.value)&&x.value.length===4?x.value:[NaN,NaN,NaN,NaN];
        const [open,high,low,close]=values;
        return {time:time(x.time),open,high,low,close,color:opt(p,x,'color'),
          wickColor:opt(p,x,'wickcolor'),borderColor:opt(p,x,'bordercolor')};
      });
    }else throw Error('Unmapped BRT output '+id+': '+style);
  }
  for(const o of active(plots.__labels__)){
    const xloc=String(o.xloc??'bi');
    const t=xloc==='bt'||xloc.includes('time')?time(o.x):bars[o.x]?.time;
    if(t===undefined||!finite(o.y))throw Error('Unmapped BRT label '+o.x);
    result.labels.push({time:t,price:o.y,xloc:'bar_time',yloc:'price',text:o.text,
      style:String(o.style).replace(/^label\.style_/,'').replace(/^style_/,''),color:o.color,textColor:o.textcolor,size:o.size});
  }
  for(const o of active(plots.__tables__)){
    if(!Array.isArray(o.cells)||!o.cells.some(row=>row?.some(c=>c)))continue;
    const cells=o.cells.flatMap((row,r)=>row.flatMap((c,column)=>c?[{row:r,column,text:String(c.text??''),
      bgColor:c.bgcolor,textColor:c.text_color,textSize:c.text_size,textHAlign:c.text_halign,textVAlign:c.text_valign}]:[]));
    result.tables.push({position:o.position,rows:o.cells.length,columns:Math.max(...o.cells.map(r=>r.length)),
      cells,bgColor:o.bgcolor,frameColor:o.frame_color,frameWidth:o.frame_width,borderColor:o.border_color,borderWidth:o.border_width});
  }
  return {entry:entries,result};
};
