// VIMO's speaking voice on the web: the phone's own Tamil voice through the
// browser's speechSynthesis, made dependable. No audio or text leaves this
// file, nothing is downloaded, and it runs only while a voice screen is open.
//
// What it takes care of (each one used to leave VIMO silent):
// * iPhone Safari drops speech, without any error, until one speak() call was
//   made inside a tap. The reply comes long after the tap, so unlock() makes
//   that call (empty, silent) inside the gesture itself.
// * A reply always ends: speak() resolves with one word, whatever the browser
//   does. 'done', 'stopped' (replaced or stopped), 'blocked' (needs a tap),
//   or 'failed:<why>'. Browsers lose start and end events; the engine's own
//   state is watched as well.
// * The Tamil voice list often arrives late. The language is always set, so
//   the phone picks its Tamil voice even before the list is there.
// * Words queued straight after cancel() can be lost: a short wait first.
//
// web/vimo_mic.js asks recent(): on some iOS versions VIMO's own voice takes
// the microphone away, and that must not look like a phone call.
(function () {
  'use strict';

  const POLL_MS = 100;
  const SETTLE_MS = 90;        // after cancel(), before the next words
  const DROPPED_MS = 420;      // nothing speaking or queued by now: refused
  const LOST_START_MS = 900;   // speaking, but no start event came
  const START_MS = 3000;       // asked, and still no voice: try once more
  const QUIET_POLLS = 3;       // silent this often in a row: it has ended
  const MAX_MS = 26000;

  const synth = window.speechSynthesis;
  const Utterance = window.SpeechSynthesisUtterance;
  const usable = !!(synth && typeof synth.speak === 'function' && typeof Utterance === 'function');
  // Every browser on iPhone and iPad is Safari inside.
  const apple = /^Apple/.test(navigator.vendor || '');
  const GESTURES = ['pointerup', 'touchend', 'click', 'keydown'];

  let current = null;          // the reply being asked for or spoken
  let heard = false;           // a real reply was heard on this page
  let armed = 0;               // voice screens open now
  let lastAt = -1e9;           // when VIMO last spoke
  let cancelledAt = -1e9;

  function now() { return performance.now(); }
  function busy() { return !!(synth.speaking || synth.pending); }

  function hush() {
    cancelledAt = now();
    try { synth.cancel(); } catch (e) { /* nothing was speaking */ }
  }

  // Call inside a tap. Safari lifts its rule at once; the empty words are
  // taken back before they reach the speaker.
  function unlock() {
    if (!usable) return false;
    try { synth.getVoices(); } catch (e) { /* the list may come later */ }
    if (!apple || heard || current) return true;
    try {
      const u = new Utterance('');
      u.volume = 0;
      synth.speak(u);
      hush();
    } catch (e) { return false; }
    return true;
  }

  function onHide() { if (document.visibilityState !== 'visible') stop(); }

  // While a voice screen is open, any tap on it unlocks the voice.
  function arm() {
    if (++armed !== 1) return;
    for (const g of GESTURES) document.addEventListener(g, unlock, { capture: true, passive: true });
    document.addEventListener('visibilitychange', onHide);
    window.addEventListener('pagehide', stop);
    if (usable) try { synth.getVoices(); } catch (e) { /* later */ }
  }

  function disarm() {
    if (!armed || --armed) return;
    for (const g of GESTURES) document.removeEventListener(g, unlock, { capture: true });
    document.removeEventListener('visibilitychange', onHide);
    window.removeEventListener('pagehide', stop);
    stop();
  }

  function tag(lang) { return String(lang || '').toLowerCase().replace(/_/g, '-'); }

  function list() {
    if (!usable) return [];
    try { return Array.from(synth.getVoices() || []); } catch (e) { return []; }
  }

  function pick(lang, name) {
    const want = tag(lang);
    const same = list().filter((v) => tag(v.lang) === want || tag(v.lang).split('-')[0] === want.split('-')[0]);
    return same.find((v) => name && v.name === name) ||
      same.find((v) => tag(v.lang) === want && v.localService) ||
      same.find((v) => tag(v.lang) === want) || same[0] || null;
  }

  function finish(job, outcome) {
    if (!job || job.over) return;
    job.over = true;
    clearInterval(job.poll);
    clearTimeout(job.wait);
    if (job.started) lastAt = now();
    if (current === job) current = null;
    job.resolve(outcome);
  }

  function started(job) {
    if (job.over || job.started) return;
    job.started = true;
    job.startedAt = now();
    heard = true;
    try { if (typeof job.onStart === 'function') job.onStart(); } catch (e) { /* the voice goes on */ }
  }

  // Not heard: once more with fresh words (and the phone's own choice of
  // voice, in case the chosen one needs the internet), then give up.
  function again(job, outcome) {
    if (job.over) return;
    clearInterval(job.poll);
    job.utterance = null; // its cancel event is not news
    if (job.tries >= 2) {
      finish(job, outcome);
      hush();
      return;
    }
    job.plain = true;
    begin(job);
  }

  function begin(job) {
    if (busy()) hush();
    const wait = Math.max(0, SETTLE_MS - (now() - cancelledAt));
    job.wait = setTimeout(() => { if (!job.over) utter(job); }, wait);
  }

  function utter(job) {
    job.tries++;
    const u = new Utterance(job.text);
    // Kept on the job: Safari and Chrome forget events of a collected one.
    job.utterance = u;
    u.lang = job.lang;
    const voice = job.plain ? null : pick(job.lang, job.voice);
    if (voice) u.voice = voice;
    u.rate = job.rate;
    u.pitch = 1;
    u.volume = 1;
    const mine = () => !job.over && job.utterance === u;
    u.onstart = () => { if (mine()) started(job); };
    u.onboundary = () => { if (mine()) started(job); };
    u.onend = () => {
      if (!mine()) return;
      if (job.started || job.seen) finish(job, 'done');
      else again(job, 'failed:silent');
    };
    u.onerror = (e) => {
      if (!mine()) return;
      const code = (e && e.error) || 'error';
      if (code === 'not-allowed') { heard = false; finish(job, 'blocked'); return; }
      if (job.started) { finish(job, 'stopped'); return; }
      again(job, 'failed:' + code);
    };
    const asked = now();
    let quiet = 0;
    job.seen = false;
    try {
      if (synth.paused && typeof synth.resume === 'function') synth.resume();
      synth.speak(u);
    } catch (e) {
      again(job, 'failed:' + ((e && e.name) || 'error'));
      return;
    }
    job.poll = setInterval(() => {
      if (!mine()) return;
      const age = now() - asked;
      if (synth.speaking) job.seen = true;
      if (!job.started) {
        if (synth.speaking && age > LOST_START_MS) started(job);
        else if (!busy() && !job.seen && age > DROPPED_MS) {
          // Refused without a word: Safari still waits for a tap.
          heard = false;
          finish(job, apple ? 'blocked' : 'failed:dropped');
        } else if (age > START_MS) again(job, 'failed:no-start');
        return;
      }
      lastAt = now();
      quiet = busy() ? 0 : quiet + 1;
      if (quiet >= QUIET_POLLS) { finish(job, 'done'); return; }
      if (now() - job.startedAt > job.limit) {
        finish(job, 'done');
        hush();
      }
    }, POLL_MS);
  }

  // Speaks [text]; only the newest reply is ever spoken. onStart is called
  // when the voice is really heard.
  function speak(text, lang, voice, rate, onStart) {
    const words = String(text || '').trim();
    if (current) { finish(current, 'stopped'); hush(); }
    if (!usable) return Promise.resolve('failed:unsupported');
    if (!words) return Promise.resolve('done');
    if (document.visibilityState !== 'visible') return Promise.resolve('stopped');
    const speed = Math.min(1.6, Math.max(.5, Number(rate) || 1));
    return new Promise((resolve) => {
      const job = {
        text: words, lang: lang || 'ta-IN', voice: voice || '', rate: speed, onStart, resolve,
        tries: 0, started: false, seen: false, over: false, plain: false, poll: 0, wait: 0,
        limit: Math.min(MAX_MS, 4000 + words.length * 160 / speed),
      };
      current = job;
      begin(job);
    });
  }

  function stop() {
    if (!usable) return;
    const job = current;
    if (job) finish(job, 'stopped');
    if (job || busy()) hush();
  }

  // The voices, waiting up to [ms] for a list that is still loading.
  async function voices(ms) {
    const until = now() + Math.min(3000, Math.max(0, Number(ms) || 0));
    let found = list();
    while (!found.length && now() < until) {
      await new Promise((r) => setTimeout(r, 60));
      found = list();
    }
    return JSON.stringify(found.map((v) => ({
      name: v.name, locale: v.lang, identifier: v.voiceURI, network_required: v.localService === false,
    })));
  }

  window.vimoVoice = {
    usable,
    apple,
    arm,
    disarm,
    unlock,
    speak,
    stop,
    voices,
    // VIMO is speaking, about to, or spoke less than [ms] ago.
    recent(ms) { return !!current || now() - lastAt < (Number(ms) || 0); },
  };
})();
