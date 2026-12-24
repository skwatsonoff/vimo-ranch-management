// Browser checks for web/vimo_mic.js in real Chromium with a fake microphone.
// Run: node test/js/vimo_mic_test.cjs   (uses the pre-installed Playwright)
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const { chromium } = require('playwright');

const script = fs.readFileSync(path.join(__dirname, '../../web/vimo_mic.js'), 'utf8');
const page = `<!doctype html><meta charset="utf-8"><body><script>${script}</script>
<script>
  window.log = [];
  window.segments = [];
  window.ev = (j) => window.log.push(JSON.parse(j));
  window.seg = (g, wav, s, utt, live) => window.segments.push({ g, n: wav.length, head: String.fromCharCode(...wav.slice(0, 4)), s, utt, live });
  window.phases = () => window.log.filter((e) => e.type === 'phase').map((e) => e.gen + ':' + e.phase + (e.reason ? '/' + e.reason : '') + (e.code ? '/' + e.code : ''));
  window.go = (g) => vimoMic.start(g, ev, seg).then((r) => r, (e) => 'ERR:' + e.message);
</script>`;

function syntheticWav() {
  const rate = 16000;
  const n = rate * 3;
  const buf = Buffer.alloc(44 + n * 2);
  buf.write('RIFF', 0); buf.writeUInt32LE(36 + n * 2, 4); buf.write('WAVE', 8); buf.write('fmt ', 12);
  buf.writeUInt32LE(16, 16); buf.writeUInt16LE(1, 20); buf.writeUInt16LE(1, 22); buf.writeUInt32LE(rate, 24);
  buf.writeUInt32LE(rate * 2, 28); buf.writeUInt16LE(2, 32); buf.writeUInt16LE(16, 34); buf.write('data', 36); buf.writeUInt32LE(n * 2, 40);
  for (let i = 0; i < n; i++) {
    const t = i / rate;
    const voiced = t < 1.2 ? 0.35 * (Math.sin(2 * Math.PI * 180 * t) + 0.5 * Math.sin(2 * Math.PI * 360 * t)) * (0.6 + 0.4 * Math.sin(2 * Math.PI * 4 * t)) : 0;
    buf.writeInt16LE(Math.round(Math.max(-1, Math.min(1, voiced)) * 32000), 44 + i * 2);
  }
  return buf;
}

const results = [];
async function check(name, fn) {
  try {
    await fn();
    results.push(['PASS', name]);
  } catch (e) {
    results.push(['FAIL', name, e.message]);
  }
}

(async () => {
  const server = http.createServer((_, res) => { res.setHeader('content-type', 'text/html'); res.end(page); });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const url = `http://localhost:${server.address().port}/`;
  // A synthetic "utterance": 1.2 s of voiced tone, then 1.8 s of quiet.
  const os = require('node:os');
  const wavPath = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'vimo-mic-')), 'utterance.wav');
  fs.writeFileSync(wavPath, syntheticWav());
  const browser = await chromium.launch({
    args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream',
      `--use-file-for-fake-audio-capture=${wavPath}`, '--autoplay-policy=no-user-gesture-required'],
  });
  const ctx = await browser.newContext({ permissions: ['microphone'] });
  const fresh = async (init) => {
    const p = await ctx.newPage();
    if (init) await p.addInitScript(init);
    await p.goto(url);
    return p;
  };

  await check('capabilities report a secure, top-level page with AudioWorklet', async () => {
    const p = await fresh();
    const caps = JSON.parse(await p.evaluate(() => vimoMic.capabilities()));
    assert.equal(caps.secure, true);
    assert.equal(caps.topLevel, true);
    assert.equal(caps.mediaDevices, true);
    assert.equal(caps.audioWorklet, true);
    await p.close();
  });

  await check('first tap: ready only after real frames, then a WAV sentence arrives', async () => {
    const p = await fresh();
    const r = await p.evaluate(() => go(1));
    assert.equal(r, 'ready');
    const phases = await p.evaluate(() => phases());
    assert.deepEqual(phases, ['1:starting', '1:ready']);
    const diag = await p.evaluate(() => log.filter((e) => e.type === 'diag').map((e) => e.step));
    assert.ok(diag.includes('getUserMedia-requested') && diag.includes('stream'), diag.join(','));
    // The fake device beeps: speech finder should cut at least one sentence.
    await p.waitForFunction(() => segments.length > 0, null, { timeout: 8000 });
    const s = await p.evaluate(() => segments[0]);
    assert.equal(s.head, 'RIFF');
    assert.equal(s.g, 1);
    // Like a video: the screen is kept on while VIMO AI listens.
    const screen = await p.evaluate(() => log.filter((e) => e.type === 'diag' && String(e.step).startsWith('screen-on')).map((e) => e.step));
    assert.ok(screen.length > 0, 'screen wake lock was requested');
    if (screen.includes('screen-on')) assert.equal(JSON.parse(await p.evaluate(() => vimoMic.held())).screen, true);
    await p.evaluate(() => vimoMic.stop(1, 'test'));
    assert.deepEqual(JSON.parse(await p.evaluate(() => vimoMic.held())), { stream: false, context: false, node: false, buffered: 0, screen: false, live: false });
    await p.close();
  });

  await check('ScriptProcessor fallback works when AudioWorklet is missing', async () => {
    const p = await fresh(() => { delete AudioContext.prototype.audioWorklet; Object.defineProperty(AudioContext.prototype, 'audioWorklet', { get: () => undefined }); });
    assert.equal(await p.evaluate(() => go(1)), 'ready');
    const ready = await p.evaluate(() => log.find((e) => e.phase === 'ready'));
    assert.equal(ready.worklet, false);
    await p.close();
  });

  await check('double tap: the older start is cancelled, one stream is held', async () => {
    const p = await fresh(() => {
      const real = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
      window.tracks = [];
      navigator.mediaDevices.getUserMedia = async (c) => { const s = await real(c); window.tracks.push(s.getAudioTracks()[0]); return s; };
    });
    const [a, b] = await p.evaluate(() => Promise.all([go(1), go(2)]));
    assert.equal(a, 'ERR:cancelled');
    assert.equal(b, 'ready');
    const states = await p.evaluate(() => tracks.map((t) => t.readyState));
    assert.deepEqual(states.sort(), ['ended', 'live']);
    assert.equal(await p.evaluate(() => go(2)), 'ERR:stale-generation');
    await p.close();
  });

  await check('a stream that arrives after Stop is stopped at once', async () => {
    const p = await fresh(() => {
      const real = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
      navigator.mediaDevices.getUserMedia = async (c) => { const s = await real(c); window.late = s.getAudioTracks()[0]; await new Promise((r) => setTimeout(r, 400)); return s; };
    });
    const r = await p.evaluate(async () => { const pr = go(1); setTimeout(() => vimoMic.stop(1, 'user'), 50); return pr; });
    assert.equal(r, 'ERR:cancelled');
    assert.equal(await p.evaluate(() => late.readyState), 'ended');
    const diag = await p.evaluate(() => log.filter((e) => e.step === 'late-stream-stopped').length);
    assert.equal(diag, 1);
    await p.close();
  });

  await check('permission refused: error not-allowed, nothing held', async () => {
    const p = await fresh(() => { navigator.mediaDevices.getUserMedia = () => Promise.reject(new DOMException('no', 'NotAllowedError')); });
    assert.match(await p.evaluate(() => go(1)), /^ERR:not-allowed/);
    assert.deepEqual(await p.evaluate(() => phases()), ['1:starting', '1:error/not-allowed']);
    assert.equal(JSON.parse(await p.evaluate(() => vimoMic.held())).stream, false);
    await p.close();
  });

  await check('microphone busy maps to audio-busy', async () => {
    const p = await fresh(() => { navigator.mediaDevices.getUserMedia = () => Promise.reject(new DOMException('busy', 'NotReadableError')); });
    assert.equal(await p.evaluate(() => go(1)), 'ERR:audio-busy');
    await p.close();
  });

  await check('allowed but muted track: watchdog reports, never "ready"', async () => {
    const p = await fresh(() => {
      const real = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
      navigator.mediaDevices.getUserMedia = async (c) => { const s = await real(c); Object.defineProperty(s.getAudioTracks()[0], 'muted', { get: () => true }); return s; };
    });
    const r = await p.evaluate(() => go(1));
    assert.equal(r, 'ERR:error');
    const phases = await p.evaluate(() => phases());
    assert.deepEqual(phases, ['1:starting', '1:error/muted']);
    assert.equal(JSON.parse(await p.evaluate(() => vimoMic.held())).stream, false);
    await p.close();
  });

  await check('page hidden while listening: interrupted, released, no auto restart', async () => {
    const p = await fresh();
    assert.equal(await p.evaluate(() => go(1)), 'ready');
    await p.evaluate(() => { Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'hidden' }); document.dispatchEvent(new Event('visibilitychange')); });
    assert.deepEqual((await p.evaluate(() => phases())).slice(-1), ['1:interrupted/hidden']);
    assert.deepEqual(JSON.parse(await p.evaluate(() => vimoMic.held())), { stream: false, context: false, node: false, buffered: 0, screen: false, live: false });
    // Still hidden: a new start is refused.
    assert.equal(await p.evaluate(() => go(2)), 'ERR:interruption-active');
    const n = await p.evaluate(() => segments.length);
    await p.waitForTimeout(1200);
    assert.equal(await p.evaluate(() => segments.length), n, 'no audio after interruption');
    await p.close();
  });

  await check('audio session interrupted (call or another app): interrupted', async () => {
    const p = await fresh(() => {
      const s = new EventTarget();
      s.state = 'active';
      s.type = 'auto';
      Object.defineProperty(navigator, 'audioSession', { get: () => s });
    });
    assert.equal(await p.evaluate(() => go(1)), 'ready');
    await p.evaluate(() => { navigator.audioSession.state = 'interrupted'; navigator.audioSession.dispatchEvent(new Event('statechange')); });
    assert.deepEqual((await p.evaluate(() => phases())).slice(-1), ['1:interrupted/audio-session-interrupted']);
    assert.equal(await p.evaluate(() => go(2)), 'ERR:interruption-active');
    await p.evaluate(() => { navigator.audioSession.state = 'active'; });
    assert.equal(await p.evaluate(() => go(3)), 'ready', 'explicit Resume after the interruption ends');
    await p.close();
  });

  await check('track ended or muted mid-capture: interrupted', async () => {
    const p = await fresh(() => {
      const real = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
      navigator.mediaDevices.getUserMedia = async (c) => { const s = await real(c); window.t = s.getAudioTracks()[0]; return s; };
    });
    assert.equal(await p.evaluate(() => go(1)), 'ready');
    await p.evaluate(() => t.dispatchEvent(new Event('mute')));
    assert.deepEqual((await p.evaluate(() => phases())).slice(-1), ['1:interrupted/track-muted']);
    assert.equal(await p.evaluate(() => go(2)), 'ready');
    await p.evaluate(() => t.dispatchEvent(new Event('ended')));
    assert.deepEqual((await p.evaluate(() => phases())).slice(-1), ['2:interrupted/track-ended']);
    await p.close();
  });

  await check('stalled worklet recovers without another permission request', async () => {
    const p = await fresh(() => {
      const real = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
      window.requests = 0;
      navigator.mediaDevices.getUserMedia = (c) => { requests++; return real(c); };
      const Worklet = window.AudioWorkletNode;
      window.AudioWorkletNode = class extends Worklet {
        constructor(...a) { super(...a); window.livePort = this.port; }
      };
    });
    assert.equal(await p.evaluate(() => go(1)), 'ready');
    await p.evaluate(() => { livePort.onmessage = null; log.length = 0; });
    await p.waitForFunction(() => log.some(e => e.step === 'repair-graph'), null, {timeout: 6500});
    await p.waitForFunction(() => log.some(e => e.type === 'level'), null, {timeout: 3500});
    assert.equal(await p.evaluate(() => requests), 1);
    assert.equal(await p.evaluate(() => vimoMic.phase()), 'ready');
    await p.evaluate(() => vimoMic.stop(1));
    await p.close();
  });

  await check('input route change (Bluetooth) interrupts', async () => {
    const p = await fresh();
    assert.equal(await p.evaluate(() => go(1)), 'ready');
    await p.evaluate(() => navigator.mediaDevices.dispatchEvent(new Event('devicechange')));
    assert.deepEqual((await p.evaluate(() => phases())).slice(-1), ['1:interrupted/route-change']);
    await p.close();
  });

  await check('gate while VIMO speaks: no sentences', async () => {
    const p = await fresh();
    assert.equal(await p.evaluate(() => go(1)), 'ready');
    await p.evaluate(() => vimoMic.gate(1, true));
    await p.evaluate(() => { segments.length = 0; });
    await p.waitForTimeout(2500);
    assert.equal(await p.evaluate(() => segments.length), 0);
    await p.evaluate(() => vimoMic.gate(1, false));
    await p.waitForFunction(() => segments.length > 0, null, { timeout: 8000 });
    await p.close();
  });

  await check('suspended audio context asks for one more tap, resumeAudio finishes', async () => {
    const p = await fresh(() => {
      // Simulate Safari: resume() does nothing until a second call.
      const realResume = AudioContext.prototype.resume;
      let calls = 0;
      AudioContext.prototype.resume = function () { calls++; if (calls < 3) return Promise.resolve(); return realResume.call(this); };
      const RealCtx = AudioContext;
      window.AudioContext = function () { const c = new RealCtx(); c.suspend(); return c; };
      window.AudioContext.prototype = RealCtx.prototype;
    });
    assert.equal(await p.evaluate(() => go(1)), 'ERR:needs-gesture');
    assert.equal(await p.evaluate(() => vimoMic.phase()), 'needs-gesture');
    assert.equal(await p.evaluate(() => vimoMic.resumeAudio(1).then((r) => r, (e) => 'ERR:' + e.message)), 'ready');
    await p.close();
  });

  await check('insecure or policy-blocked pages refuse before touching the mic', async () => {
    const p = await fresh(() => {
      document.permissionsPolicy = { allowsFeature: () => false };
      window.calls = 0;
      const real = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
      navigator.mediaDevices.getUserMedia = (c) => { window.calls++; return real(c); };
    });
    assert.equal(await p.evaluate(() => go(1)), 'ERR:policy-blocked');
    assert.equal(await p.evaluate(() => calls), 0);
    await p.close();
  });

  await check('no model or audio is persisted in browser storage', async () => {
    const p = await fresh();
    assert.equal(await p.evaluate(() => go(1)), 'ready');
    await p.waitForFunction(() => segments.length > 0, null, { timeout: 8000 });
    await p.evaluate(() => vimoMic.stop(1));
    const stored = await p.evaluate(async () => ({
      caches: await caches.keys(),
      local: localStorage.length,
      session: sessionStorage.length,
      idb: indexedDB.databases ? (await indexedDB.databases()).length : 0,
    }));
    assert.deepEqual(stored, { caches: [], local: 0, session: 0, idb: 0 });
    await p.close();
  });

  await check('legacy model caches are listed and removed only on request', async () => {
    const p = await fresh();
    await p.evaluate(async () => { await (await caches.open('vimo-ear-v1')).put('/x', new Response('m')); await caches.open('vimo-shell-1'); });
    assert.deepEqual(JSON.parse(await p.evaluate(() => vimoLegacyModels.list())), ['vimo-ear-v1']);
    assert.equal(await p.evaluate(() => vimoLegacyModels.remove()), 1);
    assert.deepEqual(await p.evaluate(() => caches.keys()), ['vimo-shell-1']);
    await p.close();
  });

  // A fake Gemini Live socket (the real protocol shape from
  // https://aistudio.google.com/docs/live-api/live-transcribe): setup first,
  // setupComplete, interim words while audio arrives, final words after
  // audioStreamEnd. `mode` changes its behaviour for the failure checks.
  const fakeLive = (mode) => `(() => {
    window.wsLog = [];
    window.wsMode = ${JSON.stringify(mode || 'normal')};
    class FakeWs {
      constructor(url) {
        this.url = url; this.readyState = 0; this.bufferedAmount = 0; this.sent = [];
        window.ws = this; window.wsLog.push({ open: url });
        if (window.wsMode !== 'never-open') setTimeout(() => { this.readyState = 1; this.onopen && this.onopen({}); }, 30);
      }
      reply(obj) {
        if (this.readyState !== 1) return;
        const bytes = new TextEncoder().encode(JSON.stringify(obj));
        this.onmessage && this.onmessage({ data: bytes.buffer });
      }
      send(text) {
        const m = JSON.parse(text);
        this.sent.push(m);
        if (m.setup) { window.wsLog.push({ setup: m.setup.model }); setTimeout(() => this.reply({ setupComplete: {} }), 40); return; }
        if (m.realtimeInput && m.realtimeInput.audio) {
          const n = this.sent.filter((x) => x.realtimeInput && x.realtimeInput.audio).length;
          if (window.wsMode === 'close-after-audio' && n === 3) {
            setTimeout(() => { this.readyState = 3; this.onclose && this.onclose({ code: 1011 }); }, 0);
            return;
          }
          if (n % 3 === 0) this.reply({ serverContent: { interimInputTranscription: { text: n < 6 ? 'கண்மணி' : 'கண்மணி அஞ்சு' } } });
          return;
        }
        if (m.realtimeInput && m.realtimeInput.audioStreamEnd) {
          if (window.wsMode === 'never-final') return;
          setTimeout(() => {
            this.reply({ serverContent: { inputTranscription: { text: 'கண்மணி அஞ்சு' } } });
            this.reply({ serverContent: { inputTranscription: { text: 'லிட்டர்' } } });
          }, 120);
        }
      }
      close() { this.readyState = 3; window.wsLog.push({ closed: true }); }
    }
    window.WebSocket = FakeWs;
  })()`;
  const URL_OK = 'wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContentConstrained';
  const SETUP = JSON.stringify({ model: 'models/gemini-transcribe-live-1', generationConfig: { responseModalities: ['TEXT'] }, inputAudioTranscription: { languageCodes: [] } });
  const liveEvents = (p) => p.evaluate(() => log.filter((e) => e.type === 'live').map((e) => e.kind + (e.state ? ':' + e.state : '') + (e.text ? ':' + e.text : '')));

  await check('live words: setup first, 40 ms PCM chunks only after setupComplete, partials, then final words', async () => {
    const p = await fresh(fakeLive('normal'));
    await p.evaluate((a) => { window.goLive = () => { const r = go(1); vimoMic.expectLive(1); return r; }; }, null);
    assert.equal(await p.evaluate(() => goLive()), 'ready');
    // The ticket arrives a little later (the bridge round trip).
    await p.waitForTimeout(400);
    assert.equal(await p.evaluate(([u, s]) => vimoMic.connectLive(1, u, 'auth_tokens/abc', s), [URL_OK, SETUP]), true);
    await p.waitForFunction(() => log.some((e) => e.type === 'live' && e.kind === 'final'), null, { timeout: 10000 });
    const ws = await p.evaluate(() => ({ url: ws.url, sent: ws.sent.map((m) => Object.keys(m.realtimeInput || m)[0]),
      chunk: (ws.sent.find((m) => m.realtimeInput && m.realtimeInput.audio) || {}).realtimeInput.audio }));
    assert.ok(ws.url.startsWith(URL_OK + '?access_token=auth_tokens%2Fabc'));
    assert.equal(ws.sent[0], 'setup');
    assert.ok(ws.sent.includes('audio') && ws.sent.includes('audioStreamEnd'));
    assert.equal(ws.chunk.mimeType, 'audio/pcm;rate=16000');
    assert.equal(atob(ws.chunk.data).length, 1280, '40 ms of 16-bit 16 kHz');
    const events = await liveEvents(p);
    assert.deepEqual(events.slice(0, 3), ['state:pending', 'state:connecting', 'state:open']);
    assert.ok(events.some((e) => e.startsWith('partial:கண்மணி')), events.join(','));
    assert.ok(events.includes('final:கண்மணி அஞ்சு லிட்டர்'), events.join(','));
    const seg = await p.evaluate(() => segments[0]);
    assert.equal(seg.live, true, 'the WAV is the clip of a live sentence, not a second transcription');
    assert.equal(seg.utt, 1);
    const diag = await p.evaluate(() => log.filter((e) => e.step === 'live-utt').map((e) => [e.outcome, typeof e.firstPartialMs, typeof e.finalAfterEndMs]));
    assert.deepEqual(diag[0], ['final', 'number', 'number']);
    assert.ok(!JSON.stringify(await p.evaluate(() => log.filter((e) => e.type === 'diag'))).includes('கண்மணி'), 'diagnostics carry no words');
    await p.evaluate(() => vimoMic.stop(1, 'test'));
    const after = await p.evaluate(() => ws.sent.length);
    await p.waitForTimeout(1500);
    assert.equal(await p.evaluate(() => ws.sent.length), after, 'nothing is sent after stop');
    assert.equal(await p.evaluate(() => wsLog.some((e) => e.closed)), true);
    assert.deepEqual(JSON.parse(await p.evaluate(() => vimoMic.held())), { stream: false, context: false, node: false, buffered: 0, screen: false, live: false });
    await p.close();
  });

  await check('live words: no ticket → the waiting sentence goes batch, never both', async () => {
    const p = await fresh(fakeLive('normal'));
    assert.equal(await p.evaluate(() => { const r = go(1); vimoMic.expectLive(1); return r; }), 'ready');
    await p.waitForFunction(() => segments.length > 0, null, { timeout: 8000 });
    await p.evaluate(() => vimoMic.cancelLive(1, 'billing'));
    await p.waitForTimeout(100);
    const events = await liveEvents(p);
    assert.ok(events.includes('unsent') || (await p.evaluate(() => segments[0].live)) === false, events.join(','));
    assert.equal(await p.evaluate(() => typeof window.ws), 'undefined', 'no socket was opened');
    // Later sentences are plain batch.
    await p.waitForFunction(() => segments.length > 1, null, { timeout: 8000 });
    assert.equal(await p.evaluate(() => segments[1].live), false);
    await p.close();
  });

  await check('live words: link drops after audio left → that sentence is lost, later ones batch', async () => {
    const p = await fresh(fakeLive('close-after-audio'));
    assert.equal(await p.evaluate(([u, s]) => { const r = go(1); vimoMic.expectLive(1); vimoMic.connectLive(1, u, 'tok', s); return r; }, [URL_OK, SETUP]), 'ready');
    await p.waitForFunction(() => log.some((e) => e.type === 'live' && e.kind === 'lost'), null, { timeout: 10000 });
    assert.ok((await liveEvents(p)).includes('state:failed'));
    await p.waitForFunction(() => segments.some((s) => s.live === false), null, { timeout: 10000 });
    assert.ok(!(await liveEvents(p)).some((e) => e.startsWith('final')));
    await p.close();
  });

  await check('live words: no final words in time → lost (asked again), never interim used as final', async () => {
    const p = await fresh(fakeLive('never-final'));
    assert.equal(await p.evaluate(([u, s]) => { const r = go(1); vimoMic.expectLive(1); vimoMic.connectLive(1, u, 'tok', s); return r; }, [URL_OK, SETUP]), 'ready');
    await p.waitForFunction(() => log.some((e) => e.type === 'live' && e.kind === 'lost'), null, { timeout: 12000 });
    const events = await liveEvents(p);
    assert.ok(events.some((e) => e.startsWith('partial:')));
    assert.ok(!events.some((e) => e.startsWith('final')));
    assert.ok(events.includes('state:failed'), 'late words cannot leak into the next sentence: batch from now on');
    await p.waitForFunction(() => segments.some((s) => s.live === false), null, { timeout: 10000 });
    await p.close();
  });

  await check('live words: bad ticket URL or setup is refused without opening a socket', async () => {
    const p = await fresh(fakeLive('normal'));
    assert.equal(await p.evaluate(() => { const r = go(1); vimoMic.expectLive(1); return r; }), 'ready');
    assert.equal(await p.evaluate((s) => vimoMic.connectLive(1, 'wss://evil.example.com/ws/x', 'tok', s), SETUP), false);
    assert.equal(await p.evaluate(() => typeof window.ws), 'undefined');
    assert.equal(await p.evaluate(() => vimoMic.liveState(1)), 'failed');
    await p.close();
  });

  await check('live words: while VIMO speaks (gate) nothing is sent and the half sentence is dropped', async () => {
    const p = await fresh(fakeLive('normal'));
    assert.equal(await p.evaluate(([u, s]) => { const r = go(1); vimoMic.expectLive(1); vimoMic.connectLive(1, u, 'tok', s); return r; }, [URL_OK, SETUP]), 'ready');
    await p.waitForFunction(() => log.some((e) => e.type === 'live' && e.state === 'open'), null, { timeout: 5000 });
    await p.evaluate(() => vimoMic.gate(1, true));
    const before = await p.evaluate(() => ws.sent.filter((m) => m.realtimeInput && m.realtimeInput.audio).length);
    await p.waitForTimeout(3500);
    assert.equal(await p.evaluate(() => ws.sent.filter((m) => m.realtimeInput && m.realtimeInput.audio).length), before);
    assert.ok(!(await liveEvents(p)).some((e) => e.startsWith('final') || e === 'lost'));
    await p.close();
  });

  await check('a full entry ends the sentence sooner (endSilence), clamped to a safe pause', async () => {
    const timeOf = async (short) => {
      const p = await fresh();
      await p.evaluate((sh) => {
        window.ev = (j) => { const e = JSON.parse(j); window.log.push(e); if (sh && e.type === 'speech' && e.on) setTimeout(() => vimoMic.endSilence(e.gen, 10), 50); };
      }, short);
      assert.equal(await p.evaluate(() => go(1)), 'ready');
      await p.waitForFunction(() => log.some((e) => e.type === 'speech' && !e.on), null, { timeout: 8000 });
      const ms = await p.evaluate(() => { const on = log.find((e) => e.type === 'speech' && e.on); const off = log.find((e) => e.type === 'speech' && !e.on); return off.t - on.t; });
      await p.close();
      return ms;
    };
    const normal = await timeOf(false);
    const quick = await timeOf(true);
    // Asked for 10 ms, clamped to 450 ms: about 550 ms sooner, not ~990 ms.
    assert.ok(normal - quick > 350 && normal - quick < 800, `normal ${normal} ms, quick ${quick} ms`);
  });

  await check('real Web Audio start, cancel and silence rejection on the original mic graph',async()=>{
    const p=await fresh();
    assert.equal(await p.evaluate(()=>go(1)),'ready');
    const stats=await p.evaluate(async base64=>{
      vimoMic.configureCapture(false);
      const wav=Uint8Array.from(atob(base64),s=>s.charCodeAt(0));
      const silent=wav.slice();silent.fill(0,44);
      const events=[];
      const first=await vimoMic.playClip(silent,()=>events.push('bad'),false);
      const second=await vimoMic.playClip(wav,ms=>{
        events.push(ms);
        vimoMic.stopClip();
      },false);
      navigator.mediaDevices.dispatchEvent(new Event('devicechange'));
      const phase=vimoMic.phase();
      vimoMic.stop(1,'end');
      return [first,second,events,phase];
    },syntheticWav().toString('base64'));
    assert.deepEqual(stats,['failed','cancelled',[3000],'ready']);
    await p.close();
  });
  await check('a recorded reply without sound, or stopped before it began, never counts as spoken',async()=>{
    const p=await fresh();
    assert.equal(await p.evaluate(()=>go(1)),'ready');
    const result=await p.evaluate(async base64=>{
      const heard=[];
      const wav=Uint8Array.from(atob(base64),s=>s.charCodeAt(0));
      const empty=await vimoMic.playClip(new Uint8Array(),()=>heard.push('empty'),false);
      const broken=await vimoMic.playClip(new Uint8Array([1,2,3]),()=>heard.push('broken'),false);
      const late=vimoMic.playClip(wav,()=>heard.push('late'),false);
      vimoMic.stopClip();
      const stopped=await late;
      await new Promise(r=>setTimeout(r,200));
      const phase=vimoMic.phase();
      vimoMic.stop(1,'end');
      const closed=await vimoMic.playClip(wav,()=>heard.push('closed'),false);
      return [empty,broken,stopped,closed,phase,heard];
    },syntheticWav().toString('base64'));
    assert.deepEqual(result,['failed','failed','cancelled','failed','ready',[]]);
    await p.close();
  });
  await browser.close();
  server.close();
  for (const r of results) console.log(r.join(' | '));
  const failed = results.filter((r) => r[0] === 'FAIL').length;
  console.log(`vimo_mic: ${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
})();
