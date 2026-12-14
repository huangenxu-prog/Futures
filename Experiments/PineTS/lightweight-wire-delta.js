// Qihui-owned lossless frame transport prototype. No PineTS changes.
// Baseline is the exact JSON-compatible published frame, independent of
// mutable PineTS contexts. Never assume that only the last point changed.
(() => {
  const OMIT=Symbol('omit');
  function atom(value) {
    if(value===undefined || typeof value==='function' || typeof value==='symbol')return OMIT;
    if(typeof value==='number' && !Number.isFinite(value))return null;
    return value;
  }
  function clone(value, inArray=false) {
    value=atom(value);
    if(value===OMIT)return inArray?null:OMIT;
    if(value===null||typeof value!=='object')return value;
    if(typeof value.toJSON==='function')return clone(value.toJSON(),inArray);
    if(Array.isArray(value))return Array.from(value,v=>clone(v,true));
    const result=Object.create(null);
    for(const key of Object.keys(value)){
      const v=clone(value[key]);
      if(v!==OMIT)result[key]=v;
    }
    return result;
  }
  // old is an immutable normalized JSON value. Avoid serializing the
  // entire unchanged prefix, but compare every field, not a lossy hash.
  function equal(old,raw,inArray=false) {
    raw=atom(raw);
    if(raw===OMIT)raw=inArray?null:OMIT;
    if(old===raw)return true;
    if(raw===null||old===null||typeof raw!=='object'||typeof old!=='object')return false;
    if(typeof raw.toJSON==='function')return equal(old,raw.toJSON(),inArray);
    if(Array.isArray(old)||Array.isArray(raw)){
      if(!Array.isArray(old)||!Array.isArray(raw)||old.length!==raw.length)return false;
      return old.every((v,i)=>equal(v,raw[i],true));
    }
    const keys=Object.keys(raw).filter(k=>atom(raw[k])!==OMIT);
    return keys.length===Object.keys(old).length &&
      keys.every(k=>Object.prototype.hasOwnProperty.call(old,k)&&equal(old[k],raw[k]));
  }
  function makeEntry(previous,current) {
    const raw=current.payload, old=previous?.payload;
    if(!old||!raw||!Array.isArray(old.data)||!Array.isArray(raw.data)){
      return {id:current.id,mode:'replace',payload:clone(raw)};
    }
    const fields=Object.create(null);
    for(const k of Object.keys(raw)){
      if(k==='data')continue;
      const v=clone(raw[k]);
      if(v!==OMIT)fields[k]=v;
    }
    let retain=0;
    const n=Math.min(old.data.length,raw.data.length);
    while(retain<n && equal(old.data[retain],raw.data[retain],true))retain++;
    return {id:current.id,mode:'splice',retain,fields,points:raw.data.slice(retain).map(v=>clone(v,true))};
  }
  function reconstruct(previous,packet) {
    if(packet.base!==null && (!previous||previous.token!==packet.base))throw Error('wire baseline mismatch');
    const old=new Map((packet.base===null?[]:previous.frame.entries).map(e=>[e.id,e]));
    const entries=packet.entries.map(change=>{
      if(change.mode==='replace')return {id:change.id,payload:change.payload};
      const p=old.get(change.id)?.payload;
      if(!p||!Array.isArray(p.data)||!Number.isSafeInteger(change.retain)||change.retain<0||change.retain>p.data.length)throw Error('invalid wire splice');
      return {id:change.id,payload:{...change.fields,data:p.data.slice(0,change.retain).concat(change.points)}};
    });
    return {token:packet.token,frame:{entries,metadata:packet.metadata}};
  }
  // The receiver supplies the last successfully accepted token. If it is
  // absent or mismatched, send a complete frame. No optimistic ack.
  globalThis.QihuiWireDelta=class {
    constructor(){this.states=new Map();this.sequence=0;}
    encode(key,frame,ack){
      const prior=this.states.get(key);
      const base=prior&&ack===prior.token?prior:null;
      const previous=new Map((base?.frame.entries||[]).map(e=>[e.id,e]));
      const packet={base:base?.token??null,token:String(++this.sequence),metadata:clone(frame.metadata),
        entries:frame.entries.map(e=>makeEntry(previous.get(e.id),e))};
      const normalized=reconstruct(base,packet);
      this.states.delete(key);this.states.set(key,normalized);
      while(this.states.size>8)this.states.delete(this.states.keys().next().value);
      return packet;
    }
    reset(){this.states.clear();}
    static reconstruct(previous,packet){return reconstruct(previous,packet);}
  };
})();
