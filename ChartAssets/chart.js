"use strict";
(() => {
  const report = data => window.webkit?.messageHandlers?.chartCandidate?.postMessage(data);
  const error = e => report({kind:"error",ok:false,error:String(e)});
  window.addEventListener("error", e => error(e.message));
  try {
    const el = document.getElementById("chart");
    const chart = window.klinecharts.init(el);
    if (!chart) throw Error("KLineChart init failed");
    let rows=[], live=null, current=null, palette=null, frames=0, tailUpdates=0;
    let moreHistory=false, history=null, queuedFrame=null, historySeq=0, scope=null;
    const tools=QihuiNativeTools.attach(chart,window.klinecharts,report);
    const indicators=QihuiIndicatorBridge.attach(chart,window.klinecharts);
    const cv = b => ({timestamp:b.time*1000,open:b.open,high:b.high,low:b.low,close:b.close,volume:b.volume});
    const same = (a,b) => a && b && a.timestamp===b.timestamp && a.open===b.open && a.high===b.high && a.low===b.low && a.close===b.close && a.volume===b.volume;
    function period(value) {
      if (value >= 2592000) return {type:"month",span:Math.max(1,Math.round(value/2592000))};
      if (value >= 604800) return {type:"week",span:Math.round(value/604800)};
      if (value >= 86400) return {type:"day",span:Math.round(value/86400)};
      if (value >= 3600 && value%3600===0) return {type:"hour",span:value/3600};
      return value%60===0 ? {type:"minute",span:value/60} : {type:"second",span:value};
    }
    chart.setLocale("zh-CN");
    chart.setTimezone("Asia/Shanghai");
    chart.setBarSpace(7);
    chart.setOffsetRightDistance(5);
    chart.setDataLoader({
      getBars: ({type,timestamp,callback}) => {
        if(type==="init"){callback(rows,{forward:moreHistory,backward:false});return;}
        if(type!=="forward"||!moreHistory||!scope||!Number.isFinite(timestamp)){callback([],false);return;}
        const id=String(++historySeq);
        history={id,callback,before:timestamp};
        report({kind:"history",scope,id,before:timestamp/1000});
      },
      subscribeBar: ({callback}) => { live=callback; },
      unsubscribeBar: () => { live=null; }
    });
    chart.subscribeAction("onCrosshairChange", state => {
      const t=state?.kLineData?.timestamp;
      report({kind:"crosshair",time:Number.isFinite(t)?t/1000:null});
    });
    new ResizeObserver(()=>chart.resize()).observe(el);
    function style(p, preview) {
      const styleKey=JSON.stringify({palette:p,preview:!!preview});
      if (styleKey===palette) return;
      palette=styleKey;
      document.body.style.backgroundColor=p.background;
      document.body.className=p.dark?"dark":"light";
      chart.setStyles(p.dark?"dark":"light");
      chart.setStyles({candle:{
        type:p.hollow?"candle_up_stroke":"candle_solid",
        bar:{compareRule:"current_open",upColor:p.up,downColor:p.down,noChangeColor:p.doji,
          upBorderColor:p.up,downBorderColor:p.down,noChangeBorderColor:p.doji,
          upWickColor:p.up,downWickColor:p.down,noChangeWickColor:p.doji}
      }});
      // Settings preview only: remove overlapping quote/indicator legends and
      // price markers. Full charts retain the upstream theme defaults.
      if(preview) chart.setStyles({
        candle:{tooltip:{showRule:"none"},priceMark:{show:false,high:{show:false},low:{show:false},last:{show:false,line:{show:false},text:{show:false}}}},
        indicator:{tooltip:{showRule:"none"},lastValueMark:{show:false,text:{show:false}}},
        crosshair:{show:false}
      });
    }
    window.QihuiChart = {
      finishHistory(id,page){
        if(!history||history.id!==id)return false;
        const request=history;history=null;
        const older=page.bars.filter(b=>b.time*1000<request.before).map(cv);
        moreHistory=!!page.more&&older.length>0;
        rows=older.concat(rows);
        request.callback(older,{forward:moreHistory,backward:false});
        const queued=queuedFrame;queuedFrame=null;
        if(queued){
          const first=queued.bars[0]?.time;
          // A live frame captured before the page arrived may lack the prefix.
          if(first!=null && older.length && first*1000>older[0].timestamp){
            const prefix=page.bars.filter(b=>b.time<first);
            queued.bars=prefix.concat(queued.bars);
          }
          queued.hasMoreHistory=moreHistory;
          this.apply(queued);
        }
        return true;
      },
      apply(frame) {
      try {
        const next=frame.bars.map(cv);
        if(next.some((b,i)=>!Number.isSafeInteger(b.timestamp)||!Number.isFinite(b.close)||(i>0&&next[i-1].timestamp>=b.timestamp))) throw Error("invalid exchange timestamps");
        style(frame.palette,frame.preview);
        const key=frame.symbol+"/"+frame.period+"/"+frame.precision;
        if(history&&current===key){queuedFrame=frame;return true;}
        if(history){history=null;queuedFrame=null;}
        const previouslyMore=moreHistory;
        moreHistory=!!frame.hasMoreHistory;
        scope=frame.symbol+"/"+frame.period;
        let mode="none";
        if(current!==key){
          const old=current;
          current=key;rows=next;
          if(!old || old.split("/")[1]!==String(frame.period)) chart.setPeriod(period(frame.period));
          chart.setSymbol({ticker:frame.symbol,pricePrecision:frame.precision,volumePrecision:0});
          chart.scrollToRealTime();
          tools.changeScope(scope,frame.nativePreferences);
          mode="initial";
        } else if(previouslyMore===moreHistory && next.length && rows.length && live &&
                  ((next.length===rows.length && next.slice(0,-1).every((b,i)=>same(b,rows[i])) && next.at(-1).timestamp===rows.at(-1).timestamp) ||
                   (next.length===rows.length+1 && rows.every((b,i)=>same(b,next[i]))))) {
          if(!same(next.at(-1),rows.at(-1))){live(next.at(-1));mode="tail";}
          rows=next;
        } else if(previouslyMore!==moreHistory || next.length!==rows.length || next.some((b,i)=>!same(b,rows[i]))) {
          const range=chart.getVisibleRange(), anchor=rows[Math.max(0,Math.min(rows.length-1,Math.floor(range.to)-1))]?.timestamp;
          const atEdge=!rows.length || range.to>=rows.length;
          rows=next;chart.resetData();
          if(atEdge) chart.scrollToRealTime(); else if(anchor) chart.scrollToTimestamp(anchor);
          mode="snapshot";
        }
        document.getElementById("native-tools").hidden=!!frame.preview;
        tools.syncSettings(frame.nativeIndicators??[]);
        const indicatorCount=indicators.sync(frame.indicators??[]);
        const nativeProbe=frame.symbol==="REPLAY"?tools.probe(next):null;
        if(mode==="tail")tailUpdates++;
        const actual=chart.getDataList(), last=next.at(-1);
        if(actual.length!==next.length || (last && !same(actual.at(-1),last))) throw Error("chart data mismatch");
        report({kind:"applied",ok:true,symbol:frame.symbol,period:frame.period,rows:next.length,
          time:last?last.timestamp/1000:null,volume:last?.volume??null,close:last?.close??null,mode,frames:++frames,tailUpdates,indicatorCount,nativeProbe});
        return true;
      } catch(e){error(e);throw e;}
    }};
    report({kind:"ready"});
  } catch(e){error(e);}
})();
