/* Standalone offline device integration. Official chart owns gestures,
   history, crosshair and interactive overlays. No production or trade logic. */
(() => {
  const report = payload => window.webkit?.messageHandlers?.candidate?.postMessage(payload);
  const error = e => report({kind:'error',message:String(e?.message??e)});
  window.addEventListener('error',e=>error(e.message));
  window.addEventListener('unhandledrejection',e=>error(e.reason));
  try {
    const rows = Array.from({length:400},(_,i)=>{
      const open=3200+Math.sin(i/18)*70+i*.1,close=open+Math.sin(i/3)*8;
      return {time:1700000000+i*900,open,high:Math.max(open,close)+3,low:Math.min(open,close)-3,close,volume:100+i};
    });
    const el=document.getElementById('chart');
    const preview=startKLineChartPreview({element:el,symbol:'OFFLINE',period:{type:'minute',span:15},
      source:window.BRT_SOURCE,flameSource:window.FLAME_SOURCE,
      symbolInfo:{mintick:.1,timezone:'Asia/Shanghai',type:'futures',currency:'CNY'},
      async loadHistory({type,before}){
        return {bars:type==='init'?rows.slice(200):type==='forward'?rows.filter(b=>b.time<before):[],
          more:type==='init'?{forward:true,backward:false}:false};
      },subscribe(){return ()=>{};}});
    const chart=preview.chart;
    chart.setStyles('dark');
    chart.setStyles({candle:{type:'candle_up_stroke',bar:{upColor:'#ef5350',downColor:'#26a69a',noChangeColor:'#ffffff'}}});
    new ResizeObserver(()=>chart.resize()).observe(el);
    chart.subscribeAction('onCrosshairChange',state=>{
      const b=state?.kLineData;
      report({kind:'crosshair',time:Number.isFinite(b?.timestamp)?b.timestamp/1000:null,close:b?.close??null});
    });
    const tools=klinecharts.getSupportedOverlays();
    const group='device-preview';
    let pending=null,selected=null;
    const cancel=()=>{if(pending){chart.removeOverlay({id:pending});pending=null;}};
    window.candidateCommand=(action,name)=>{
      switch(action){
        case 'draw':
          if(!tools.includes(name))throw Error('Unknown native overlay '+name);
          cancel();
          pending=chart.createOverlay({name,paneId:'candle_pane',groupId:group,
            onDrawEnd:({overlay})=>{pending=null;selected=overlay.id;},
            onSelected:({overlay})=>{selected=overlay.id;},
            onDeselected:({overlay})=>{if(selected===overlay.id)selected=null;},
            onRemoved:({overlay})=>{if(selected===overlay.id)selected=null;if(pending===overlay.id)pending=null;}});
          return pending!==null;
        case 'cancel':cancel();return true;
        case 'delete':if(selected)chart.removeOverlay({id:selected});return true;
        case 'clear':chart.removeOverlay({groupId:group});pending=null;selected=null;return true;
        case 'latest':chart.scrollToRealTime();return true;
        default:throw Error('Unknown preview command '+action);
      }
    };
    report({kind:'ready',tools});
  }catch(e){error(e);throw e;}
})();
