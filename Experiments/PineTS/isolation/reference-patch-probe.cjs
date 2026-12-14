// Node 22.13+; structural probe, NOT PineTS runtime validation.
// Takes the exact external unified diff, never applies it to app resources.
const fs=require('node:fs');
const vm=require('node:vm');
const {stripTypeScriptTypes}=require('node:module');
const {createHash}=require('node:crypto');
const assert=require('node:assert/strict');
if(process.argv.length!==3)throw Error('Usage: node reference-patch-probe.cjs /path/to/incremental-mutable-state.patch');
const bytes=fs.readFileSync(process.argv[2]);
const digest=createHash('sha256').update(bytes).digest('hex');
if(digest!=='340322cdaf0a2c6ce5d20449bab777f1f31813980f9da867ce71a587849f5804')throw Error('Unexpected reference patch bytes');
const additions=bytes.toString().split(/\r?\n/).filter(l=>l.startsWith('+')&&!l.startsWith('+++')).map(l=>l.slice(1)).join('\n');
const start=additions.indexOf('    private _captureMutableState(');
const end=additions.indexOf('                        snap[ctxVarName]',start);
if(start<0||end<0)throw Error('Patch structure changed');
const p=vm.runInThisContext(stripTypeScriptTypes('class Probe {\n'+additions.slice(start,end)+'\n}\nnew Probe()', {mode:'transform'}));
const rows=[];
function check(name,actual,expected){const pass=JSON.stringify(actual)===JSON.stringify(expected);rows.push({name,actual,expected,pass});}
const a={_array:[1,2]},as=p._captureMutableState(a);
a._array.push(3);p._restoreMutableState(a,as);check('scalar array append',a._array,[1,2]);
const child={_array:[1]},parent={_array:[child]},ps=p._captureMutableState(parent);
child._array[0]=99;p._restoreMutableState(parent,ps);check('nested mutation',parent._array[0]._array,[1]);
const old={_array:[1]},u={_definition:true,a:old,_fieldValues(){return {a:this.a}}},us=p._captureMutableState(u);
u.a={_array:[7]};p._restoreMutableState(u,us);check('UDT child reassignment identity',u.a===old,true);
const shared={_array:[1]},ordinary=p._captureMutableState(shared);
shared._array.push(2);p._restoreMutableState(shared,ordinary);check('shared object with assumed intrabar exemption',shared._array,[1,2]);
const cycle={_definition:true,_fieldValues(){return {self:this}}};
let cycleError=null;try{p._captureMutableState(cycle)}catch(e){cycleError=e.name}
check('cyclic mock graph',cycleError,null);
console.log(JSON.stringify({digest,scope:'mock object graphs; native Pine legal reachability and semantics require separate tests',rows},null,2));
// Reproduce the reviewed patch's exact behavior, not a passing candidate gate.
assert.deepEqual(rows.map(r=>r.pass),[true,false,false,false,false]);
