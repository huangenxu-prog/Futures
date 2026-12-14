// Lab only. Do not import this into the app. PineTS 0.14.0, d65a16cf.
// Preserve wrapper identity, guarded stores, references shared between scopes
// and method closures. A structuredClone of the context would lose all four.
globalThis.installIsolationExperiment=function(PineTS){
  const proto=PineTS.prototype,save=proto._snapshotVarState,restore=proto._restoreVarState;
  if(typeof save!=='function'||typeof restore!=='function')throw Error('Unrecognized PineTS');
  const records=new WeakMap();
  function capture(ctx,snapshot){
    const seen=new Set(),ip=new Set(),undo=[];
    function visit(v,preserve){
      if(!v||typeof v!=='object')return;
      const visited=preserve?ip:seen;
      if(visited.has(v)||(!preserve&&ip.has(v)))return;
      visited.add(v);
      const next=x=>visit(x,preserve);
      if(Array.isArray(v._array)||Array.isArray(v._matrix)){
        const store=v._array??v._matrix;
        next(store);
      }else if(Array.isArray(v)){
        const old=v.slice();old.forEach(next);
        if(!preserve)undo.push(()=>{
          if(v.length!==old.length)v.length=old.length;
          for(let i=0;i<old.length;i++)if(!Object.is(v[i],old[i]))v[i]=old[i];
        });
      }else if(v._map instanceof Map){
        const map=v._map,entries=Array.from(map);
        for(const [k,x] of entries){next(k);next(x);}
        if(!preserve)undo.push(()=>{map.clear();for(const [k,x] of entries)map.set(k,x);});
      }else if(v._udt){
        const fields=Object.entries(v).filter(([k])=>!['_definition','context','_udt'].includes(k));
        for(const [,x] of fields)next(x);
        if(!preserve)undo.push(()=>{for(const [k,x] of fields)v[k]=x;});
      }
    }
    // Register intrabar roots first. Scope temporaries may alias a varip.
    const scopes=[[ctx,snapshot.main]];
    for(const [key,snap] of snapshot.lctx||[])scopes.push([ctx.lctx.get(key),snap]);
    for(const preserve of [true,false])for(const [scope,snap] of scopes){
      for(const name of ['var','let','const','params'])for(const [key,value] of Object.entries(snap[name]||{})){
        if(!!scope[name]?.[key]?.varip===preserve)visit(value.lastVal,preserve);
      }
    }
    return undo;
  }
  proto._snapshotVarState=function(ctx){
    const s=save.call(this,ctx);
    records.set(s,capture(ctx,s));return s;
  };
  proto._restoreVarState=function(ctx,s){
    // 0.14.0 sets Barstate._live only in the pagination path. updateTail
    // replays the old last index, then appends indices never executed before.
    const lastSeen=ctx.length-1;
    const result=restore.call(this,ctx,s);
    Object.defineProperty(ctx.pine.barstate,'isnew',{
      configurable:true,get:()=>ctx.idx>lastSeen
    });
    for(const undo of records.get(s)||[])undo();
    return result;
  };
  return ()=>{proto._snapshotVarState=save;proto._restoreVarState=restore;};
};
