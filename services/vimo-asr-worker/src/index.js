// VIMO speech-to-text on Cloudflare Workers AI (Workers Free plan).
//
// Same contract as services/vimo-asr (POST /v1/transcribe → vimo.asr.v1),
// so the app needs only VIMO_ASR_URL.
//
// * Auth: the Firebase ID token is verified here (Google's public keys,
//   issuer, audience, expiry). Ranch membership is read from Firestore with
//   the caller's own token, so Firestore rules decide.
// * Privacy: audio stays in memory for this request only. Nothing is logged,
//   stored or cached. Replies carry Cache-Control: no-store. Workers AI states
//   zero data retention and no training on customer content.
// * Cost: Workers Free plan only. Over the daily free allocation, Workers AI
//   returns an error (no billing); the app then says "try later" and offers
//   Manual Entry.

export const SCHEMA = 'vimo.asr.v1';
export const MODEL = '@cf/openai/whisper-large-v3-turbo';
export const RATE = 16000;
export const MAX_SECONDS = 15;
export const MAX_BYTES = 44 + RATE * 2 * MAX_SECONDS;
export const PER_PERSON_PER_MINUTE = 20;
const JWKS_URL =
  'https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com';
const NO_STORE = { 'Cache-Control': 'no-store', Pragma: 'no-cache' };

// ---- CORS -----------------------------------------------------------------

function allowedOrigin(request, env) {
  const origin = request.headers.get('Origin') || '';
  const list = String(env.ALLOWED_ORIGINS || '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);
  return list.includes(origin) ? origin : null;
}

function cors(origin) {
  if (!origin) return {};
  return {
    'Access-Control-Allow-Origin': origin,
    'Access-Control-Allow-Methods': 'POST, GET, OPTIONS',
    'Access-Control-Allow-Headers':
      'Authorization, Content-Type, Cache-Control, X-Vimo-Ranch, X-Vimo-Locale, X-Vimo-Hints',
    'Access-Control-Max-Age': '600',
    Vary: 'Origin',
  };
}

function json(body, status, origin) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json', ...NO_STORE, ...cors(origin) },
  });
}

// ---- Firebase ID token ----------------------------------------------------

const b64urlBytes = (s) => {
  const bin = atob(s.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((s.length + 3) % 4));
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
};
const b64urlJson = (s) => JSON.parse(new TextDecoder().decode(b64urlBytes(s)));

let jwksCache = { keys: null, until: 0 };

async function googleKeys(fetcher, now) {
  if (jwksCache.keys && now < jwksCache.until) return jwksCache.keys;
  const reply = await fetcher(JWKS_URL);
  if (!reply.ok) throw new Error('jwks');
  const body = await reply.json();
  const maxAge = /max-age=(\d+)/.exec(reply.headers.get('Cache-Control') || '');
  const keys = {};
  for (const k of body.keys || []) {
    if (k.kty === 'RSA' && k.kid) {
      keys[k.kid] = await crypto.subtle.importKey(
        'jwk',
        { kty: 'RSA', n: k.n, e: k.e, alg: 'RS256', ext: true },
        { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
        false,
        ['verify'],
      );
    }
  }
  jwksCache = { keys, until: now + Math.min(Number(maxAge?.[1] || 3600), 21600) * 1000 };
  return keys;
}

export function resetKeyCache() {
  jwksCache = { keys: null, until: 0 };
}

/** Returns the uid, or null. */
export async function verifyIdToken(token, project, fetcher, now = Date.now()) {
  try {
    const parts = token.split('.');
    if (parts.length !== 3) return null;
    const header = b64urlJson(parts[0]);
    const claims = b64urlJson(parts[1]);
    if (header.alg !== 'RS256' || typeof header.kid !== 'string') return null;
    const keys = await googleKeys(fetcher, now);
    const key = keys[header.kid];
    if (!key) return null;
    const ok = await crypto.subtle.verify(
      'RSASSA-PKCS1-v1_5',
      key,
      b64urlBytes(parts[2]),
      new TextEncoder().encode(`${parts[0]}.${parts[1]}`),
    );
    if (!ok) return null;
    const t = Math.floor(now / 1000);
    if (claims.aud !== project) return null;
    if (claims.iss !== `https://securetoken.google.com/${project}`) return null;
    if (typeof claims.exp !== 'number' || claims.exp <= t) return null;
    if (typeof claims.iat !== 'number' || claims.iat > t + 300) return null;
    if (typeof claims.auth_time === 'number' && claims.auth_time > t + 300) return null;
    if (typeof claims.sub !== 'string' || !claims.sub || claims.sub.length > 128) return null;
    return claims.sub;
  } catch {
    return null;
  }
}

/** Reads the member document with the caller's own token. */
export async function isActiveMember(token, project, ranch, uid, fetcher) {
  const url =
    `https://firestore.googleapis.com/v1/projects/${project}/databases/(default)` +
    `/documents/ranches/${encodeURIComponent(ranch)}/members/${encodeURIComponent(uid)}`;
  try {
    const reply = await fetcher(url, { headers: { Authorization: `Bearer ${token}` } });
    if (reply.status !== 200) return false;
    const fields = (await reply.json()).fields || {};
    if (fields.active?.booleanValue === false) return false;
    if ((fields.status?.stringValue ?? 'active') !== 'active') return false;
    return true;
  } catch {
    return false;
  }
}

// ---- Audio ------------------------------------------------------------------

/** Checks a 16 kHz mono 16-bit PCM WAV. Returns true or false. */
export function validWav(bytes) {
  if (bytes.length < 44 || bytes.length > MAX_BYTES) return false;
  const tag = (o) => String.fromCharCode(bytes[o], bytes[o + 1], bytes[o + 2], bytes[o + 3]);
  if (tag(0) !== 'RIFF' || tag(8) !== 'WAVE') return false;
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  let o = 12;
  while (o + 8 <= bytes.length) {
    const size = view.getUint32(o + 4, true);
    if (tag(o) === 'fmt ') {
      if (size < 16 || o + 8 + 16 > bytes.length) return false;
      const format = view.getUint16(o + 8, true);
      const channels = view.getUint16(o + 10, true);
      const rate = view.getUint32(o + 12, true);
      const bits = view.getUint16(o + 22, true);
      return format === 1 && channels === 1 && rate === RATE && bits === 16;
    }
    o += 8 + size + (size & 1);
  }
  return false;
}

function base64(bytes) {
  let bin = '';
  for (let i = 0; i < bytes.length; i += 0x8000) {
    bin += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
  }
  return btoa(bin);
}

function hintsFrom(header) {
  if (!header || header.length > 4000) return [];
  try {
    return new TextDecoder()
      .decode(b64urlBytes(header.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')))
      .split('\n')
      .map((h) => h.trim())
      .filter((h) => h && h.length <= 40)
      .slice(0, 40);
  } catch {
    return [];
  }
}

// ---- Rate limit (best effort, per isolate) -----------------------------------

const seen = new Map();
export function allow(uid, now = Date.now()) {
  const recent = (seen.get(uid) || []).filter((t) => now - t < 60000);
  if (recent.length >= PER_PERSON_PER_MINUTE) {
    seen.set(uid, recent);
    return false;
  }
  recent.push(now);
  seen.set(uid, recent);
  if (seen.size > 5000) seen.clear();
  return true;
}
export function resetLimits() {
  seen.clear();
}

// ---- Handler ------------------------------------------------------------------

export async function handle(request, env, fetcher = fetch) {
  const origin = allowedOrigin(request, env);
  const url = new URL(request.url);
  if (request.method === 'OPTIONS') {
    return new Response(null, { status: origin ? 204 : 403, headers: { ...NO_STORE, ...cors(origin) } });
  }
  if (request.method === 'GET' && url.pathname === '/healthz') {
    return json({ ok: true }, 200, origin);
  }
  if (request.method !== 'POST' || url.pathname !== '/v1/transcribe') {
    return json({ error: 'not_found' }, 404, origin);
  }
  if (!origin) return json({ error: 'origin' }, 403, null);

  const project = env.FIREBASE_PROJECT;
  const auth = request.headers.get('Authorization') || '';
  const ranch = request.headers.get('X-Vimo-Ranch') || '';
  if (!project || !auth.startsWith('Bearer ') || !ranch || ranch.length > 80 || ranch.includes('/')) {
    return json({ error: 'access' }, 401, origin);
  }
  const token = auth.slice(7);
  const uid = await verifyIdToken(token, project, fetcher);
  if (!uid || !(await isActiveMember(token, project, ranch, uid, fetcher))) {
    return json({ error: 'access' }, 403, origin);
  }
  if (!allow(uid)) return json({ error: 'quota' }, 429, origin);

  const declared = Number(request.headers.get('Content-Length') || 0);
  if (declared > MAX_BYTES) return json({ error: 'input' }, 400, origin);
  let audio = new Uint8Array(await request.arrayBuffer());
  if (!validWav(audio)) return json({ error: 'input' }, 400, origin);

  const locale = (request.headers.get('X-Vimo-Locale') || 'ta-IN').toLowerCase();
  const hints = hintsFrom(request.headers.get('X-Vimo-Hints') || '');
  const input = {
    audio: base64(audio),
    task: 'transcribe',
    language: locale.startsWith('ta') ? 'ta' : 'en',
    condition_on_previous_text: false,
  };
  audio = null;
  if (hints.length) input.initial_prompt = hints.join(', ');

  let result;
  try {
    result = await env.AI.run(MODEL, input);
  } catch (e) {
    const message = String(e?.message || e);
    // Daily free allocation used up (or rate limited): no billing on Free.
    if (/neuron|allocation|quota|limit|429|4006/i.test(message)) {
      return json({ error: 'quota' }, 429, origin);
    }
    return json({ error: 'unavailable' }, 503, origin);
  }
  const text = typeof result?.text === 'string' ? result.text.trim().slice(0, 400) : '';
  return json({ schema: SCHEMA, text }, 200, origin);
}

export default {
  fetch: (request, env) => handle(request, env),
};
