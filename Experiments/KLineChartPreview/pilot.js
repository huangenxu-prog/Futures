/* Independent preview only. KLineChart v10 official loader owns chart data.
   PineTS executes the unmodified formula; this adapter maps plot samples only. */
window.startKLineChartPreview = function({element, symbol, period, loadHistory, subscribe, source, flameSource, symbolInfo}) {
  let release;
  const chart = klinecharts.init(element, {
    locale: 'zh-CN', timezone: 'Asia/Shanghai',
    styles: {candle:{type:'candle_up_stroke',bar:{upColor:'#ef5350',downColor:'#26a69a',noChangeColor:'#b0b0b0'}}}
  });
  const mapBar = ({time,open,high,low,close,volume}) =>
    ({timestamp:time*1000,open,high,low,close,volume});
  chart.setDataLoader({
    async getBars({type,timestamp,callback}) {
      const page = await loadHistory({type,before:timestamp == null ? null : timestamp/1000});
      callback(page.bars.map(mapBar),page.more);
    },
    subscribeBar({callback}) { release=subscribe(bar=>callback(mapBar(bar))); },
    unsubscribeBar() { release?.(); release=undefined; }
  });
  // Only visual output mapping. No BRT math, no updateTail or new scheduler.
  const names=['Center Line','Trail Outer','Band Center','Bearish Upper Band','Bullish Lower Band','Entry Price','TP1 Level','TP2 Level','TP3 Level','TP4 Level','TP5 Level'];
  let outputs;
  let visualCounts={lines:0,gradients:0,labels:0,markers:0};
  let flameVisualCounts={gradients:0,labels:0,markers:0,fillsByName:{},glyphs:{},labelsByText:{}};
  const finite=Number.isFinite;
  const fillNames=['Center Gradient','Trail Gradient','Bearish Outer Gradient','Bullish Outer Gradient'];
  const markerNames=['TP1','TP2','TP3','TP4','TP5'];
  function draw({ctx,chart,indicator,bounding,xAxis,yAxis},flame=false) {
    const result=indicator.result;
    const range=chart.getVisibleRange();
    const from=Math.max(0,Math.floor(range.from)-1),to=Math.min(result.length,Math.ceil(range.to)+1);
    const x=i=>xAxis.convertToPixel(i), y=v=>yAxis.convertToPixel(v);
    const counts={lines:0,gradients:0,labels:0,markers:0,fillsByName:{},glyphs:{},labelsByText:{}};
    ctx.save();ctx.beginPath();ctx.rect(0,0,bounding.width,bounding.height);ctx.clip();
    // Filled strips use PineTS-provided anchors, colors and gradient extents.
    // Native axes perform all coordinate conversion. No synthesized trend values.
    for(let i=from+1;i<to;i++){
      for(const name of flame?['Fire','Ice']:fillNames){
        const a=result[i-1]?.fills?.[name],b=result[i]?.fills?.[name];
        if(!a||!b)continue;
        const x0=x(i-1),x1=x(i),at=y(a.top),ab=y(a.bottom),bt=y(b.top),bb=y(b.bottom);
        if(![x0,x1,at,ab,bt,bb].every(finite))continue;
        const gy0=(at+bt)/2,gy1=(ab+bb)/2;
        if(gy0===gy1)continue;
        const gradient=ctx.createLinearGradient(0,gy0,0,gy1);
        gradient.addColorStop(0,b.topColor);gradient.addColorStop(1,b.bottomColor);
        ctx.fillStyle=gradient;ctx.beginPath();ctx.moveTo(x0,at);ctx.lineTo(x1,bt);ctx.lineTo(x1,bb);ctx.lineTo(x0,ab);ctx.closePath();ctx.fill();
        counts.gradients++;
        counts.fillsByName[name]=(counts.fillsByName[name]??0)+1;
      }
      for(let n=0;n<(flame?0:names.length);n++){
        const a=result[i-1]?.['p'+n],b=result[i]?.['p'+n];
        if(finite(a)&&finite(b))counts.lines++;
      }
    }
    for(let i=from;i<to;i++){
      for(const label of result[i]?.labels??[]){
        const px=x(i),py=y(label.y);
        if(![px,py].every(finite))continue;
        const up=label.style.includes('up'),direction=up?1:-1;
        ctx.font='12px sans-serif';ctx.textAlign='center';ctx.textBaseline='middle';
        const w=ctx.measureText(label.text).width+10, h=18, top=up?py+5:py-5-h;
        ctx.fillStyle=label.color;ctx.fillRect(px-w/2,top,w,h);
        ctx.beginPath();ctx.moveTo(px,py);ctx.lineTo(px-4,py+direction*5);ctx.lineTo(px+4,py+direction*5);ctx.closePath();ctx.fill();
        ctx.fillStyle=label.textcolor;ctx.fillText(label.text,px,top+h/2);counts.labels++;
        counts.labelsByText[label.text]=(counts.labelsByText[label.text]??0)+1;
      }
      for(const marker of result[i]?.markers??[]){
        const px=x(i),py=y(marker.value);
        if(![px,py].every(finite))continue;
        if(flame){
          ctx.font='10px sans-serif';ctx.textAlign='center';ctx.textBaseline='middle';
          ctx.fillStyle=marker.color;ctx.fillText(marker.char,px,py);counts.markers++;
          counts.glyphs[marker.char]=(counts.glyphs[marker.char]??0)+1;
        }else{
          ctx.strokeStyle=marker.color;ctx.lineWidth=1.5;ctx.beginPath();ctx.moveTo(px-3,py-3);ctx.lineTo(px+3,py+3);ctx.moveTo(px+3,py-3);ctx.lineTo(px-3,py+3);ctx.stroke();counts.markers++;
        }
      }
    }
    ctx.restore();if(flame)flameVisualCounts=counts;else visualCounts=counts;
    // KLineChart renders the native line figures and manages their range.
    return false;
  }
  klinecharts.registerIndicator({
    name:'QIHUI_BRT_PREVIEW',shortName:'BRT',series:'price',
    figures:names.map((name,i)=>({key:'p'+i,title:name+' ',type:'line',
      styles:({data})=>data.current?.lineStyles?.['p'+i]??{}})),
    draw,
    async calc(data) {
      const bars=data.map(b=>({openTime:b.timestamp,closeTime:b.timestamp+period.span*60000,
        open:b.open,high:b.high,low:b.low,close:b.close,volume:b.volume}));
      const provider={async getMarketData(){return bars;},async getSymbolInfo(){return {...symbolInfo,tickerid:symbol};}};
      const pine=new PineTSLib.PineTS(provider,symbol,String(period.span),bars.length);
      const ctx=await pine.run(new PineTSLib.Indicator(source),undefined,undefined,{sourceMode:'nativePine'});
      outputs=ctx.plots;
      // v10.1.1 IndicatorView reads result[dataIndex]. Use the exact
      // timestamp to align Pine output with the native chart's ordered slots.
      const result=data.map(()=>({lineStyles:{},fills:{},labels:[],markers:[]}));
      const indices=new Map(data.map((b,i)=>[b.timestamp,i]));
      const rowAt=time=>result[indices.get(time)];
      names.forEach((name,i)=>{
        const plot=outputs[name];
        for(const point of plot?.data??[]){
          const row=rowAt(point.time);
          if(!row||!finite(point.value))continue;
          row['p'+i]=point.value;
          row.lineStyles['p'+i]={color:point.options?.color??plot.options?.color??'#888888',size:plot.options?.linewidth??1};
        }
      });
      for(const name of fillNames){
        const plot=outputs[name];
        for(const point of plot?.data??[]){
          const row=rowAt(point.time),o=point.options;
          if(!row||!o||!finite(o.top_value)||!finite(o.bottom_value)||typeof o.top_color!=='string'||typeof o.bottom_color!=='string')continue;
          row.fills[name]={top:o.top_value,bottom:o.bottom_value,topColor:o.top_color,bottomColor:o.bottom_color};
        }
      }
      for(const label of outputs.__labels__?.data?.at(-1)?.value??[]){
        if(label._deleted||!finite(label.x)||!finite(label.y)||typeof label.text!=='string')continue;
        const xloc=String(label.xloc??'bar_index');
        const i=xloc==='bt'||xloc.includes('time')?indices.get(label.x):label.x;
        const style=String(label.style??'');
        if(!result[i]||!style.includes('label_'))continue;
        result[i].labels.push({y:label.y,text:label.text,style,color:label.color,textcolor:label.textcolor});
      }
      for(const name of markerNames){
        const plot=outputs[name];
        for(const point of plot?.data??[]){
          const row=rowAt(point.time);
          if(!row||!finite(point.value))continue;
          row.markers.push({value:point.value,color:point.options?.color??plot.options?.color??'#ffffff'});
        }
      }
      return result;
    }
  });
  // User Pine flow flame: native indicator figures for the scalar portion.
  // Hidden fill anchors and data-window values remain in the result, not on
  // the price axis. Reuse the existing official draw callback for Pine fills/markers.
  const flameNames=['MACD','DIF','DEA','ZERO','Texture','Glow1','Glow2','F','I','RSI','CCI'];
  let flameOutputs;
  if(flameSource)klinecharts.registerIndicator({
    name:'QIHUI_FLOW_FLAME_PREVIEW',shortName:'MACD 流焰',series:'normal',
    draw:params=>draw(params,true),
    figures:['ZERO','Texture','Glow1','Glow2','MACD','DIF','DEA'].map(name=>({
      key:name,title:name+' ',type:name==='Texture'?'bar':'line',
      ...(name==='Texture'?{baseValue:0}:{}),
      styles:({data})=>data.current?.plotStyles?.[name]??{}
    })),
    async calc(data){
      const bars=data.map(b=>({openTime:b.timestamp,closeTime:b.timestamp+period.span*60000,
        open:b.open,high:b.high,low:b.low,close:b.close,volume:b.volume}));
      const provider={async getMarketData(){return bars;},async getSymbolInfo(){return {...symbolInfo,tickerid:symbol};}};
      const pine=new PineTSLib.PineTS(provider,symbol,String(period.span),bars.length);
      const ctx=await pine.run(new PineTSLib.Indicator(flameSource),undefined,undefined,{sourceMode:'nativePine'});
      flameOutputs=ctx.plots;
      const rows=data.map(()=>({plotStyles:{},fills:{},labels:[],markers:[]}));
      const indices=new Map(data.map((b,i)=>[b.timestamp,i]));
      for(const name of flameNames){
        const plot=flameOutputs[name];
        if(!plot)throw Error('Missing flow flame output '+name);
        for(const point of plot.data??[]){
          const row=rows[indices.get(point.time)];
          if(!row||!finite(point.value))continue;
          row[name]=point.value;
          const color=point.options?.color??plot.options?.color;
          row.plotStyles[name]=name==='Texture'?{color,borderColor:color,style:'fill'}:
            {color,size:point.options?.linewidth??plot.options?.linewidth??1};
        }
      }
      const opt=(plot,point,key)=>point.options?.[key]??plot.options?.[key];
      for(const name of ['Fire','Ice']){
        const plot=flameOutputs[name];
        if(!plot?.data?.length)throw Error('Missing flame fill '+name);
        for(const point of plot.data){
          const row=rows[indices.get(point.time)];
          const top=opt(plot,point,'top_value'),bottom=opt(plot,point,'bottom_value');
          const topColor=opt(plot,point,'top_color'),bottomColor=opt(plot,point,'bottom_color');
          if(!row||!finite(top)||!finite(bottom)||typeof topColor!=='string'||typeof bottomColor!=='string')continue;
          row.fills[name]={top,bottom,topColor,bottomColor};
        }
      }
      for(const name of ['顶背离','底背离','红二波','多头排列','空头排列']){
        const plot=flameOutputs[name];
        if(!plot)throw Error('Missing flame signal '+name);
        for(const point of plot.data??[]){
          const row=rows[indices.get(point.time)];
          if(!row||!finite(point.value))continue;
          const location=String(opt(plot,point,'location')??'').toLowerCase().replace(/^location[._]/,'');
          const color=opt(plot,point,'color');
          if(location!=='absolute'||typeof color!=='string')throw Error('Unsupported flame marker '+name+' '+location);
          if(name==='多头排列'||name==='空头排列'){
            const char=opt(plot,point,'char');
            if(typeof char!=='string'||!char)throw Error('Missing Pine glyph '+name);
            row.markers.push({value:point.value,color,char,name});
          }else{
            const shape=String(opt(plot,point,'shape')??'').toLowerCase().replace(/^shape[._]/,'');
            const text=opt(plot,point,'text'),textcolor=opt(plot,point,'textcolor');
            if(!['labelup','labeldown','label_up','label_down'].includes(shape)||typeof text!=='string'||typeof textcolor!=='string')
              throw Error('Unsupported Pine label '+name+' '+shape);
            row.labels.push({y:point.value,text,style:shape,color,textcolor,name});
          }
        }
      }
      return rows;
    }
  });
  chart.setSymbol({ticker:symbol,pricePrecision:1,volumePrecision:0});
  chart.setPeriod(period);
  chart.createIndicator({name:'MA',paneId:'candle_pane'},true);
  chart.createIndicator('VOL');
  chart.createIndicator({name:'QIHUI_BRT_PREVIEW',paneId:'candle_pane'},true);
  if(flameSource)chart.createIndicator('QIHUI_FLOW_FLAME_PREVIEW');
  return {chart,plots:()=>outputs,flamePlots:()=>flameOutputs,visualCounts:()=>visualCounts,flameVisualCounts:()=>flameVisualCounts,dispose:()=>klinecharts.dispose(element)};
};
