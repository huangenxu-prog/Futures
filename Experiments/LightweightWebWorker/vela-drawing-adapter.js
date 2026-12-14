// Qihui adapter: official Vela interaction, model, history, hit tests and
// painter; only the renderer's coordinate/primitive boundary is implemented here.
// Main price pane: four requested tools only. Existing other Vela records are retained, not edited.
(()=>{
  globalThis.QihuiVelaDrawings=function(chart,candles,bars,theme){
    const {DrawingStore,DrawingHistory,DrawingInteraction,DrawingPainter,deserializeDrawing,topDrawingAt}=QihuiVelaInteraction;
    const store=new DrawingStore(),history=new DrawingHistory(),painter=new DrawingPainter();
    const scale=chart.timeScale(),allowed=new Set(['hline','trendline','box','polyline']);
    let tool=null,selection=new Set(),hover=null,eraser=false,requestUpdate=null,painted=0,before=null;
    let onDocument=null;
    const changed=()=>requestUpdate?.();
    const publish=()=>onDocument?.(store.serialize());
    function geometry(){
      const rows=bars(),n=rows.length,w=scale.width(),h=chart.panes()[0]?.getHeight()||0;
      const r=scale.getVisibleLogicalRange(),i=Math.floor(((r?.from||0)+(r?.to||0))/2);
      const x=scale.logicalToCoordinate(i),pitch=scale.logicalToCoordinate(i+1)-x;
      const pitchOK=Number.isFinite(pitch)&&pitch>0&&Number.isFinite(x);
      // Map exchange timestamps through actual fractional logical bar geometry.
      // No assumption of equal elapsed wall-clock duration through market gaps.
      const index=t=>{
        if(n<2)return 0;
        let l=0,z=n;while(l<z){const m=(l+z)>>>1;if(rows[m].openTime<t)l=m+1;else z=m;}
        if(l<n&&rows[l].openTime===t)return l;
        const a=Math.max(0,Math.min(n-2,l-1)),dt=rows[a+1].openTime-rows[a].openTime;
        return a+(t-rows[a].openTime)/dt;
      };
      const time=j=>{
        if(n<2)return rows[0]?.openTime??0;
        const a=Math.max(0,Math.min(n-2,Math.floor(j)));
        return rows[a].openTime+(j-a)*(rows[a+1].openTime-rows[a].openTime);
      };
      return {width:w,height:h,xOf:t=>pitchOK?x+(index(t)-i)*pitch:NaN,
        yOf:(price,pane)=>pane==='price'?candles.priceToCoordinate(price):null,
        pxToPoint:(px,py,pane)=>({time:time(pitchOK?i+(px-x)/pitch:i),price:candles.coordinateToPrice(py)}),
        paneIdAtY:y=>y>=0&&y<=h?'price':null,
        paneRect:id=>id==='price'?{top:0,height:h}:null,
        barsBetween:(a,b)=>Math.round(Math.abs(index(a)-index(b))),
        timeZone:'Asia/Shanghai'};
    }
    const drawings=()=>store.all().filter(d=>d.paneId==='price'&&allowed.has(d.type));
    function mutate(fn){const prior=before||store.serialize();fn();history.record(prior);changed();publish();}
    function emit(i){
      switch(i.kind){
        case 'create':mutate(()=>{const d=deserializeDrawing({...i.doc,id:store.nextId()});if(d)store.add(d);});break;
        case 'edit':mutate(()=>store.update(i.doc.id,i.doc));break;
        case 'edit-many':mutate(()=>i.docs.forEach(d=>store.update(d.id,d)));break;
        case 'clone':mutate(()=>i.docs.forEach(doc=>{const d=deserializeDrawing({...doc,id:store.nextId()});if(d)store.add(d);}));break;
        case 'select':selection=new Set(i.additive?[...selection,...i.ids]:i.ids);changed();break;
        case 'tool-finished':tool=null;changed();break;
      }
    }
    const interaction=new DrawingInteraction({projector:geometry,activeTool:()=>tool,drawings,
      hoveredId:()=>hover,selectedIds:()=>selection,emit,changed,
      openSettings:id=>{selection=new Set([id]);changed();},
      // No implicit magnet at this stage. Native snap support is not claimed.
      snap:p=>p,toolDefaults:()=>undefined});
    const primitive={
      attached(p){requestUpdate=p.requestUpdate;changed();},
      detached(){requestUpdate=null;},updateAllViews(){},
      paneViews(){return [view];}
    };
    const view={zOrder:()=> 'top',renderer:()=>({draw(target){
      const proj=geometry();if(!bars().length||proj.width<=0||proj.height<=0)return;
      const t=theme()||{background:'#14161a',dark:true,up:'#e53935',down:'#00a86b'};
      const colors={background:t.background,textColor:t.dark?'#a8adb8':'#666c78',gridColor:'#777777',borderColor:'#777777',upColor:t.up,downColor:t.down,fontFamily:'sans-serif'};
      target.useMediaCoordinateSpace(({context:c})=>{
        c.save();c.beginPath();c.rect(0,0,proj.width,proj.height);c.clip();
        try{
          const all=drawings();
          painter.paintAll(c,all,proj,colors,{selected:selection,hovered:hover,dragged:interaction.activeDragId()});
          const ghost=interaction.ghost();if(ghost)painter.paintGhost(c,ghost,proj,colors);
          painted=all.filter(d=>d.visible).length;
        }finally{c.restore();}
      });
    }})};
    candles.attachPrimitive(primitive);
    const hit=(x,y)=>topDrawingAt(drawings(),x,y,geometry());
    function command(action){
      if(allowed.has(action)){interaction.cancel();tool=action;eraser=false;selection.clear();}
      else if(action==='cancel'||action==='edit'){interaction.cancel();tool=null;eraser=false;selection.clear();}
      else if(action==='eraser'){interaction.cancel();tool=null;eraser=true;}
      else if(action==='clear'){interaction.cancel();before=null;mutate(()=>drawings().forEach(d=>store.remove(d.id)));selection.clear();}
      else if(action==='undo'||action==='redo'){
        interaction.cancel();const doc=history[action](store.serialize());if(doc){store.load(doc);publish();}selection.clear();
      }else return false;
      changed();return true;
    }
    return {
      claim(x,y){return geometry().paneIdAtY(y)==='price'&&(eraser||interaction.claim(x,y));},
      down(x,y,_snap,shift,mod){
        if(geometry().paneIdAtY(y)!=='price')return;
        before=store.serialize();
        if(eraser){const d=hit(x,y);if(d&&!d.locked)mutate(()=>store.remove(d.id));return;}
        interaction.down(x,y,'off',shift,mod);
      },
      move(x,y,_snap,shift){if(eraser)return;interaction.move(x,y,'off',shift);const id=hit(x,y)?.id??null;if(id!==hover){hover=id;changed();}},
      up(x,y){if(!eraser)interaction.up(x,y);before=null;},
      cursor:(x,y)=>interaction.cursorAt(x,y),
      cancel(){const was=!!tool||eraser||interaction.cancel();interaction.cancel();tool=null;eraser=false;before=null;changed();return was;},
      doubleClick:(x,y)=>{if(interaction.finishPlacing(true))return true;const d=hit(x,y);if(d){selection=new Set([d.id]);changed();return true;}return false;},
      command,
      document:()=>store.serialize(),
      onDocument:cb=>{onDocument=cb;},
      load(doc){interaction.cancel();tool=null;eraser=false;before=null;hover=null;selection.clear();store.load(doc);history.clear();changed();},
      state:()=>({tool,painted,selection:[...selection],count:drawings().length,document:store.serialize()}),
      reset(){interaction.cancel();tool=null;eraser=false;before=null;hover=null;selection.clear();store.clear();history.clear();changed();},
      destroy(){interaction.cancel();candles.detachPrimitive(primitive);}
    };
  };
})();
