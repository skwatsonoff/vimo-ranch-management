// VIMO microphone capture for the web app (Safari, the iPhone Home Screen
// app, Chrome). It only captures: it finds where speech starts and ends and
// hands each finished sentence to Dart as a short 16 kHz WAV held in memory.
// Speech-to-text happens elsewhere (lib/voice_capture_engine.dart).
//
// Rules this file keeps (see lib/voice_capture.dart for the Dart side):
// * One owner. Every start gets a generation number; anything that arrives
//   for an older generation is dropped, and a late getUserMedia stream is
//   stopped at once.
// * start() must be called synchronously from the owner's tap: the
//   AudioContext is created and resumed inside that gesture, before any
//   await, so Safari treats it as user-activated.
// * "Listening" is only reported after a live, unmuted track has delivered
//   real audio frames. A bounded watchdog reports "no-frames" otherwise.
// * Any interruption (audio session interrupted, track muted or ended,
//   audio context suspended or interrupted, page hidden, page hide, input
//   route change) stops capture completely, discards every buffer, and is
//   reported once. Nothing restarts by itself: the owner taps Resume.
// * Nothing is stored: no CacheStorage, IndexedDB, localStorage or files.
//
// Live words (VIMO Voice 2.0, off unless the owner turns it on): while a
// sentence is spoken, its 16 kHz PCM goes in 100 ms chunks over one
// WebSocket to Google's Live speech-to-text, authorised by a short-lived
// one-use token from the owner's bridge (never the permanent key). Interim
// words are shown as they come; only the final words of a sentence are
// handed on. Each sentence (utterance) has an id and is routed once, either
// "live" or "batch" (the old whole-sentence WAV path), never both: if the
// live link fails before any of a sentence's audio was sent, that sentence
// falls back to batch ("unsent"); if it fails after, it is reported "lost"
// and the owner says it again. Audio goes out only during speech, never
// while VIMO speaks (gated), and never after stop, hide or interruption.
(function () {
  'use strict';

  const RATE = 16000;
  const WATCHDOG_MS = 4000;
  const MAX_SPEECH_MS = 14000;
  const END_SILENCE_MS = 1000;
  const MIN_SPEECH_MS = 280;
  const PREROLL_FRAMES = 6;
  // Live words.
  const LIVE_CHUNK = 1600;            // 100 ms of 16 kHz audio per message
  const LIVE_QUEUE_MAX = 150;         // ~15 s may wait for the link to open
  const LIVE_OPEN_MS = 9000;          // the link must be ready by then
  const LIVE_FINAL_MS = 3500;         // final words must follow the sentence end
  const LIVE_TRAIL_MS = 160;          // more final pieces may follow the first
  const LIVE_BUFFERED_MAX = 1 << 20;  // 1 MiB unsent on the socket: give up
  const LIVE_PARTIAL_MS = 60;         // at most ~16 word updates a second

  const WORKLET = `
    class VimoTap extends AudioWorkletProcessor {
      process(inputs) {
        const ch = inputs[0] && inputs[0][0];
        if (ch && ch.length) this.port.postMessage(ch.slice(0));
        return true;
      }
    }
    registerProcessor('vimo-tap', VimoTap);`;

  let gen = 0;            // the active generation (0 = none)
  let phase = 'idle';     // idle | starting | ready | gated | interrupted | stopped | error
  let onEvent = null;     // function(json)
  let onSegment = null;   // function(gen, Uint8Array wav, seconds)
  let stream = null;
  let track = null;
  let context = null;
  let source = null;
  let node = null;        // AudioWorkletNode or ScriptProcessorNode
  let sink = null;        // silent gain so the graph keeps pulling
  let watchdog = null;
  let framesSeen = 0;
  let lastFrame = 0;
  let lastMeter = -100;
  let healthTimer = null;
  let gated = false;
  let routeUsed=false, routePending=false, routeAt=-Infinity;
  let adaptive=false, demand=false, asleep=false, lastSpoke=0, wakeFrames=[], warmMs=0;
  function closeIdle() {
    if (!live || inSpeech || live.utts.length) return;
    closeLive('quiet');
    emit({type:'live',gen,kind:'state',state:'closed'});
  }
  function configureCapture(onDemand) { adaptive=true; demand=onDemand; }
  function softSleep(enable) {
    if (enable && (inSpeech || (live && live.utts.length))) return false;
    asleep=enable; wakeFrames=[]; warmMs=0;
    if (enable) {closeIdle();resetSpeech();}
    return true;
  }

  const detach = [];      // listeners to remove on release
  let screenLock = null;  // keeps the screen on while VIMO AI listens
  let screenWanted = false;
  let endSilenceMs = END_SILENCE_MS; // shorter once the words already make a full entry
  let uttSeq = 0;         // sentence ids within this generation
  let utt = null;         // the sentence being spoken now
  let live = null;        // the live-words link, see below

  // Speech finding.
  let floor = 0.004;
  let speech = [];
  let preroll = [];
  let inSpeech = false;
  let loudFrames = 0;
  let quietMs = 0;
  let speechMs = 0;

  function now() {
    return Math.round(performance.now());
  }

  function emit(event) {
    if (typeof onEvent !== 'function') return;
    try { onEvent(JSON.stringify(Object.assign({ t: now() }, event))); } catch (e) { /* never throw into audio */ }
  }

  function setPhase(next, extra) {
    phase = next;
    emit(Object.assign({ type: 'phase', phase: next, gen }, extra || {}));
  }

  function resetSpeech() {
    // A half-heard sentence is dropped from the live link too.
    if (utt && live) abandonUtterance(utt);
    utt = null;
    endSilenceMs = END_SILENCE_MS;
    floor = 0.004;
    speech = [];
    preroll = [];
    inSpeech = false;
    loudFrames = 0;
    quietMs = 0;
    speechMs = 0;
  }

  function listen(target, name, fn) {
    if (!target || typeof target.addEventListener !== 'function') return;
    target.addEventListener(name, fn);
    detach.push(() => { try { target.removeEventListener(name, fn); } catch (e) {} });
  }

  // Like a video: while VIMO AI listens the screen stays on, so the phone
  // does not lock mid-entry. Released with everything else.
  function holdScreen() {
    screenWanted = true;
    try {
      if (!navigator.wakeLock || typeof navigator.wakeLock.request !== 'function') {
        emit({ type: 'diag', gen, step: 'screen-on-unsupported' });
        return;
      }
      navigator.wakeLock.request('screen').then((lock) => {
        if (!screenWanted) { lock.release().catch(() => {}); return; }
        screenLock = lock;
        emit({ type: 'diag', gen, step: 'screen-on' });
      }).catch((e) => emit({ type: 'diag', gen, step: 'screen-on-failed', error: (e && e.name) || 'error' }));
    } catch (e) { /* the app still works; the phone may lock */ }
  }

  function letScreenSleep() {
    screenWanted = false;
    const lock = screenLock;
    screenLock = null;
    try { if (lock) lock.release().catch(() => {}); } catch (e) {}
  }

  // Releases every audio resource. Safe to call many times.
  function release() {
    stopClip();
    routeUsed=routePending=false; routeAt=-Infinity;
    quietUntil=0;adaptive=demand=asleep=false; wakeFrames=[];warmMs=0;
    clearInterval(healthTimer);
    healthTimer = null;
    lastMeter = -100;
    closeLive('release');
    letScreenSleep();
    if (watchdog) { clearTimeout(watchdog); watchdog = null; }
    while (detach.length) detach.pop()();
    try { if (node && node.port) node.port.onmessage = null; } catch (e) {}
    try { if (node) node.onaudioprocess = null; } catch (e) {}
    try { node && node.disconnect(); } catch (e) {}
    try { source && source.disconnect(); } catch (e) {}
    try { sink && sink.disconnect(); } catch (e) {}
    try { stream && stream.getTracks().forEach((t) => t.stop()); } catch (e) {}
    try { context && context.state !== 'closed' && context.close(); } catch (e) {}
    stream = track = context = source = node = sink = null;
    framesSeen = 0;
    gated = false;
    resetSpeech();
    resampler = null;
    uttSeq = 0;
  }

  function stopTracks(s) {
    try { s && s.getTracks().forEach((t) => t.stop()); } catch (e) {}
  }

  function rms(frame) {
    let s = 0;
    for (let i = 0; i < frame.length; i++) s += frame[i] * frame[i];
    return Math.sqrt(s / frame.length);
  }

  // Stateful resampler to 16 kHz with a box low-pass (the average over each
  // output sample's span), so higher voices do not fold back as noise and
  // block edges do not click. Reset with every capture.
  let resampler = null;
  function resample(input, from) {
    if (from === RATE) return Float32Array.from(input);
    if (!resampler || resampler.from !== from) resampler = { from, pos: 0, tail: new Float32Array(0) };
    const ratio = from / RATE;
    const half = ratio / 2;
    const buf = new Float32Array(resampler.tail.length + input.length);
    buf.set(resampler.tail);
    buf.set(input, resampler.tail.length);
    let pos = resampler.pos;
    const out = new Float32Array(Math.max(0, Math.ceil((buf.length - pos) / ratio) + 1));
    let n = 0;
    while (pos + half < buf.length) {
      const a = Math.max(0, Math.ceil(pos - half));
      const b = Math.min(buf.length - 1, Math.floor(pos + half));
      let sum = 0;
      for (let i = a; i <= b; i++) sum += buf[i];
      out[n++] = b >= a ? sum / (b - a + 1) : buf[Math.min(buf.length - 1, Math.round(pos))];
      pos += ratio;
    }
    const keep = Math.max(0, Math.floor(pos - half));
    resampler.tail = buf.slice(keep);
    resampler.pos = pos - keep;
    return out.subarray(0, n);
  }

  function wav(samples) {
    const bytes = new Uint8Array(44 + samples.length * 2);
    const view = new DataView(bytes.buffer);
    const text = (at, s) => { for (let i = 0; i < s.length; i++) bytes[at + i] = s.charCodeAt(i); };
    text(0, 'RIFF'); view.setUint32(4, 36 + samples.length * 2, true); text(8, 'WAVE');
    text(12, 'fmt '); view.setUint32(16, 16, true); view.setUint16(20, 1, true); view.setUint16(22, 1, true);
    view.setUint32(24, RATE, true); view.setUint32(28, RATE * 2, true); view.setUint16(32, 2, true); view.setUint16(34, 16, true);
    text(36, 'data'); view.setUint32(40, samples.length * 2, true);
    for (let i = 0; i < samples.length; i++) {
      const v = Math.max(-1, Math.min(1, samples[i]));
      view.setInt16(44 + i * 2, v < 0 ? v * 0x8000 : v * 0x7fff, true);
    }
    return bytes;
  }

  function frame(raw, myGen) {
    if (myGen !== gen || !context || routePending) return;
    lastFrame = now();
    framesSeen++;
    if (phase === 'starting' && framesSeen >= 2 && track && track.readyState === 'live' && !track.muted) {
      if (watchdog) { clearTimeout(watchdog); watchdog = null; }
      monitorFrames(myGen);
      setPhase('ready', { sampleRate: context.sampleRate, worklet: !!(node && node.port) });
    }
    if (phase !== 'ready' || gated || lastFrame<quietUntil) return;
    const f = resample(raw, context.sampleRate);
    const ms = (f.length / RATE) * 1000;
    const level = rms(f);
    // Metering is visual only. Keep every PCM sample for transcription.
    if (lastFrame - lastMeter >= 60) {
      lastMeter = lastFrame;
      emit({ type: 'level', gen, level: Math.min(10, level * 120) });
    }
    const loud = level > Math.max(floor * 2.6, 0.011);
    if (adaptive && !inSpeech && live && lastFrame-lastSpoke>=20000) closeIdle();
    if (asleep) {
      if (!loud) {
        warmMs=0; wakeFrames=[]; preroll.push(f);
        if (preroll.length>PREROLL_FRAMES) preroll.shift();
        return;
      }
      wakeFrames.push(f);warmMs+=ms;
      if (warmMs<500) return;
      asleep=false;
      inSpeech=true; speech=preroll.concat(wakeFrames);preroll=[];wakeFrames=[];
      speechMs=warmMs;quietMs=0;warmMs=0;
      utt=beginUtterance();
      for (const p of speech) liveAudio(utt,p);
      emit({type:'speech',gen,on:true,utt:utt.id});
      return;
    }
    if (!inSpeech) {
      floor = floor * 0.95 + Math.min(level, 0.05) * 0.05;
      preroll.push(f);
      if (preroll.length > PREROLL_FRAMES) preroll.shift();
      loudFrames = loud ? loudFrames + 1 : 0;
      if (loudFrames >= 2) {
        inSpeech = true;
        speech = preroll.slice();
        preroll = [];
        quietMs = 0;
        speechMs = 0;
        endSilenceMs = END_SILENCE_MS;
        utt = beginUtterance();
        for (const p of speech) liveAudio(utt, p);
        emit({ type: 'speech', gen, on: true, utt: utt.id });
      }
      return;
    }
    speech.push(f);
    liveAudio(utt, f);
    speechMs += ms;
    quietMs = loud ? 0 : quietMs + ms;
    if (quietMs > endSilenceMs || speechMs > (adaptive ? 30000 : MAX_SPEECH_MS)) finish(myGen);
  }

  function finish(myGen) {
    lastSpoke=now();
    const parts = speech;
    const spoken = speechMs - quietMs;
    const u = utt;
    speech = [];
    utt = null;
    inSpeech = false;
    loudFrames = 0;
    endSilenceMs = END_SILENCE_MS;
    emit({ type: 'speech', gen: myGen, on: false, utt: u ? u.id : 0 });
    if (spoken < MIN_SPEECH_MS) { // a knock or a cough
      if (u) endUtterance(u, true);
      return;
    }
    let length = 0;
    for (const p of parts) length += p.length;
    const all = new Float32Array(length);
    let at = 0;
    for (const p of parts) { all.set(p, at); at += p.length; }
    const seconds = all.length / RATE;
    const routedLive = !!(u && u.route === 'live');
    if (typeof onSegment === 'function' && myGen === gen && phase === 'ready' && !gated) {
      // The WAV always goes to Dart: for batch it is transcribed; for live it
      // is kept only as the clip of this sentence (and as the fallback if
      // the link fails before any of it was sent).
      try { onSegment(myGen, wav(all), seconds, u ? u.id : 0, routedLive); } catch (e) {}
    }
    if (u) endUtterance(u, false);
  }

  // --- live words --------------------------------------------------------------
  //
  // live = { gen, state: 'pending' | 'connecting' | 'open' | 'closed' | 'failed',
  //          ws, setup, queue: [], pcm, pcmLen, utts: [], openTimer,
  //          connectAt, partialTimer, sent }
  // utts: sentences routed live and not yet resolved, oldest first. Server
  // transcripts always belong to the oldest one.

  function liveRoutable() {
    return !!(live && live.gen === gen && (live.state === 'pending' || live.state === 'connecting' || live.state === 'open'));
  }

  function beginUtterance() {
    lastSpoke=now();
    if (demand && !liveRoutable()) {
      expectLive(gen);
      emit({type:'live',gen,kind:'ticket'});
    }
    const u = { id: ++uttSeq, route: liveRoutable() ? 'live' : 'batch', chunks: 0, sentChunks: 0,
      finals: [], interim: '', ended: false, silent: false, lost: false, resolved: false,
      startAt: now(), endAt: 0, firstPartialAt: 0, timer: null, interimGrowth: 0, interimReplace: 0 };
    if (u.route === 'live') {
      live.utts.push(u);
      live.pcm = new Int16Array(LIVE_CHUNK);
      live.pcmLen = 0;
    }
    return u;
  }

  function liveAudio(u, samples) {
    if (!u || u.route !== 'live' || u.lost || !live || live.gen !== gen) return;
    for (let i = 0; i < samples.length; i++) {
      const v = Math.max(-1, Math.min(1, samples[i]));
      live.pcm[live.pcmLen++] = v < 0 ? v * 0x8000 : v * 0x7fff;
      if (live.pcmLen === LIVE_CHUNK) flushPcm(u);
    }
  }

  function base64Pcm(pcm, length) {
    const bytes = new Uint8Array(pcm.buffer, 0, length * 2);
    let bin = '';
    for (let i = 0; i < bytes.length; i += 0x2000) bin += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x2000));
    return btoa(bin);
  }

  function flushPcm(u) {
    if (!live || !live.pcmLen) return;
    const data = base64Pcm(live.pcm, live.pcmLen);
    live.pcmLen = 0;
    u.chunks++;
    liveSend(u, { realtimeInput: { audio: { data, mimeType: 'audio/pcm;rate=16000' } } });
  }

  function liveSend(u, message) {
    if (!live) return;
    if (live.state === 'open') {
      if (!rawSend(message)) return;
      if (u && message.realtimeInput && message.realtimeInput.audio) u.sentChunks++;
      return;
    }
    if (live.queue.length >= LIVE_QUEUE_MAX) {
      failLive('queue-full');
      return;
    }
    live.queue.push({ u, message });
  }

  function rawSend(message) {
    const ws = live && live.ws;
    if (!ws || ws.readyState !== 1) { failLive('socket-not-open'); return false; }
    if (ws.bufferedAmount > LIVE_BUFFERED_MAX) { failLive('backpressure'); return false; }
    try { ws.send(JSON.stringify(message)); return true; } catch (e) { failLive('send'); return false; }
  }

  function endUtterance(u, silent) {
    if (u.route !== 'live' || !live || live.gen !== gen) return;
    u.ended = true;
    u.silent = silent;
    u.endAt = now();
    if (u.lost) { resolveUtterance(u, 'lost'); return; }
    flushPcm(u);
    // Hybrid end of speech: VIMO's own pause detection finalises the words
    // at once instead of waiting for the server's.
    liveSend(u, { realtimeInput: { audioStreamEnd: true } });
    armFinalTimer(u);
  }

  // Dropped mid-sentence (VIMO started speaking, or stop): forget it quietly.
  function abandonUtterance(u) {
    if (u.route !== 'live' || !live || live.gen !== gen || u.resolved) return;
    u.ended = true;
    u.silent = true;
    u.endAt = now();
    if (live.state === 'open' || live.state === 'connecting' || live.state === 'pending') {
      live.pcmLen = 0;
      if (u.chunks) liveSend(u, { realtimeInput: { audioStreamEnd: true } });
    }
    armFinalTimer(u);
  }

  function armFinalTimer(u) {
    if (u.timer) clearTimeout(u.timer);
    // The clock for final words starts when the link is open.
    if (!live || live.state !== 'open') return;
    u.timer = setTimeout(() => {
      u.timer = null;
      if (u.resolved) return;
      if (u.silent) { resolveUtterance(u, 'silent'); return; }
      resolveUtterance(u, u.finals.length ? 'final' : 'lost');
      // The server did not finalise in time. Its late words could be taken
      // for the next sentence's, so the rest of this capture goes batch.
      failLive('final-timeout');
    }, LIVE_FINAL_MS);
  }

  function resolveUtterance(u, outcome) {
    if (u.resolved || !live) return;
    u.resolved = true;
    if (u.timer) { clearTimeout(u.timer); u.timer = null; }
    const i = live.utts.indexOf(u);
    if (i >= 0) live.utts.splice(i, 1);
    const text = u.finals.join(' ').replace(/\s+/g, ' ').trim();
    const myGen = live.gen;
    emit({ type: 'diag', gen: myGen, step: 'live-utt', utt: u.id, outcome,
      chunks: u.chunks, sent: u.sentChunks,
      firstPartialMs: u.firstPartialAt ? u.firstPartialAt - u.startAt : null,
      finalAfterEndMs: u.endAt && outcome === 'final' ? now() - u.endAt : null,
      interimGrowth: u.interimGrowth, interimReplace: u.interimReplace });
    if (outcome === 'silent') return;
    if (outcome === 'final' && !text) { emit({ type: 'live', gen: myGen, kind: 'empty', utt: u.id }); return; }
    emit({ type: 'live', gen: myGen, kind: outcome, utt: u.id, text: outcome === 'final' ? text : '' });
    // Words for the next sentence may already be waiting.
    if (live.utts.length) partialSoon();
  }

  function headUtterance() {
    return live && live.utts.length ? live.utts[0] : null;
  }

  function partialSoon() {
    if (!live || live.partialTimer) return;
    live.partialTimer = setTimeout(() => {
      if (!live) return;
      live.partialTimer = null;
      const u = headUtterance();
      if (!u || u.resolved || u.silent) return;
      const prefix = u.finals.join(' ');
      const text = ((u.interim.startsWith(prefix) ? '' : prefix) + ' ' + u.interim).replace(/\s+/g, ' ').trim();
      if (!text || text === u.shown) return;
      u.shown = text;
      emit({ type: 'live', gen: live.gen, kind: 'partial', utt: u.id, text });
    }, LIVE_PARTIAL_MS);
  }

  function onServerMessage(myGen, raw) {
    if (!live || live.gen !== myGen || myGen !== gen) return;
    let m;
    try {
      const text = typeof raw === 'string' ? raw : new TextDecoder('utf-8').decode(raw);
      m = JSON.parse(text);
    } catch (e) { return; }
    if (!m || typeof m !== 'object') return;
    if (m.setupComplete && live.state === 'connecting') {
      live.state = 'open';
      if (live.openTimer) { clearTimeout(live.openTimer); live.openTimer = null; }
      emit({ type: 'live', gen: myGen, kind: 'state', state: 'open' });
      emit({ type: 'diag', gen: myGen, step: 'live-open', ms: now() - live.connectAt, queued: live.queue.length });
      const waiting = live.queue;
      live.queue = [];
      for (const item of waiting) {
        if (!live || live.state !== 'open') return;
        if (!rawSend(item.message)) return;
        if (item.u && item.message.realtimeInput && item.message.realtimeInput.audio) item.u.sentChunks++;
      }
      if (live) for (const u of live.utts) if (u.ended && !u.timer && !u.resolved) armFinalTimer(u);
      return;
    }
    if (m.goAway) {
      emit({ type: 'diag', gen: myGen, step: 'live-go-away' });
      return;
    }
    const content = m.serverContent;
    if (!content || typeof content !== 'object') return;
    const u = headUtterance();
    if (!u) return; // words for a sentence already resolved or dropped
    const interim = content.interimInputTranscription && content.interimInputTranscription.text;
    const final = content.inputTranscription && content.inputTranscription.text;
    if (typeof interim === 'string' && interim.length <= 600) {
      if (u.interim && interim.startsWith(u.interim)) u.interimGrowth++; else if (u.interim) u.interimReplace++;
      u.interim = interim;
      if (!u.firstPartialAt && interim.trim()) u.firstPartialAt = now();
      partialSoon();
    }
    if (typeof final === 'string' && final.length <= 600) {
      const clean = final.replace(/\s+/g, ' ').trim();
      if (clean && clean !== u.finals[u.finals.length - 1]) {
        const previous=u.finals.join(' ');
        if (previous && clean.startsWith(previous+' ')) u.finals=[clean];
        else u.finals.push(clean);
      }
      u.interim = '';
      if (!u.firstPartialAt && clean) u.firstPartialAt = now();
      if (u.ended && live.state === 'open') {
        // More final pieces may follow at once; then the sentence is done.
        if (u.timer) clearTimeout(u.timer);
        u.timer = setTimeout(() => {
          u.timer = null;
          resolveUtterance(u, u.silent ? 'silent' : 'final');
        }, LIVE_TRAIL_MS);
      }
      partialSoon();
    }
  }

  // The link is gone or unusable for the rest of this capture. Sentences
  // none of whose audio left the phone go to batch; the others are lost.
  function failLive(reason, closeCode) {
    if (!live || live.state === 'failed' || live.state === 'closed') return;
    const myGen = live.gen;
    const idle = live.utts.length === 0 && !(utt && utt.route === 'live');
    live.state = idle && closeCode !== undefined ? 'closed' : 'failed';
    emit({ type: 'diag', gen: myGen, step: 'live-' + live.state, reason, code: closeCode === undefined ? null : closeCode });
    emit({ type: 'live', gen: myGen, kind: 'state', state: live.state, reason });
    for (const u of live.utts.slice()) {
      if (u.resolved) continue;
      if (!u.ended) {
        // Still being spoken: no audio out yet -> batch at its end; else lost.
        if (u.sentChunks === 0) { u.route = 'batch'; live.utts.splice(live.utts.indexOf(u), 1); }
        else u.lost = true;
        continue;
      }
      if (u.silent) { resolveUtterance(u, 'silent'); continue; }
      resolveUtterance(u, u.sentChunks === 0 ? 'unsent' : (u.finals.length ? 'final' : 'lost'));
    }
    shutSocket(live, 1000);
    live.queue = [];
    if (live.openTimer) { clearTimeout(live.openTimer); live.openTimer = null; }
  }

  function shutSocket(l, code) {
    const ws = l && l.ws;
    if (!ws) return;
    l.ws = null;
    try { ws.onopen = ws.onmessage = ws.onerror = ws.onclose = null; } catch (e) {}
    try { if (ws.readyState === 0 || ws.readyState === 1) ws.close(code || 1000); } catch (e) {}
  }

  // Stop, release, new start: nothing more is sent or reported.
  function closeLive(reason) {
    const l = live;
    if (!l) return;
    live = null;
    for (const u of l.utts) if (u.timer) clearTimeout(u.timer);
    if (l.openTimer) clearTimeout(l.openTimer);
    if (l.partialTimer) clearTimeout(l.partialTimer);
    shutSocket(l, 1000);
    emit({ type: 'diag', gen: l.gen, step: 'live-closed', reason });
  }

  function expectLive(myGen) {
    if (myGen !== gen || phase === 'idle' || phase === 'stopped' || phase === 'error' || phase === 'interrupted') return false;
    if (live && live.gen === myGen && live.state !== 'closed' && live.state !== 'failed') return true;
    closeLive('replaced');
    live = { gen: myGen, state: 'pending', ws: null, setup: null, queue: [], pcm: new Int16Array(LIVE_CHUNK), pcmLen: 0,
      utts: [], openTimer: null, connectAt: 0, partialTimer: null };
    emit({ type: 'live', gen: myGen, kind: 'state', state: 'pending' });
    return true;
  }

  function connectLive(myGen, url, token, setupJson) {
    if (myGen !== gen) return false;
    if (!live || live.gen !== myGen || live.state === 'failed') return false;
    if (live.state === 'closed') { live.state = 'pending'; live.queue = []; }
    if (live.state !== 'pending') return false;
    let setup;
    try { setup = JSON.parse(setupJson); } catch (e) { failLive('setup'); return false; }
    if (typeof url !== 'string' || !/^wss:\/\/generativelanguage\.googleapis\.com\/ws\/[A-Za-z0-9._]+$/.test(url) ||
        typeof token !== 'string' || !token || /\s/.test(token) || !setup || typeof setup.model !== 'string') {
      failLive('ticket');
      return false;
    }
    let ws;
    try {
      ws = new WebSocket(url + '?access_token=' + encodeURIComponent(token));
    } catch (e) { failLive('socket'); return false; }
    ws.binaryType = 'arraybuffer';
    const l = live;
    l.ws = ws;
    l.state = 'connecting';
    l.connectAt = now();
    emit({ type: 'live', gen: myGen, kind: 'state', state: 'connecting' });
    l.openTimer = setTimeout(() => { if (live === l && l.state === 'connecting') failLive('open-timeout'); }, LIVE_OPEN_MS);
    ws.onopen = () => {
      if (live !== l) return;
      try { ws.send(JSON.stringify({ setup })); } catch (e) { failLive('setup-send'); }
    };
    ws.onmessage = (e) => { if (live === l) onServerMessage(myGen, e.data); };
    ws.onerror = () => { if (live === l) failLive('socket-error'); };
    ws.onclose = (e) => { if (live === l) failLive('socket-closed', e && typeof e.code === 'number' ? e.code : 0); };
    return true;
  }

  // The link could not be made (no ticket): everything waiting goes batch.
  function cancelLive(myGen, reason) {
    if (!live || live.gen !== myGen) return;
    failLive(reason || 'cancelled');
    live = null;
  }

  // Stops capture because the platform took the audio away.
  function interrupt(reason, myGen) {
    if (myGen !== gen || phase === 'interrupted' || phase === 'stopped' || phase === 'idle') return;
    release();
    setPhase('interrupted', { reason });
  }

  function capabilities() {
    const nav = navigator;
    const md = nav.mediaDevices;
    let policy = null;
    try {
      const fp = document.permissionsPolicy || document.featurePolicy;
      if (fp && typeof fp.allowsFeature === 'function') policy = fp.allowsFeature('microphone');
    } catch (e) {}
    const Ctx = window.AudioContext || window.webkitAudioContext;
    return {
      secure: !!window.isSecureContext,
      topLevel: window.top === window.self,
      mediaDevices: !!(md && md.getUserMedia),
      audioContext: !!Ctx,
      audioWorklet: !!(Ctx && 'audioWorklet' in Ctx.prototype),
      audioSession: !!(nav.audioSession),
      audioSessionState: !!(nav.audioSession && 'state' in nav.audioSession),
      permissionsPolicy: policy,
      standalone: !!(nav.standalone || (window.matchMedia && window.matchMedia('(display-mode: standalone)').matches)),
      visible: document.visibilityState === 'visible',
    };
  }

  function interruptionActive() {
    if (document.visibilityState !== 'visible') return 'hidden';
    const s = navigator.audioSession;
    if (s && s.state === 'interrupted') return 'audio-session';
    return null;
  }

  // Safari can leave a live track and running context but stop delivering
  // worklet buffers. Recover on the existing grant, never call getUserMedia.
  function monitorFrames(myGen) {
    let attempting = false;
    healthTimer = setInterval(() => {
      if (myGen !== gen || phase !== 'ready') return;
      const reason = interruptionActive();
      if (reason) { interrupt(reason, myGen); return; }
      if (now() - lastFrame < 2400) { attempting = false; return; }
      if (attempting || !track || track.readyState !== 'live' || track.muted ||
          !context || context.state !== 'running') {
        interrupt('no-frames', myGen);
        return;
      }
      attempting = true;
      lastFrame = now();
      emit({ type: 'diag', gen, step: 'repair-graph' });
      resetSpeech();
      resampler = null;
      if (node && node.port) node.port.onmessage = null;
      if (node) node.onaudioprocess = null;
      for (const part of [source, node, sink]) {
        try { part.disconnect(); } catch (_) {}
      }
      buildGraph(myGen, true).catch(() => interrupt('graph-failed', myGen));
    }, 1200);
  }

  async function buildGraph(myGen, fallback = false) {
    source = context.createMediaStreamSource(stream);
    sink = context.createGain();
    sink.gain.value = 0;
    sink.connect(context.destination);
    let usedWorklet = false;
    if (!fallback && context.audioWorklet && typeof AudioWorkletNode === 'function') {
      try {
        const url = URL.createObjectURL(new Blob([WORKLET], { type: 'text/javascript' }));
        try { await context.audioWorklet.addModule(url); } finally { URL.revokeObjectURL(url); }
        if (myGen !== gen || !context) return;
        node = new AudioWorkletNode(context, 'vimo-tap', { numberOfInputs: 1, numberOfOutputs: 1, channelCount: 1 });
        // 128-sample blocks: batch to ~1024 for the speech finder.
        let acc = [];
        let count = 0;
        node.port.onmessage = (e) => {
          acc.push(e.data);
          count += e.data.length;
          if (count >= 1024) {
            const joined = new Float32Array(count);
            let at = 0;
            for (const p of acc) { joined.set(p, at); at += p.length; }
            acc = [];
            count = 0;
            frame(joined, myGen);
          }
        };
        usedWorklet = true;
      } catch (e) {
        emit({ type: 'diag', gen: myGen, step: 'worklet-fallback', error: String(e && e.name || e) });
        node = null;
      }
    }
    if (!usedWorklet) {
      if (myGen !== gen || !context) return;
      node = context.createScriptProcessor(1024, 1, 1);
      node.onaudioprocess = (e) => frame(e.inputBuffer.getChannelData(0), myGen);
    }
    source.connect(node);
    node.connect(sink);
  }

  const inputOptions = {audio: {channelCount:1, echoCancellation:true,
    noiseSuppression:true, autoGainControl:true}};

  // Only positive device switches can recover automatically. A call or an
  // unexplained mute must still release the mic and wait for the next tap.
  function watchTrack(myGen) {
    const original=track;
    for (const event of ['mute','ended']) listen(original,event,()=>{
      if (track!==original || myGen!==gen) return;
      if (adaptive && now()-routeAt<1500) void switchInput(myGen);
      else interrupt(event==='mute'?'track-muted':'track-ended',myGen);
    });
  }

  async function switchInput(myGen) {
    if (routePending || myGen!==gen) return;
    if (routeUsed || phase!=='ready' || interruptionActive() ||
        !context || context.state!=='running') return interrupt('route-change',myGen);
    routeUsed=routePending=true;
    const ctx=context;
    const current=()=>myGen===gen && phase==='ready' && context===ctx && !interruptionActive();
    const old=stream;
    stream=track=null;
    stopTracks(old);
    source.disconnect();
    resetSpeech();
    resampler=null;
    warmMs=0;wakeFrames=[];
    emit({type:'speech',gen,on:false,utt:0});
    let next;
    try {
      const grant=await permissionState();
      if(!current())return;
      if(grant!=='granted'){
        emit({type:'diag',gen,step:'route-needs-tap'});
        return interrupt('route-change',myGen);
      }
      next=await navigator.mediaDevices.getUserMedia(inputOptions);
      if(!current()){stopTracks(next);return;}
      const nextTrack=next.getAudioTracks()[0];
      if(!nextTrack || nextTrack.readyState!=='live' || nextTrack.muted)throw Error('no-track');
      source=ctx.createMediaStreamSource(next);
      source.connect(node);
      stream=next;track=nextTrack;
      watchTrack(myGen);
      lastFrame=now();
      emit({type:'diag',gen,step:'route-reacquired'});
    } catch (_) {
      stopTracks(next);
      if(current())interrupt('route-change',myGen);
    } finally {
      if(gen===myGen)routePending=false;
    }
  }

  function watch(myGen) {
    watchTrack(myGen);
    listen(context, 'statechange', () => {
      const s = context && context.state;
      if (s === 'interrupted' || s === 'closed' || (s === 'suspended' && phase === 'ready')) {
        interrupt('context-' + s, myGen);
      }
    });
    const session = navigator.audioSession;
    if (session && 'state' in session) {
      listen(session, 'statechange', () => {
        if (session.state === 'interrupted' || session.state === 'inactive') interrupt('audio-session-' + session.state, myGen);
      });
    }
    listen(document, 'visibilitychange', () => {
      if (document.visibilityState !== 'visible') interrupt('hidden', myGen);
    });
    listen(window, 'pagehide', () => interrupt('pagehide', myGen));
    listen(document, 'freeze', () => interrupt('freeze', myGen));
    if (navigator.mediaDevices) listen(navigator.mediaDevices, 'devicechange', () => {
      if (adaptive) routeAt=now();
      if (adaptive && (routePending || !track || track.readyState!=='live' || track.muted)) {
        void switchInput(myGen);return;
      }
      if (adaptive && track && track.readyState==='live' && !track.muted && now()-lastFrame<1500) {
        emit({type:'diag',gen,step:'route-retained'});return;
      }
      interrupt('route-change',myGen);
    });
  }

  function errorCode(e) {
    const name = e && e.name ? e.name : '';
    if (name === 'NotAllowedError' || name === 'SecurityError') return 'not-allowed';
    if (name === 'NotFoundError' || name === 'OverconstrainedError') return 'no-microphone';
    if (name === 'NotReadableError' || name === 'AbortError') return 'audio-busy';
    return 'audio-capture';
  }

  async function permissionState() {
    try {
      const r = await navigator.permissions.query({ name: 'microphone' });
      return r.state;
    } catch (e) {
      return null;
    }
  }

  // Must be called synchronously from a user tap. Resolves 'ready' or
  // rejects with an Error whose message is a short code.
  function start(myGen, events, segments) {
    if (typeof myGen !== 'number' || myGen <= gen) {
      return Promise.reject(new Error('stale-generation'));
    }
    // A new start replaces any older capture completely.
    release();
    gen = myGen;
    onEvent = events;
    onSegment = segments;
    const caps = capabilities();
    emit({ type: 'diag', gen: myGen, step: 'start', caps });
    if (!caps.secure) { setPhase('error', { code: 'insecure' }); return Promise.reject(new Error('insecure')); }
    if (!caps.mediaDevices || !caps.audioContext) { setPhase('error', { code: 'unsupported' }); return Promise.reject(new Error('unsupported')); }
    if (caps.permissionsPolicy === false) { setPhase('error', { code: 'policy-blocked' }); return Promise.reject(new Error('policy-blocked')); }
    const active = interruptionActive();
    if (active) { setPhase('interrupted', { reason: active }); return Promise.reject(new Error('interruption-active')); }

    // Inside the gesture: create and unlock the audio context first.
    const Ctx = window.AudioContext || window.webkitAudioContext;
    try { context = new Ctx(); } catch (e) { setPhase('error', { code: 'audio-context' }); return Promise.reject(new Error('audio-context')); }
    try { const r = context.resume(); if (r && r.catch) r.catch(() => {}); } catch (e) {}
    try { if (navigator.audioSession) navigator.audioSession.type = 'play-and-record'; } catch (e) {}
    holdScreen();
    setPhase('starting');

    permissionState().then(state=>{if(myGen===gen) emit({type:'diag',gen,step:'permission',state});});
    const constraints = inputOptions;
    let request;
    try { request = navigator.mediaDevices.getUserMedia(constraints); } catch (e) { request = Promise.reject(e); }
    emit({ type: 'diag', gen: myGen, step: 'getUserMedia-requested' });

    return request.then(async (s) => {
      if (myGen !== gen || phase !== 'starting') {
        // Cancelled while the permission prompt was open.
        stopTracks(s);
        emit({ type: 'diag', gen: myGen, step: 'late-stream-stopped' });
        throw new Error('cancelled');
      }
      stream = s;
      track = s.getAudioTracks()[0] || null;
      emit({ type: 'diag', gen: myGen, step: 'stream', live: !!(track && track.readyState === 'live'), muted: !!(track && track.muted) });
      if (!track || track.readyState !== 'live') { release(); setPhase('error', { code: 'no-track' }); throw new Error('no-track'); }
      watch(myGen);
      if (context.state !== 'running') {
        try { await context.resume(); } catch (e) {}
      }
      if (myGen !== gen) throw new Error('cancelled');
      if (context.state !== 'running') {
        // Safari wants one more tap. Keep the stream; resumeAudio() finishes.
        emit({ type: 'diag', gen: myGen, step: 'context-' + context.state });
        setPhase('needs-gesture');
        throw new Error('needs-gesture');
      }
      await buildGraph(myGen);
      if (myGen !== gen) throw new Error('cancelled');
      return await armWatchdog(myGen);
    }, async (e) => {
      if (myGen !== gen) throw new Error('cancelled');
      const code = errorCode(e);
      const state = code === 'not-allowed' ? await permissionState() : null;
      if (myGen !== gen || phase !== 'starting') throw new Error('cancelled');
      release();
      setPhase('error', { code, permission: state });
      throw new Error(code + (state === 'denied' ? ':blocked' : ''));
    });
  }

  function armWatchdog(myGen) {
    return new Promise((resolve, reject) => {
      if (phase === 'ready') { resolve('ready'); return; }
      const check = () => {
        if (myGen !== gen) { reject(new Error('cancelled')); return; }
        if (phase === 'ready') { resolve('ready'); return; }
        if (phase !== 'starting') { reject(new Error(phase)); return; }
        setTimeout(check, 40);
      };
      watchdog = setTimeout(() => {
        watchdog = null;
        if (myGen !== gen || phase !== 'starting') return;
        const muted = !!(track && track.muted);
        release();
        setPhase('error', { code: muted ? 'muted' : 'no-frames', frames: framesSeen });
      }, WATCHDOG_MS);
      check();
    });
  }

  // The second tap Safari sometimes needs after the permission prompt.
  function resumeAudio(myGen) {
    if (myGen !== gen || phase !== 'needs-gesture' || !context) return Promise.reject(new Error('stale-generation'));
    let r;
    try { r = context.resume(); } catch (e) { r = Promise.reject(e); }
    setPhase('starting');
    return Promise.resolve(r).catch(() => {}).then(async () => {
      if (myGen !== gen) throw new Error('cancelled');
      if (!context || context.state !== 'running') { release(); setPhase('error', { code: 'audio-suspended' }); throw new Error('audio-suspended'); }
      await buildGraph(myGen);
      return await armWatchdog(myGen);
    });
  }

  // A reply has exactly one owner. Neither a successful API return nor a
  // scheduled buffer is proof that playback has started.
  let cancelReply = null, auditionContext = null, tamilNames = [];
  function stopClip() { if (cancelReply) cancelReply(); }
  function voices() {
    try { return window.speechSynthesis.getVoices().filter(v => /^ta([-_]|$)/i.test(v.lang)); }
    catch (_) { return []; }
  }
  function primeVoice(silentMode, preview) {
    if (preview && (!auditionContext || auditionContext.state === 'closed')) {
      try { auditionContext = new (window.AudioContext || window.webkitAudioContext)(); } catch (_) {}
    }
    if (preview && auditionContext) auditionContext.resume().catch(()=>{});
    try { if (navigator.audioSession && !stream) navigator.audioSession.type = silentMode ? 'playback' : 'auto'; } catch (_) {}
    const synth = window.speechSynthesis;
    if (!synth || cancelReply) return;
    const update = () => { tamilNames=voices().map(v=>v.name); };
    update();
    if (!tamilNames.length && synth.addEventListener) synth.addEventListener('voiceschanged',update,{once:true});
    try {
      const u = new SpeechSynthesisUtterance(' ');
      u.volume = 0;
      synth.speak(u);
    } catch (_) {}
  }
  function playReply(text, lang, preferred, bytes, started, preview) {
    stopClip();
    const ctx = preview ? auditionContext : context;
    return new Promise(resolve=>{
      let done=false, playing=false, src, timer, probe, system=false;
      const end = result => {
        if (done) return;
        done=true; clearTimeout(timer); clearInterval(probe);
        cancelReply=null;
        if (src) { src.onended=null; try { src.stop(); src.disconnect(); } catch (_) {} }
        if (system && result!=='ended') { try { window.speechSynthesis.cancel(); } catch (_) {} }
        resolve(result==='ended' && !playing ? 'failed' : result);
      };
      cancelReply=()=>end('cancelled');
      const start = ms => {
        if (done || playing) return;
        playing=true;clearTimeout(timer);
        timer=setTimeout(()=>end('failed'),Math.max(12000,ms+1500));
        started(ms);
      };
      timer=setTimeout(()=>end('failed'),1200);
      if (bytes && bytes.length) {
        if (!ctx || ctx.state!=='running') return end('failed');
        ctx.decodeAudioData(bytes.slice().buffer).then(audio=>{
          if (done) return;
          if (ctx.state!=='running' || !audio.duration ||
              !audio.getChannelData(0).some(x=>Math.abs(x)>.005)) return end('failed');
          const gain=ctx.createGain(), analyser=ctx.createAnalyser();
          src=ctx.createBufferSource(); src.buffer=audio;
          src.connect(gain);gain.connect(analyser);analyser.connect(ctx.destination);
          const at=ctx.currentTime+.05;
          src.onended=()=>end('ended');
          src.start(at);
          probe=setInterval(()=>{
            if(ctx.state!=='running') return end('failed');
            if(ctx.currentTime>=at){clearInterval(probe);start(Math.round(1000*audio.duration));}
          },8);
        }).catch(()=>end('failed'));
        return;
      }
      try {
        const synth=window.speechSynthesis;
        if (!synth || !text) return end('failed');
        const u=new SpeechSynthesisUtterance(text);
        if (lang==='ta-IN') {
          const list=voices();
          const v=list.find(v=>v.name===preferred) || list.find(v=>/^ta[-_]IN$/i.test(v.lang)) || list[0];
          if(!v) return end('failed');
          u.voice=v;
        }
        u.lang=lang;u.rate=.96;
        u.onstart=()=>start(0);u.onend=()=>end('ended');u.onerror=()=>end('failed');
        system=true;synth.cancel();synth.speak(u);
      } catch (_) {end('failed');}
    });
  }
  function closePreview() {
    stopClip();
    if (auditionContext) auditionContext.close().catch(()=>{});
    auditionContext=null;
  }

  let quietUntil=0;
  function ownsAudio(){return !!(adaptive && stream && context);}
  async function cue(bytes,volume) {
    const ctx=context, id=gen;
    if(!ownsAudio() || inSpeech || asleep || cancelReply)return;
    try {
      const audio=await ctx.decodeAudioData(bytes.slice().buffer);
      if(ctx!==context || gen!==id || inSpeech || asleep || cancelReply || ctx.state!=='running') return;
      const src=ctx.createBufferSource(),g=ctx.createGain();
      src.buffer=audio;g.gain.value=volume;src.connect(g);g.connect(ctx.destination);
      quietUntil=now()+audio.duration*1000+150;
      resetSpeech();
      src.onended=()=>{src.disconnect();g.disconnect();};
      src.start();
    }catch(_){}
  }
  function feedback(kind){
    if(!/Android/i.test(navigator.userAgent||'')||!navigator.vibrate)return;
    navigator.vibrate(kind===2?[20,40,20]:kind===1?20:10);
  }

  // Owner-initiated lab only. No persistent history or network traffic.
  let probeId=null, probeState='', probeLast=null, frameGroups=null;
  function probeFrame(at) {
    if (!frameGroups) return;
    if (document.visibilityState!=='visible') {probeLast=null;return;}
    if (probeLast!==null && at>probeLast) {
      const group=frameGroups[probeState] || (frameGroups[probeState]=[]);
      if(group.length<3600) group.push(at-probeLast);
    }
    probeLast=at;
    probeId=window.requestAnimationFrame(probeFrame);
  }
  function finishFrameProbe() {
    if(probeId!==null)window.cancelAnimationFrame(probeId);
    document.removeEventListener('visibilitychange',discardHidden);
    const groups=frameGroups || {};
    frameGroups=null;probeId=probeLast=null;
    return JSON.stringify(groups);
  }
  function discardHidden(){
    if (document.visibilityState!=='visible')finishFrameProbe();
  }
  function frameProbe(state,reset) {
    if(reset) {
      finishFrameProbe();
      if(typeof window.requestAnimationFrame!=='function')return;
      frameGroups=Object.create(null);
      document.addEventListener('visibilitychange',discardHidden);
      probeId=window.requestAnimationFrame(probeFrame);
    }
    probeState=['idle','saved','speaking'].includes(state)?state:'other';
  }
  window.vimoMic = {
    frameProbe,finishFrameProbe,
    ownsAudio, cue, feedback,
    configureCapture, softSleep, primeVoice, playClip: playReply, stopClip, closePreview,
    capabilities() { return JSON.stringify(capabilities()); },
    phase() { return phase; },
    generation() { return gen; },
    start,
    resumeAudio,
    // While VIMO speaks: drop input and forget any half-heard sentence.
    gate(myGen, on) {
      if (myGen !== gen) return;
      gated = !!on;
      resetSpeech();
      emit({ type: 'gate', gen: myGen, on: gated });
    },
    // Live words: expect a link (call right after start, inside the tap),
    // connect it once the bridge gave a ticket, or cancel it (batch).
    expectLive(myGen) { return expectLive(myGen); },
    connectLive(myGen, url, token, setupJson) { return connectLive(myGen, url, token, setupJson); },
    cancelLive(myGen, reason) { cancelLive(myGen, reason); },
    liveState(myGen) { return live && live.gen === myGen ? live.state : 'off'; },
    // A shorter pause ends the sentence once its words already make a full
    // entry (cow and litres); anything else keeps the normal pause.
    endSilence(myGen, ms) {
      if (myGen !== gen || !inSpeech) return;
      const v = Math.round(Number(ms));
      if (!isFinite(v)) return;
      endSilenceMs = Math.max(450, Math.min(END_SILENCE_MS, v));
    },
    stop(myGen, reason) {
      if (myGen !== gen && myGen !== -1) return;
      const was = phase;
      release();
      if (was !== 'idle') setPhase('stopped', { reason: reason || 'stop' });
    },
    // Test hook: what is still held (must be all false after stop).
    held() {
      return JSON.stringify({ stream: !!stream, context: !!context, node: !!node, buffered: speech.length + preroll.length, screen: !!screenLock, live: !!live });
    },
  };

  // Legacy: VIMO once kept downloaded speech models in this browser. They are
  // no longer used or written. This removes them only when the owner asks.
  window.vimoLegacyModels = {
    async list() {
      try {
        const names = await caches.keys();
        return JSON.stringify(names.filter((n) => n === 'vimo-ear-v1' || n === 'transformers-cache'));
      } catch (e) {
        return '[]';
      }
    },
    async remove() {
      let removed = 0;
      try {
        for (const n of ['vimo-ear-v1', 'transformers-cache']) if (await caches.delete(n)) removed++;
      } catch (e) {}
      return removed;
    },
  };
})();
