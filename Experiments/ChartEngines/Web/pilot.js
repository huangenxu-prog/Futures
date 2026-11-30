"use strict";
const Pilot = (() => {
  const symbols=["DCE.m2701","CZCE.SR701","SHFE.ag2702","SHFE.rb2701"];
  // 5-minute synthetic bars, with intentional midday and overnight gaps.
  // No fabricated live-market evidence: these are deterministic test vectors.
  function fixture(n=1200, contract=0) {
    const rows=[], base=Date.UTC(2026,9,12,1)/1000;
    for(let i=0;i<n;i++){
      const day=Math.floor(i/48), slot=i%48;
      const time=base+day*86400+slot*300+(slot>=30?7200:0);
      const open=3000+contract*1000+Math.sin(i/19)*45+i/30;
      const close=open+Math.sin(i/3)*8;
      rows.push({time,open,high:Math.max(open,close)+3,low:Math.min(open,close)-3,close,volume:500+i%73});
    }
    return rows;
  }
  const frame=()=>new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve)));
  const quantile=(xs,q)=>[...xs].sort((a,b)=>a-b)[Math.ceil(xs.length*q)-1];
  function report(data) {
    if(window.webkit?.messageHandlers?.report) window.webkit.messageHandlers.report.postMessage(data);
    window.pilotResult=data;
  }
  function assert(ok,msg){if(!ok)throw new Error(msg);}
  function update(bar,i){const close=bar.open+((i%9)-4);return {...bar,close,high:Math.max(bar.high,close),low:Math.min(bar.low,close),volume:bar.volume+i+1};}
  async function run(engine,adapter){
    let idx=0, rows=fixture(), timer=null;
    const set=async i=>{idx=i;rows=fixture(1200,i);document.getElementById("symbol").textContent=symbols[i];await adapter.set(rows,symbols[i]);};
    document.getElementById("switch").onclick=()=>{if(timer){clearInterval(timer);timer=null;}void set((idx+1)%4);};
    document.getElementById("reset").onclick=()=>adapter.latest();
    document.getElementById("live").onclick=()=>{if(timer){clearInterval(timer);timer=null;return;}let i=0;timer=setInterval(()=>{const b=update(rows[rows.length-1],i++);adapter.update(b);},150);};
    try {
      await frame();let start=performance.now();await set(0);await frame();const first=performance.now()-start;
      assert(rows[1182].time-rows[1181].time===7500 && rows[1183].time-rows[1182].time===300,"fixture gap missing");
      const gaps=adapter.gaps(rows);
      assert(gaps.length===2&&gaps.every(x=>Number.isFinite(x)&&x>0),"invalid gap geometry");
      assert(Math.abs(gaps[0]-gaps[1])<=Math.max(1,gaps[0]*.1),"non-uniform session spacing");
      const switches=[],updates=[];
      for(let i=0;i<20;i++){start=performance.now();await set(i%4);await frame();switches.push(performance.now()-start);assert(adapter.verify(rows[rows.length-1],1200),"wrong contract or row count");}
      const tail=rows[rows.length-1];
      for(let i=0;i<100;i++){const b=update(tail,i);start=performance.now();adapter.update(b);await frame();updates.push(performance.now()-start);assert(adapter.verify(b,1200),"tail mismatch");}
      const next={...tail,time:tail.time+86400,volume:1200};adapter.update(next);await frame();
      assert(adapter.verify(next,1201),"append mismatch");
      await set(0);adapter.latest();await frame();
      report({ok:true,engine,first_ms:first,rows:1200,adjacent_px:gaps[0],session_gap_px:gaps[1],switches:20,switch_p50_ms:quantile(switches,.5),switch_p95_ms:quantile(switches,.95),updates:100,update_p50_ms:quantile(updates,.5),update_p95_ms:quantile(updates,.95),append_verified:true,measurement:"JS API call through two animation frame callbacks; not input latency or GPU completion"});
    } catch(e){report({ok:false,engine,error:String(e)});}
  }
  return {run,report};
})();
window.addEventListener("error",e=>Pilot.report({ok:false,error:e.message}));
