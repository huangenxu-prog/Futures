// Adapter only. The gesture state machine and animation clock come from the
// pinned Apache-2.0 Vela source. Lightweight remains the sole coordinate/plot owner.
(()=>{
  globalThis.QihuiVelaInput=function(chart,candles,container,barCount,drawings){
    const {InputController,Animator,easeToward}=QihuiVelaInteraction;
    const scale=chart.timeScale();
    const surface=document.createElement('div');
    surface.id='vela-input-surface';
    Object.assign(surface.style,{position:'absolute',inset:'0',zIndex:'10',background:'transparent'});
    container.appendChild(surface);
    // Opt-in experiment: no competing Lightweight input recognizers.
    chart.applyOptions({handleScroll:false,handleScale:false});
    let velocity=0,zoom=null,anchor=null,requests=0,applied=0,crosshair=false;
    let pending=null,raf=0,settleRAF=0,disposed=false,crosshairPane=null;
    let cursorAttempts=0,cursorActivations=0,cursorRejects=0,lastCursorReject=null;
    const width=()=>scale.width();
    const count=barCount; // authoritative length, O(1); never materialize all chart rows during gestures
    function cancelPending(){pending=null;if(raf)cancelAnimationFrame(raf);if(settleRAF)cancelAnimationFrame(settleRAF);raf=settleRAF=0;}
    function viewport(){
      if(pending)return pending;
      const r=scale.getVisibleLogicalRange(),w=width();
      if(!r||w<=0||r.to<=r.from)return {barSpacing:6,rightOffset:0};
      // Use actual public logical-to-pixel geometry, including the library's
      // pixel origin. Keep a fractional anchor instead of rounding to a bar.
      const i=Math.floor((r.from+r.to)/2),x0=scale.logicalToCoordinate(i),x1=scale.logicalToCoordinate(i+1);
      const measured=x1-x0;
      const pitch=Number.isFinite(measured)&&measured>0?measured:w/(r.to-r.from+1);
      const right=Number.isFinite(x0)?i+(w-x0)/pitch:r.to+0.5;
      return {barSpacing:pitch,rightOffset:right-(count()-1)};
    }
    // Vela 3f2e31d InputController.applyPinch uses pxPerBar / barSpacing.
    // Use its spacing multiplier for dense history, fixed per gesture. Preserve
    // native zoom-in resolution on wide bars. Never change Lightweight indices.
    const floorPitch=()=>Math.min(0.5,width()/Math.max(1,count()));
    let multiplier=1;
    function setPitchUnit(){
      // Vela ViewportState clamps to [0.5,1000]. Reserve room for zoom-in
      // while allowing the whole loaded history on narrow phone screens.
      multiplier=Math.max(1,Math.min(0.5/Math.max(Number.EPSILON,floorPitch()),
        Math.sqrt(0.5*1000)/viewport().barSpacing));
    }
    surface.addEventListener('pointerdown',setPitchUnit,true);
    surface.addEventListener('wheel',setPitchUnit,{capture:true,passive:true});
    function rangeFor(v){
      const w=width(),pitch=Math.max(floorPitch(),Math.min(v.barSpacing,1000,w/2));
      // A06: at full-history zoom the midpoint may otherwise leave most bars
      // outside the viewport. Fit exact logical endpoints, without decimation.
      if(count()>1&&pitch<=w/count())return {from:0,to:count()-1};
      const right=count()-1+v.rightOffset;
      // The actual public conversion is remeasured after each committed frame.
      // Lightweight's rightmost logical center is half a bar plus 1px from
      // the physical edge. Correct that origin at the destination pitch.
      const to=right-0.5-1/pitch;
      return {from:to-w/pitch+1,to};
    }
    function write(v){
      if(disposed||!count()||width()<=0)return;
      const r=rangeFor(v);
      if(!Number.isFinite(r.from)||!Number.isFinite(r.to)||r.to<=r.from)return;
      pending=v;requests++;
      if(!raf)raf=requestAnimationFrame(()=>{
        raf=0;const next=pending;
        if(!next||disposed)return;
        // setVisibleLogicalRange queues an official chart invalidation, rather
        // than synchronously updating public logicalToCoordinate. Retain the
        // intended viewport until the renderer has consumed its frame.
        scale.setVisibleLogicalRange(rangeFor(next));applied++;
        if(settleRAF)cancelAnimationFrame(settleRAF);
        settleRAF=requestAnimationFrame(()=>{
          settleRAF=requestAnimationFrame(()=>{
            settleRAF=0;
            if(!disposed&&pending===next&&!raf)pending=null;
          });
        });
      });
    }
    const animator=new Animator(dt=>{
      const v=viewport();let next={...v};
      if(zoom&&anchor){
        const spacing=Math.abs(v.barSpacing-zoom)>zoom*1e-3?easeToward(v.barSpacing,zoom,dt,70):zoom;
        next={barSpacing:spacing,rightOffset:anchor.logical-(count()-1)+(width()-anchor.x)/spacing};
        if(spacing===zoom)zoom=null;
      }else if(Math.abs(velocity*v.barSpacing)>0.02){
        next.rightOffset+=velocity*dt;velocity*=Math.exp(-dt/110);
      }else{velocity=0;return false;}
      write(next);return !!zoom||Math.abs(velocity*next.barSpacing)>0.02;
    });
    function stopMotion(){velocity=0;zoom=null;anchor=null;animator.stop();}
    const coords={
      get width(){return width();},get height(){return container.clientHeight-scale.height();},
      get barCount(){return count();},
      get rightEdgeLogical(){return count()-1+viewport().rightOffset;},
      getViewport(){const v=viewport();return {...v,barSpacing:v.barSpacing*multiplier};},pxPerBar:()=>viewport().barSpacing,
      xToLogical(x){const v=viewport();return count()-1+v.rightOffset-(width()-x)/v.barSpacing;}
    };
    let priceDrag=null,paneDrag=null,focus=null,resizeEnabled=true,weightsChanged=null,paneRAF=0;
    function applyPaneDrag(){
      if(paneRAF)cancelAnimationFrame(paneRAF);paneRAF=0;
      const d=paneDrag;if(!d||d.target==null)return;
      const first=d.weight*d.target/d.sum;d.target=null;
      d.a.setStretchFactor(first);d.b.setStretchFactor(d.weight-first);
    }
    function cancelPaneDrag(){if(paneRAF)cancelAnimationFrame(paneRAF);paneRAF=0;paneDrag=null;}
    function endPaneDrag(){if(!paneDrag)return;applyPaneDrag();paneDrag=null;if(!focus)weightsChanged?.(panes().map(p=>p.getStretchFactor()));}
    function panes(){return chart.panes();}
    const supportsFocus=()=>panes().every(p=>typeof p.setVisible==='function'&&typeof p.visible==='function');
    function paneAt(y){
      let top=0;const ps=panes();
      for(let i=0;i<ps.length;i++){
        const p=ps[i],h=p.getHeight();
        if(h<=0||p.visible?.()===false)continue;
        if(y>=top&&y<=top+h)return {i,top,h,p};
        top+=h;
      }
      return null;
    }
    function separator(y){
      if(focus||!resizeEnabled)return -1;
      let top=0;const ps=panes();for(let i=0;i<ps.length-1;i++){top+=ps[i].getHeight();if(Math.abs(y-top)<=4)return i;}return -1;
    }
    function restoreFocus(){
      if(!focus)return;
      const previous=focus;focus=null;
      // Show originally visible panes first; the upstream library forbids
      // hiding the last visible pane. Native stretch factors are retained.
      for(const [p,visible] of previous.entries)if(visible)p.setVisible(true);
      for(const [p,visible] of previous.entries)if(!visible)p.setVisible(false);
      chart.clearCrosshairPosition();crosshair=false;crosshairPane=null;
    }
    function toggleFocus(y){
      const ps=panes(),p=paneAt(y);if(!p||ps.length<2)return;
      if(focus){restoreFocus();return;}
      endPaneDrag();
      if(supportsFocus()){
        const entries=ps.map(q=>[q,q.visible()]);
        if(entries.filter(([,visible])=>visible).length<2)return;
        chart.clearCrosshairPosition();crosshair=false;crosshairPane=null;
        focus={pane:p.i,entries};
        p.p.setVisible(true);
        for(const q of ps)if(q!==p.p)q.setVisible(false);
        return;
      }
      throw Error('Official 5.4 pane visibility API required');
    }
    function beginPrice(y,unlock){
      const p=paneAt(y);if(!p)return false;
      const s=chart.priceScale('right',p.i);
      if(!unlock&&s.options().autoScale!==false)return false;
      const r=s.getVisibleRange();if(!r||!Number.isFinite(r.from)||!Number.isFinite(r.to)||r.from>=r.to)return false;
      priceDrag={s,r,h:Math.max(1,p.h)};s.setAutoScale(false);return true;
    }
    function cursor(x,y){
      if(x==null||y==null){chart.clearCrosshairPosition();crosshair=false;crosshairPane=null;return;}
      cursorAttempts++;
      if(x<0||x>width()){cursorRejects++;lastCursorReject='outside-x';chart.clearCrosshairPosition();crosshair=false;crosshairPane=null;return;}
      const p=paneAt(y);
      if(!p||y<0||y>coords.height){cursorRejects++;lastCursorReject='outside-pane';chart.clearCrosshairPosition();crosshair=false;crosshairPane=null;return;}
      // Use the selected pane's own official series/price geometry. No
      // translating indicator values using the main pane's price axis.
      const s=p.i===0?candles:p.p.getSeries().find(s=>s.options().visible!==false);
      const t=scale.coordinateToTime(x),v=s?.coordinateToPrice(y-p.top);
      if(t==null||v==null||!Number.isFinite(v)){cursorRejects++;lastCursorReject=t==null?'no-time':'no-price';chart.clearCrosshairPosition();crosshair=false;crosshairPane=null;return;}
      chart.setCrosshairPosition(v,t,s);crosshair=true;crosshairPane=p.i;cursorActivations++;
    }
    const input=new InputController({
      getCoords:()=>coords,apply(v){stopMotion();write({...v,barSpacing:v.barSpacing/multiplier});},
      zoomTo(target,logical,x){stopMotion();zoom=Math.max(floorPitch(),Math.min(target/multiplier,width()/2));anchor={logical,x};animator.start();},
      fling(v){stopMotion();velocity=v;animator.start();},
      onPointerMove:cursor,onClick:cursor,
      drawingsClaim:(x,y)=>!(focus&&focus.pane!==0)&&drawings?.claim(x,y)===true,
      drawingsPointerDown:(...a)=>{stopMotion();drawings?.down(...a);},
      drawingsPointerMove:(...a)=>drawings?.move(...a),
      drawingsPointerUp:(...a)=>drawings?.up(...a),
      drawingsCursor:(x,y)=>drawings?.cursor(x,y)??null,
      drawingsCancelPlacement:()=>drawings?.cancel()===true,
      drawingsDblClick:(x,y)=>!(focus&&focus.pane!==0)&&drawings?.doubleClick(x,y)===true,
      beginPriceScale(x,y){beginPrice(y,true);},
      priceScaleBy(dy){if(!priceDrag)return;const {s,r}=priceDrag,m=(r.from+r.to)/2,d=(r.to-r.from)/2*Math.exp(dy*0.004);s.setVisibleRange({from:m-d,to:m+d});},
      beginPricePan(y,unlock){return beginPrice(y,unlock===true);},
      pricePanBy(dy){if(!priceDrag)return;const {s,r,h}=priceDrag,d=dy*(r.to-r.from)/h;s.setVisibleRange({from:r.from+d,to:r.to+d});},
      resetPriceScale(x,y){const p=paneAt(y);if(p)chart.priceScale('right',p.i).setAutoScale(true);},
      paneSeparatorAt:y=>separator(y)>=0,
      beginPaneResize(y){const i=separator(y),ps=panes();paneDrag=i<0?null:{a:ps[i],b:ps[i+1],h:ps[i].getHeight(),sum:ps[i].getHeight()+ps[i+1].getHeight(),weight:ps[i].getStretchFactor()+ps[i+1].getStretchFactor()};},
      paneResizeBy(dy){if(!paneDrag)return;const {h,sum}=paneDrag;if(sum<=60)return;paneDrag.target=Math.max(30,Math.min(sum-30,h+dy));if(!paneRAF)paneRAF=requestAnimationFrame(applyPaneDrag);},
      endPaneResize:endPaneDrag,
      resetPaneSize(y){const i=separator(y),ps=panes();if(i>=0){const h=(ps[i].getStretchFactor()+ps[i+1].getStretchFactor())/2;ps[i].setStretchFactor(h);ps[i+1].setStretchFactor(h);weightsChanged?.(ps.map(p=>p.getStretchFactor()));}},
      dataDblClick(x,y){stopMotion();cancelPending();toggleFocus(y);},
      resetView(){stopMotion();cancelPending();scale.fitContent();}
    });
    // Axis menus and non-price-pane drawing tools are not part of this gate.
    input.drawings=!!drawings;
    input.attach(surface);
    return {state:()=>({requests,applied,crosshair,crosshairPane,cursorAttempts,cursorActivations,cursorRejects,lastCursorReject,viewport:viewport(),animation:animator.active,pending:!!pending,
      width:width(),height:coords.height,panes:panes().map(p=>p.getHeight()),paneVisibility:panes().map(p=>p.visible?.()??true),
      nativePaneFocus:supportsFocus(),focusedPane:focus?.pane??null,price:chart.priceScale('right',0).getVisibleRange()}),
      coordinate:i=>scale.logicalToCoordinate(i),
      restorePaneFocus:restoreFocus,
      setPaneResizeEnabled(value){resizeEnabled=value;input.paneResize=value;if(!value)cancelPaneDrag();},
      onPaneWeights(cb){weightsChanged=cb;},
      reset(){restoreFocus();input.detach();stopMotion();cancelPending();priceDrag=null;cancelPaneDrag();chart.clearCrosshairPosition();crosshair=false;crosshairPane=null;input.attach(surface);},
      destroy(){disposed=true;input.detach();stopMotion();cancelPending();cancelPaneDrag();surface.remove();}};
  };
})();
