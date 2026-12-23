// VIMO's speaking voice on the web (web/vimo_voice.js), and the microphone
// that must survive it (web/vimo_mic.js).
// Run: node test/js/vimo_voice_test.cjs   (uses the pre-installed Playwright)
//
// Part 1 runs the voice against a pretend speech engine on a virtual clock:
// iPhone Safari's tap rule, lost events, missing voices. Part 2 runs both
// scripts in real Chromium with a fake microphone that is muted by VIMO's
// voice the way Safari on iOS 27.0 to 27.3 does it (WebKit bug 218815).
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');
const vm = require('node:vm');

const read = (name) => fs.readFileSync(path.join(__dirname, '../../web', name), 'utf8');
const voiceCode = read('vimo_voice.js');
const micCode = read('vimo_mic.js');
const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(['PASS', name]); } catch (e) { results.push(['FAIL', name, e.stack]); }
};

// --- part 1 ------------------------------------------------------------------

/// A browser with a pretend speech engine. [how]: vendor, locked (Safari's
/// rule), voices, and what each spoken utterance does.
function browser(how = {}) {
  let time = 0;
  let id = 0;
  const timers = new Map();
  const add = (fn, ms, every) => { timers.set(++id, { fn, at: time + Math.max(0, ms || 0), every }); return id; };
  const document = Object.assign(new EventTarget(), { visibilityState: 'visible' });
  const window = new EventTarget();
  const engine = {
    locked: how.locked === true, gesture: false, asked: [], heard: [], cancels: 0, active: null,
    voices: how.voices || [],
  };
  class Utterance { constructor(text) { this.text = text; this.volume = 1; } }
  const act = how.act || (() => 'speak');
  const synth = {
    paused: false, pending: false,
    get speaking() { return !!engine.active; },
    getVoices: () => engine.voices,
    speak(u) {
      if (engine.gesture) engine.locked = false;
      else if (engine.locked) return; // Safari: dropped without a word
      engine.asked.push(u);
      const what = u.text === '' ? 'hang' : act(u, engine);
      if (what === 'ignore') return;
      if (what.startsWith('error:')) { add(() => u.onerror && u.onerror({ error: what.slice(6) }), 20); return; }
      engine.active = u;
      if (what === 'hang') return;
      const events = what !== 'eventless';
      add(() => { if (engine.active === u) { engine.heard.push(u); if (events && u.onstart) u.onstart(); } }, 60);
      add(() => { if (engine.active === u) { engine.active = null; if (events && u.onend) u.onend(); } }, 60 + u.text.length * 80);
    },
    cancel() {
      engine.cancels++;
      const u = engine.active;
      engine.active = null;
      if (u && u.onerror) u.onerror({ error: 'canceled' });
    },
    resume() {},
  };
  Object.assign(window, { speechSynthesis: synth, SpeechSynthesisUtterance: Utterance });
  vm.runInNewContext(voiceCode, {
    window, document, navigator: { vendor: how.vendor === undefined ? 'Apple Computer, Inc.' : how.vendor },
    performance: { now: () => time }, Event, console,
    setTimeout: (f, ms) => add(f, ms), clearTimeout: (t) => timers.delete(t),
    setInterval: (f, ms) => add(f, ms, ms), clearInterval: (t) => timers.delete(t),
  });
  const calm = async () => { for (let i = 0; i < 6; i++) await Promise.resolve(); };
  return {
    voice: window.vimoVoice, engine, document, window,
    async pass(ms) {
      const until = time + ms;
      for (;;) {
        await calm();
        const next = [...timers].filter(([, t]) => t.at <= until).sort((a, b) => a[1].at - b[1].at || a[0] - b[0])[0];
        if (!next) break;
        const [key, t] = next;
        time = Math.max(time, t.at);
        if (t.every) t.at += t.every; else timers.delete(key);
        t.fn();
      }
      time = until;
      await calm();
    },
    tap(type = 'pointerup') {
      engine.gesture = true;
      document.dispatchEvent(new Event(type));
      engine.gesture = false;
    },
  };
}

const VANI = { name: 'Vani', lang: 'ta-IN', localService: true, voiceURI: 'com.apple.voice.compact.ta-IN.Vani' };
const RISHI = { name: 'Rishi', lang: 'en-IN', localService: true, voiceURI: 'rishi' };
const HELLO = 'மைனாவுக்கு 5 லிட்டர் சேர்த்தேன்.';

/// Speaks and watches: the outcome, when it came, when the voice was heard.
function listen(b, text = HELLO, lang = 'ta-IN', name = '') {
  const r = { outcome: null, started: 0 };
  b.voice.speak(text, lang, name, 1, () => { r.started++; }).then((o) => { r.outcome = o; });
  return r;
}

async function part1() {
  await check('iPhone: without a tap Safari drops the voice; VIMO knows within half a second', async () => {
    const b = browser({ locked: true, voices: [VANI] });
    const r = listen(b);
    await b.pass(700);
    assert.equal(r.outcome, 'blocked');
    assert.equal(r.started, 0, 'the mouth never moves without a voice');
  });

  await check('iPhone: one tap on the voice screen, and the reply seconds later is heard in Tamil', async () => {
    const b = browser({ locked: true, voices: [RISHI, VANI] });
    b.voice.arm();
    b.tap();
    assert.equal(b.engine.locked, false);
    assert.equal(b.engine.asked[0].text, '', 'the unlocking words are empty');
    assert.equal(b.engine.asked[0].volume, 0);
    assert.equal(b.engine.active, null, 'and taken back at once');
    await b.pass(4000); // the permission prompt, the microphone, Gemini
    const r = listen(b);
    await b.pass(6000);
    assert.equal(r.outcome, 'done');
    assert.equal(r.started, 1);
    const said = b.engine.heard.at(-1);
    assert.equal(said.text, HELLO);
    assert.equal(said.lang, 'ta-IN');
    assert.equal(said.voice.name, 'Vani');
    assert.equal(said.volume, 1);
  });

  await check('a refused reply is mended by the next tap', async () => {
    const b = browser({ locked: true });
    b.voice.arm();
    listen(b);
    await b.pass(700);
    b.tap('click');
    const r = listen(b);
    await b.pass(6000);
    assert.equal(r.outcome, 'done');
  });

  await check('taps while VIMO speaks do not cut it off', async () => {
    const b = browser({ locked: true, voices: [VANI] });
    b.voice.arm();
    b.tap();
    const r = listen(b);
    await b.pass(800);
    const cancels = b.engine.cancels;
    b.tap(); b.tap('touchend'); b.tap('click');
    await b.pass(6000);
    assert.equal(b.engine.cancels, cancels);
    assert.equal(r.outcome, 'done');
  });

  await check('no voice list yet: the language alone asks for Tamil', async () => {
    const b = browser({ voices: [] });
    const r = listen(b);
    await b.pass(6000);
    assert.equal(r.outcome, 'done');
    assert.equal(b.engine.heard[0].lang, 'ta-IN');
    assert.equal(b.engine.heard[0].voice, undefined);
  });

  await check('the voice the owner chose is used; Tamil is never read by an English voice', async () => {
    const other = { name: 'Valluvar', lang: 'ta_IN', localService: true };
    const b = browser({ voices: [RISHI, VANI, other] });
    listen(b, HELLO, 'ta-IN', 'Valluvar');
    await b.pass(6000);
    assert.equal(b.engine.heard[0].voice.name, 'Valluvar');
    listen(b, HELLO, 'ta-IN', 'Rishi');
    await b.pass(6000);
    assert.equal(b.engine.heard[1].voice.name, 'Vani');
  });

  await check('lost start and end events: the reply still starts and ends', async () => {
    const b = browser({ voices: [VANI], act: () => 'eventless' });
    const r = listen(b);
    await b.pass(1200);
    assert.equal(r.started, 1);
    assert.equal(r.outcome, null);
    await b.pass(2500);
    assert.equal(r.outcome, 'done');
  });

  await check('a voice that needs the internet fails: the phone\'s own choice is tried once', async () => {
    const b = browser({ voices: [VANI], act: (u) => (u.voice ? 'error:network' : 'speak') });
    const r = listen(b);
    await b.pass(6000);
    assert.equal(r.outcome, 'done');
    assert.equal(b.engine.asked.length, 2);
  });

  await check('no Tamil speech at all: failed after two tries, never a hang', async () => {
    const b = browser({ vendor: 'Google Inc.', act: () => 'error:language-unavailable' });
    const r = listen(b);
    await b.pass(1000);
    assert.equal(r.outcome, 'failed:language-unavailable');
    assert.equal(b.engine.asked.length, 2);
    assert.equal(r.started, 0);
  });

  await check('an engine that never answers: given up in seconds, queue left clean', async () => {
    const b = browser({ vendor: 'Google Inc.', act: () => 'hang' });
    // Chrome says "speaking" for a stuck voice: treated as speech, then ended.
    const r = listen(b, 'ம்ம்?');
    await b.pass(6500);
    assert.equal(r.outcome, 'done');
    assert.equal(b.engine.active, null);
  });

  await check('only the newest reply is spoken; stop ends it at once', async () => {
    const b = browser({ voices: [VANI] });
    const first = listen(b, 'முதல் பதில் கொஞ்சம் நீளமாக இருக்கிறது');
    await b.pass(600);
    const second = listen(b, 'ரெண்டாவது பதில்');
    await b.pass(300);
    assert.equal(first.outcome, 'stopped');
    assert.equal(second.started, 1);
    b.voice.stop();
    await b.pass(10);
    assert.equal(second.outcome, 'stopped');
    assert.equal(b.engine.active, null);
  });

  await check('a hidden page is silent, and closing the screen lets go of its taps', async () => {
    const b = browser({ locked: true, voices: [VANI] });
    b.voice.arm();
    b.tap();
    const r = listen(b);
    await b.pass(500);
    b.document.visibilityState = 'hidden';
    b.document.dispatchEvent(new Event('visibilitychange'));
    await b.pass(10);
    assert.equal(r.outcome, 'stopped');
    b.voice.disarm();
    b.document.visibilityState = 'visible';
    b.engine.locked = true;
    b.tap();
    assert.equal(b.engine.locked, true, 'no speech is touched outside a voice screen');
  });

  await check('Chrome needs no unlocking: a tap asks nothing of the engine', async () => {
    const b = browser({ vendor: 'Google Inc.' });
    b.voice.arm();
    b.tap();
    assert.equal(b.engine.asked.length, 0);
  });

  await check('recent(): true while speaking and just after, then false', async () => {
    const b = browser({ voices: [VANI] });
    assert.equal(b.voice.recent(2600), false);
    listen(b, 'சரி.');
    assert.equal(b.voice.recent(0), true);
    await b.pass(1500);
    assert.equal(b.voice.recent(2600), true);
    await b.pass(3000);
    assert.equal(b.voice.recent(2600), false);
  });
}

// --- part 2 ------------------------------------------------------------------

/// In the page: a speech engine whose voice takes the microphone, as told by
/// window.iosMute ('mute' | 'context' | 'none'), [muteAfter] ms after it starts.
function pretendPhone() {
  window.iosMute = 'mute';
  window.muteAfter = 700;
  window.inputs = [];
  const real = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
  navigator.mediaDevices.getUserMedia = async (c) => {
    if (window.refuse) throw new DOMException('no', window.refuse);
    const s = await real(c);
    const t = s.getAudioTracks()[0];
    let muted = false;
    Object.defineProperty(t, 'muted', { get: () => muted });
    t.takeAway = () => { muted = true; t.dispatchEvent(new Event('mute')); };
    window.inputs.push(t);
    return s;
  };
  const RealContext = window.AudioContext;
  window.contexts = [];
  window.AudioContext = class extends RealContext { constructor(...a) { super(...a); window.contexts.push(this); } };
  let active = null;
  const synth = {
    paused: false, pending: false, get speaking() { return !!active; }, getVoices: () => [], resume() {},
    cancel() { const u = active; active = null; if (u && u.onerror) u.onerror({ error: 'canceled' }); },
    speak(u) {
      if (!u.text) return;
      active = u;
      setTimeout(() => u.onstart && u.onstart(), 30);
      setTimeout(() => {
        if (window.iosMute === 'mute') window.inputs.at(-1).takeAway();
        if (window.iosMute === 'context') window.contexts.at(-1).suspend();
      }, window.muteAfter);
      setTimeout(() => { if (active === u) { active = null; if (u.onend) u.onend(); } }, u.text.length * 60);
    },
  };
  Object.defineProperty(window, 'speechSynthesis', { value: synth });
  window.SpeechSynthesisUtterance = class { constructor(t) { this.text = t; } };
  window.log = [];
  window.segments = [];
  window.go = (gen) => vimoMic.start(gen, (j) => log.push(JSON.parse(j)), (g, wav, sec) => segments.push(sec)).catch((e) => 'ERR:' + e.message);
  // One VIMO turn exactly as the app does it: gate, speak, a breath, open.
  window.reply = async (text) => {
    vimoMic.gate(1, true);
    const outcome = await vimoVoice.speak(text, 'ta-IN', '', 1, null);
    await new Promise((r) => setTimeout(r, 200));
    vimoMic.gate(1, false);
    return outcome;
  };
  window.phases = () => log.filter((e) => e.type === 'phase').map((e) => e.phase + (e.reason ? ':' + e.reason : ''));
}

function sentence() {
  const rate = 16000, n = rate * 3, wav = Buffer.alloc(44 + n * 2);
  wav.write('RIFF', 0); wav.writeUInt32LE(36 + n * 2, 4); wav.write('WAVEfmt ', 8);
  wav.writeUInt32LE(16, 16); wav.writeUInt16LE(1, 20); wav.writeUInt16LE(1, 22); wav.writeUInt32LE(rate, 24);
  wav.writeUInt32LE(rate * 2, 28); wav.writeUInt16LE(2, 32); wav.writeUInt16LE(16, 34);
  wav.write('data', 36); wav.writeUInt32LE(n * 2, 40);
  for (let i = 0; i < rate * 1.2; i++) {
    const t = i / rate;
    wav.writeInt16LE(Math.round(11000 * Math.sin(2 * Math.PI * 180 * t) * (.6 + .4 * Math.sin(8 * Math.PI * t))), 44 + i * 2);
  }
  return wav;
}

async function part2() {
  const { chromium } = require('playwright');
  const page = `<!doctype html><meta charset="utf-8"><script>(${pretendPhone})()</script><script>${micCode}</script><script>${voiceCode}</script>`;
  const server = http.createServer((_, res) => { res.setHeader('content-type', 'text/html'); res.end(page); });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  // Somebody says a sentence of 1.2 s every 3 s.
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'vimo-voice-'));
  const talk = path.join(dir, 'talk.wav');
  fs.writeFileSync(talk, sentence());
  const chrome = await chromium.launch({ args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream', `--use-file-for-fake-audio-capture=${talk}`] });
  const ctx = await chrome.newContext({ permissions: ['microphone'] });
  const open = async () => {
    const p = await ctx.newPage();
    await p.goto(`http://localhost:${server.address().port}/`);
    assert.equal(await p.evaluate(() => go(1)), 'ready');
    return p;
  };
  const recovered = (p, n = 1) => p.waitForFunction((k) => phases().filter((x) => x === 'recovered').length >= k, n, { timeout: 6000 });
  const hears = async (p) => {
    const before = await p.evaluate(() => segments.length);
    await p.waitForFunction((n) => segments.length > n, before, { timeout: 9000 });
  };

  await Promise.all([
    check('iOS 27: VIMO\'s voice mutes the mic for good; it is opened again and hears the next sentence', async () => {
      const p = await open();
      assert.equal(await p.evaluate(() => reply('மைனாவுக்கு 5 லிட்டர் சேர்த்தேன்.')), 'done');
      await recovered(p);
      assert.deepEqual(await p.evaluate(() => phases()), ['starting', 'ready', 'recovering:track-muted', 'recovered']);
      assert.deepEqual(await p.evaluate(() => inputs.map((t) => t.readyState)), ['ended', 'live'], 'one microphone at a time');
      await hears(p);
      // And again on the next turn, for as long as the owner milks.
      await p.evaluate(() => reply('பொன்னிக்கு எத்தனை லிட்டர்?'));
      await recovered(p, 2);
      await hears(p);
      assert.equal(await p.evaluate(() => vimoMic.phase()), 'ready');
      await p.evaluate(() => vimoMic.stop(1, 'test'));
      assert.deepEqual(await p.evaluate(() => inputs.map((t) => t.readyState)), ['ended', 'ended', 'ended']);
      await p.close();
    }),
    check('a short "ம்ம்?": the mute arrives after listening began, and is mended too', async () => {
      const p = await open();
      await p.evaluate(() => { muteAfter = 900; return reply('ம்ம்?'); });
      assert.ok(!(await p.evaluate(() => phases())).includes('recovering:track-muted'), 'not muted yet');
      await recovered(p);
      await hears(p);
      await p.close();
    }),
    check('VIMO\'s voice stops the audio context: the microphone comes back with a running one', async () => {
      const p = await open();
      await p.evaluate(() => { iosMute = 'context'; return reply('மைனாவுக்கு 5 லிட்டர் சேர்த்தேன்.'); });
      await recovered(p);
      await hears(p);
      await p.close();
    }),
    check('phones without the fault keep one microphone from start to end', async () => {
      const p = await open();
      await p.evaluate(() => { iosMute = 'none'; return reply('மைனாவுக்கு 5 லிட்டர் சேர்த்தேன்.'); });
      await hears(p);
      assert.deepEqual(await p.evaluate(() => phases()), ['starting', 'ready']);
      assert.equal(await p.evaluate(() => inputs.length), 1);
      await p.close();
    }),
    check('the browser will not give the mic back: interrupted, everything released, one tap needed', async () => {
      const p = await open();
      await p.evaluate(() => { window.refuse = 'NotAllowedError'; return reply('மைனாவுக்கு 5 லிட்டர் சேர்த்தேன்.'); });
      await p.waitForFunction(() => phases().at(-1) === 'interrupted:reopen-NotAllowedError', null, { timeout: 4000 });
      assert.equal(JSON.parse(await p.evaluate(() => vimoMic.held())).stream, false);
      await p.close();
    }),
    check('stop while the mic is coming back: the late microphone is closed', async () => {
      const p = await open();
      await p.evaluate(async () => {
        const now = navigator.mediaDevices.getUserMedia;
        navigator.mediaDevices.getUserMedia = async (c) => { const s = await now(c); await new Promise((r) => setTimeout(r, 500)); return s; };
        await reply('சரி, விட்டுட்டேன். சொல்லுங்க');
        vimoMic.stop(1, 'user');
      });
      await p.waitForTimeout(900);
      assert.deepEqual(await p.evaluate(() => inputs.map((t) => t.readyState)), ['ended', 'ended']);
      assert.equal(await p.evaluate(() => phases().at(-1)), 'stopped:user');
      await p.close();
    }),
    check('a real interruption, with VIMO silent, still stops at once', async () => {
      const p = await open();
      await p.evaluate(() => inputs[0].takeAway());
      assert.equal(await p.evaluate(() => phases().at(-1)), 'interrupted:track-muted');
      await p.close();
    }),
    check('the page hidden while VIMO speaks: voice and microphone both stop', async () => {
      const p = await open();
      const state = await p.evaluate(async () => {
        vimoVoice.arm();
        const turn = vimoVoice.speak('மைனாவுக்கு 5 லிட்டர் சேர்த்தேன்.', 'ta-IN', '', 1, null);
        await new Promise((r) => setTimeout(r, 300));
        Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'hidden' });
        document.dispatchEvent(new Event('visibilitychange'));
        return [await turn, phases().at(-1), speechSynthesis.speaking];
      });
      assert.deepEqual(state, ['stopped', 'interrupted:hidden', false]);
      await p.close();
    }),
  ]);
  await chrome.close();
  server.close();
  fs.rmSync(dir, { recursive: true, force: true });
}

(async () => {
  await part1();
  await part2();
  for (const r of results) console.log(r.join(' | '));
  const failed = results.filter((r) => r[0] === 'FAIL').length;
  console.log(`vimo_voice: ${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(1); });
