const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const read=path=>fs.readFileSync(path,'utf8');
const size=path=>fs.statSync(path).size;
for(const [tier,limit] of Object.entries({high:900000,mid:550000,low:300000})){
  assert.ok(size('assets/mascot/atlas/'+tier+'/vimo_pair_0.webp')<=limit);
}
assert.ok(['Regular','Bold'].map(s=>size('assets/fonts/NotoSansTamil-'+s+'.ttf')).reduce((a,b)=>a+b)<400000);
assert.ok(size('assets/voice/catalogue.json')<30000);
const handlers={},root='https://vimo.test/',stored=new Map();
let loads=0;
const cache={addAll:async entries=>assert.equal(entries.length,0),
  match:async key=>stored.get(key),put:async(k,v)=>stored.set(k,v)};
const self={vimoShell:{paths:[],version:'test',atlases:['a.webp','b.webp']},
  registration:{scope:root},addEventListener:(key,handler)=>handlers[key]=handler};
vm.runInNewContext(read('web/vimo-sw.js'),{self,URL,importScripts(){},caches:{open:async()=>cache},
  fetch:async()=>{loads++;return new Response('review',{headers:{'Content-Type':'image/webp'}});}});
(async()=>{
  let wait;
  handlers.install({waitUntil:p=>wait=p});await wait;
  assert.equal(loads,0);
  for(let i=0;i<2;i++){
    handlers.fetch({request:{method:'GET',url:root+'a.webp'},respondWith:p=>wait=p});await wait;
  }
  assert.equal(loads,1);assert.equal(stored.size,1);assert.ok(stored.has(root+'a.webp'));
  console.log('PASS tier budgets, no shell atlas download, selected tier cached');
})().catch(e=>{console.error(e);process.exitCode=1;});
