// Deterministic fallback-path tests. No hardware, account, network or npm.
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const path = require('node:path');
const code = fs.readFileSync(path.resolve(__dirname,'../../web/vimo_mic.js'),'utf8');
const window = Object.assign(new EventTarget(), {isSecureContext:true});
window.top = window; window.self = window;
const document = Object.assign(new EventTarget(), {visibilityState:'visible'});
let time = 0, reads = 0, source, poll, inputs = [], segments = [], log = [];
function part() {return {connect(){},disconnect(){}};}
class Context extends EventTarget {
  state = 'running';
  sampleRate = 48000;
  async resume(){}
  async close(){this.state = 'closed';}
  createGain(){return {...part(),gain:{}};}
  createMediaStreamSource(){return part();}
  createScriptProcessor(){return source = part();}
}
window.AudioContext = Context;
let grant='prompt';
const permissions = {query:async()=>({state:grant})};
const mediaDevices = new EventTarget();
mediaDevices.getUserMedia = async () => {
  reads++;
  const track = Object.assign(new EventTarget(), {
    readyState:'live', muted:false, stop(){this.readyState='ended';}
  });
  inputs.push(track);
  return {getAudioTracks:()=>[track],getTracks:()=>[track]};
};
vm.runInNewContext(code,{window,document,btoa,navigator:{mediaDevices,permissions},performance:{now:()=>time},
  setTimeout,clearTimeout,setInterval:f=>poll=f,clearInterval:()=>poll=null});
const mic = window.vimoMic;
const send = (n,volume=0) => {
  const chunk = new Float32Array(1024);
  for(let i=0;i<chunk.length;i++) chunk[i]=volume*Math.sin(i*Math.PI*2/96);
  for(let i=0;i<n;i++) {
    time += 1024/48;
    source.onaudioprocess({inputBuffer:{getChannelData:()=>chunk}});
  }
};
async function open(gen){
  const ok = mic.start(gen, e=>log.push(JSON.parse(e)),(g,w)=>segments.push([g,w.length]));
  await new Promise(resolve=>setImmediate(resolve));
  send(4); assert.equal(await ok,'ready');
}
(async()=>{
  await open(1);
  for(let i=0;i<60;i++){
    send(35,.2);send(60);poll();
    assert.equal(segments.length,i+1);
    mic.gate(1,true);send(30,.25);send(60);mic.gate(1,false);
    assert.equal(segments.length,i+1);
  }
  assert.equal(reads,1);
  assert.equal(log.filter(e=>e.type==='speech'&&e.on).length,60);
  assert.ok(log.filter(e=>e.type==='level').length<2100);
  console.log('PASS 60 utterances over 236s, 60 gated replies, one media request');
  const old=source;
  time+=3000;poll();
  assert.notEqual(source,old);assert.equal(old.onaudioprocess,null);
  send(36,.17);send(66);poll();assert.equal(segments.length,61);
  assert.equal(reads,1);
  console.log('PASS stalled graph recovers on original track');
  document.visibilityState='hidden';document.dispatchEvent(new Event('visibilitychange'));
  assert.equal(mic.phase(),'interrupted');assert.equal(poll,null);
  assert.equal(inputs[0].readyState,'ended');
  assert.equal(JSON.parse(mic.held()).buffered,0);
  document.visibilityState='visible';await open(2);
  mic.stop(1);assert.equal(mic.phase(),'ready');
  time+=3000;poll();time+=3000;poll();
  assert.equal(mic.phase(),'interrupted');assert.equal(inputs[1].readyState,'ended');
  console.log('PASS hidden page, stale stop and failed repair release');
  await open(3);mic.stop(3);
  assert.equal(poll,null);assert.equal(inputs[2].readyState,'ended');
  console.log('PASS manual stop releases mic and timers');
  await open(4);mic.configureCapture(true);
  const count=segments.length, before=reads;
  for(let n=0;n<30;n++){
    assert.equal(mic.softSleep(true),true);
    time+=60000; send(8);
    mediaDevices.dispatchEvent(new Event('devicechange'));
    assert.equal(mic.phase(),'ready');
    const tickets=()=>log.filter(e=>e.kind==='ticket').length;
    send(15,.18); assert.equal(tickets(),n);
    send(15,.18); assert.equal(tickets(),n+1);
    // No socket available. The entire wake phrase must go to batch once.
    mic.cancelLive(4,'test');
    send(62);assert.equal(segments.length,count+n+1);
    assert.ok(segments.at(-1)[1]>45000);
  }
  assert.equal(reads,before);mic.stop(4,'hard-idle');
  assert.ok(Object.values(JSON.parse(mic.held())).every(v=>!v));
  console.log('PASS 30 simulated soft-idle wakes, route changes, preroll and hard release');
  await open(5);mic.configureCapture(false);
  const beforeRoute=reads;
  inputs.at(-1).muted=true;
  mediaDevices.dispatchEvent(new Event('devicechange'));
  await new Promise(resolve=>setImmediate(resolve));
  assert.equal(reads,beforeRoute);
  assert.equal(mic.phase(),'interrupted');
  console.log('PASS route without persisted permission requires a tap and never prompts');
  grant='granted';
  await open(6);mic.configureCapture(false);
  const oldTrack=inputs.at(-1), base=reads;
  oldTrack.muted=true;
  mediaDevices.dispatchEvent(new Event('devicechange'));
  mediaDevices.dispatchEvent(new Event('devicechange'));
  await new Promise(resolve=>setImmediate(resolve));
  assert.equal(oldTrack.readyState,'ended');
  assert.equal(reads,base+1);assert.equal(mic.phase(),'ready');
  send(32,.2);send(65);assert.equal(segments.at(-1)[0],6);
  inputs.at(-1).dispatchEvent(new Event('ended'));
  assert.equal(mic.phase(),'interrupted');assert.equal(reads,base+1);
  assert.ok(Object.values(JSON.parse(mic.held())).every(v=>!v));
  console.log('PASS one granted foreground route recovery and no repeat');
  let frame;
  window.requestAnimationFrame=f=>{frame=f;return 12;};
  window.cancelAnimationFrame=id=>{assert.equal(id,12);frame=null;};
  mic.frameProbe('idle',true);
  frame(16);frame(32);mic.frameProbe('speaking',false);frame(48);
  assert.deepEqual(JSON.parse(mic.finishFrameProbe()),{idle:[16],speaking:[16]});
  assert.equal(frame,null);
  mic.frameProbe('saved',true);frame(64);
  document.visibilityState='hidden';document.dispatchEvent(new Event('visibilitychange'));
  assert.equal(frame,null);assert.equal(mic.finishFrameProbe(),'{}');
  console.log('PASS lab intervals separated by state and discarded when hidden');
})().catch(e=>{console.error(e);process.exitCode=1;});
