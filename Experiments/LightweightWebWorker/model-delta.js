// Qihui-owned exact structured-clone model delta. No formula/state changes.
(()=>{
  const own=(o,k)=>Object.prototype.hasOwnProperty.call(o,k);
  function equal(a,b){
    if(Object.is(a,b))return true;
    if(!a||!b||typeof a!=='object'||typeof b!=='object'||Array.isArray(a)!==Array.isArray(b))return false;
    const ak=Object.keys(a),bk=Object.keys(b);
    return ak.length===bk.length&&ak.every(k=>own(b,k)&&equal(a[k],b[k]));
  }
  function splice(a,b){
    let retain=0;
    const n=Math.min(a.length,b.length);
    while(retain<n&&equal(a[retain],b[retain]))retain++;
    return {retain,tail:b.slice(retain)};
  }
  function restore(a,s){
    if(!Array.isArray(a)||!Number.isSafeInteger(s.retain)||s.retain<0||s.retain>a.length||!Array.isArray(s.tail))throw Error('Invalid model splice');
    return a.slice(0,s.retain).concat(s.tail);
  }
  const scalar=['drawings','paints','markers','labels','tables','unsupported'];
  const groups=[['series','data'],['fills','samples']];
  function pack(previous,model,token){
    if(!previous)return {base:null,token,model};
    const old=previous.model,rest={...model};
    for(const name of scalar){delete rest[name];}
    for(const [name] of groups){delete rest[name];}
    const arrays=Object.fromEntries(scalar.map(k=>[k,splice(old[k],model[k])]));
    const lists=Object.fromEntries(groups.map(([k,field])=>{
      const prior=new Map(old[k].map(x=>[x.id,x]));
      return [k,model[k].map(x=>{
        const { [field]:rows,...meta}=x,p=prior.get(x.id);
        return p?{meta,splice:splice(p[field],rows)}:{meta,rows};
      })];
    }));
    return {base:previous.token,token,rest,arrays,lists};
  }
  function unpack(previous,packet){
    if(packet.base===null)return {token:packet.token,model:packet.model};
    if(!previous||previous.token!==packet.base)throw Error('Model baseline mismatch');
    const old=previous.model,model={...packet.rest};
    for(const k of scalar)model[k]=restore(old[k],packet.arrays[k]);
    for(const [k,field] of groups){
      const prior=new Map(old[k].map(x=>[x.id,x]));
      model[k]=packet.lists[k].map(x=>({...x.meta,[field]:x.splice?restore(prior.get(x.meta.id)?.[field],x.splice):x.rows}));
    }
    return {token:packet.token,model};
  }
  globalThis.QihuiModelDelta={pack,unpack,equal};
})();
