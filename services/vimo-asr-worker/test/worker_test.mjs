// node services/vimo-asr-worker/test/worker_test.mjs
import assert from 'node:assert/strict';
import {
  handle,
  resetKeyCache,
  resetLimits,
  validWav,
  MAX_BYTES,
  MODEL,
} from '../src/index.js';

const PROJECT = 'my-ranch-sync';
const ORIGIN = 'https://my-ranch-sync.web.app';
const env = (ai) => ({
  FIREBASE_PROJECT: PROJECT,
  ALLOWED_ORIGINS: `${ORIGIN},https://my-ranch-sync.firebaseapp.com`,
  AI: ai,
});

const { publicKey, privateKey } = await crypto.subtle.generateKey(
  { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
  true,
  ['sign', 'verify'],
);
const jwk = await crypto.subtle.exportKey('jwk', publicKey);
const b64u = (bytes) => Buffer.from(bytes).toString('base64url');

async function token(over = {}, kid = 'k1') {
  const now = Math.floor(Date.now() / 1000);
  const header = b64u(JSON.stringify({ alg: 'RS256', kid, typ: 'JWT' }));
  const claims = b64u(
    JSON.stringify({
      iss: `https://securetoken.google.com/${PROJECT}`,
      aud: PROJECT,
      sub: 'uid-1',
      iat: now - 10,
      exp: now + 3000,
      auth_time: now - 100,
      ...over,
    }),
  );
  const sig = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', privateKey, new TextEncoder().encode(`${header}.${claims}`));
  return `${header}.${claims}.${b64u(new Uint8Array(sig))}`;
}

function wav(seconds = 1, { rate = 16000, channels = 1 } = {}) {
  const data = Math.round(rate * seconds) * 2 * channels;
  const b = Buffer.alloc(44 + data);
  b.write('RIFF', 0); b.writeUInt32LE(36 + data, 4); b.write('WAVE', 8);
  b.write('fmt ', 12); b.writeUInt32LE(16, 16); b.writeUInt16LE(1, 20); b.writeUInt16LE(channels, 22);
  b.writeUInt32LE(rate, 24); b.writeUInt32LE(rate * 2 * channels, 28); b.writeUInt16LE(2 * channels, 32);
  b.writeUInt16LE(16, 34); b.write('data', 36); b.writeUInt32LE(data, 40);
  return new Uint8Array(b);
}

const calls = { firestore: [], ai: [] };
let member = { status: 200, fields: { role: { stringValue: 'Admin' } } };
const fetcher = async (url, init = {}) => {
  if (url.startsWith('https://www.googleapis.com/')) {
    return new Response(JSON.stringify({ keys: [{ ...jwk, kid: 'k1', alg: 'RS256', use: 'sig' }] }), {
      headers: { 'Cache-Control': 'public, max-age=20000' },
    });
  }
  if (url.startsWith('https://firestore.googleapis.com/')) {
    calls.firestore.push({ url, auth: init.headers?.Authorization });
    return new Response(JSON.stringify({ fields: member.fields }), { status: member.status });
  }
  throw new Error(`unexpected ${url}`);
};
const ai = {
  run: async (model, input) => {
    calls.ai.push({ model, input });
    if (ai.fail) throw new Error(ai.fail);
    return { text: '  லட்சுமி அஞ்சு லிட்டர்  ' };
  },
};

async function post({ body = wav(), tok, origin = ORIGIN, ranch = 'r1', headers = {} } = {}) {
  const h = { 'Content-Type': 'audio/wav', 'X-Vimo-Ranch': ranch, 'X-Vimo-Locale': 'ta-IN', ...headers };
  if (origin) h.Origin = origin;
  if (tok !== null) h.Authorization = `Bearer ${tok ?? (await token())}`;
  const r = await handle(new Request('https://vimo-asr.example.workers.dev/v1/transcribe', { method: 'POST', headers: h, body }), env(ai), fetcher);
  return { status: r.status, body: await r.json().catch(() => null), headers: r.headers };
}

let passed = 0;
async function check(name, fn) {
  resetKeyCache();
  resetLimits();
  calls.firestore.length = 0;
  calls.ai.length = 0;
  ai.fail = null;
  member = { status: 200, fields: { role: { stringValue: 'Admin' } } };
  await fn();
  passed++;
  console.log(`ok - ${name}`);
}

await check('transcribes for an active member, no-store, CORS for the app', async () => {
  const hints = Buffer.from('லட்சுமி\nKanmani', 'utf8').toString('base64');
  const r = await post({ headers: { 'X-Vimo-Hints': hints } });
  assert.equal(r.status, 200);
  assert.deepEqual(r.body, { schema: 'vimo.asr.v1', text: 'லட்சுமி அஞ்சு லிட்டர்' });
  assert.equal(r.headers.get('Cache-Control'), 'no-store');
  assert.equal(r.headers.get('Access-Control-Allow-Origin'), ORIGIN);
  assert.equal(calls.ai[0].model, MODEL);
  assert.equal(calls.ai[0].input.language, 'ta');
  assert.equal(calls.ai[0].input.initial_prompt, 'லட்சுமி, Kanmani');
  assert.match(calls.firestore[0].url, /ranches\/r1\/members\/uid-1$/);
  assert.match(calls.firestore[0].auth, /^Bearer /);
});

await check('preflight allowed only for the app origins', async () => {
  const ok = await handle(new Request('https://x/v1/transcribe', { method: 'OPTIONS', headers: { Origin: ORIGIN } }), env(ai), fetcher);
  assert.equal(ok.status, 204);
  assert.match(ok.headers.get('Access-Control-Allow-Headers'), /X-Vimo-Hints/);
  assert.match(ok.headers.get('Access-Control-Allow-Headers'), /Cache-Control/);
  const bad = await handle(new Request('https://x/v1/transcribe', { method: 'OPTIONS', headers: { Origin: 'https://evil.example' } }), env(ai), fetcher);
  assert.equal(bad.status, 403);
  assert.equal(bad.headers.get('Access-Control-Allow-Origin'), null);
});

await check('other origins and missing auth are refused before any model call', async () => {
  assert.equal((await post({ origin: 'https://evil.example' })).status, 403);
  assert.equal((await post({ tok: null })).status, 401);
  assert.equal((await post({ ranch: '' })).status, 401);
  assert.equal((await post({ ranch: 'a/b' })).status, 401);
  assert.equal(calls.ai.length, 0);
});

await check('bad tokens are refused', async () => {
  for (const over of [
    { aud: 'other' },
    { iss: 'https://securetoken.google.com/other' },
    { exp: Math.floor(Date.now() / 1000) - 5 },
    { sub: '' },
  ]) {
    assert.equal((await post({ tok: await token(over) })).status, 403, JSON.stringify(over));
  }
  assert.equal((await post({ tok: await token({}, 'unknown') })).status, 403);
  const t = await token();
  assert.equal((await post({ tok: t.slice(0, -4) + 'AAAA' })).status, 403);
  assert.equal((await post({ tok: 'not.a.token' })).status, 403);
  assert.equal(calls.ai.length, 0);
});

await check('non-members and inactive members are refused', async () => {
  member = { status: 403, fields: {} };
  assert.equal((await post()).status, 403);
  member = { status: 200, fields: { active: { booleanValue: false } } };
  assert.equal((await post()).status, 403);
  member = { status: 200, fields: { status: { stringValue: 'removed' } } };
  assert.equal((await post()).status, 403);
  assert.equal(calls.ai.length, 0);
});

await check('audio format and size are enforced', async () => {
  assert.equal(validWav(wav(1)), true);
  assert.equal(validWav(wav(1, { rate: 44100 })), false);
  assert.equal(validWav(wav(1, { channels: 2 })), false);
  assert.equal(validWav(wav(16)), false);
  assert.ok(wav(15).length <= MAX_BYTES);
  assert.equal((await post({ body: new Uint8Array(100) })).status, 400);
  assert.equal((await post({ body: wav(1, { rate: 8000 }) })).status, 400);
  assert.equal(calls.ai.length, 0);
});

await check('per-person limit: 20 a minute', async () => {
  const t = await token();
  for (let i = 0; i < 20; i++) assert.equal((await post({ tok: t })).status, 200);
  const r = await post({ tok: t });
  assert.equal(r.status, 429);
  assert.equal(r.body.error, 'quota');
});

await check('free allocation used up → 429 quota; other failures → 503', async () => {
  ai.fail = '4006: you have used up your daily free allocation of 10,000 neurons';
  assert.equal((await post()).status, 429);
  ai.fail = 'internal';
  const r = await post();
  assert.equal(r.status, 503);
  assert.equal(r.body.error, 'unavailable');
});

await check('health and unknown paths', async () => {
  const h = await handle(new Request('https://x/healthz'), env(ai), fetcher);
  assert.equal(h.status, 200);
  const n = await handle(new Request('https://x/other', { method: 'POST' }), env(ai), fetcher);
  assert.equal(n.status, 404);
});

console.log(`\n${passed}/9 passed`);
