// Checks tools/voice_bridge/Code.gs (v2) with fake Google services.
// Run: node tools/voice_bridge/bridge_test.cjs
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const results = [];
function check(name, fn) {
  try { fn(); results.push(['PASS', name]); } catch (e) { results.push(['FAIL', name, e.message]); }
}

function makeWorld() {
  const w = {
    props: {
      FIREBASE_PROJECT_ID: 'my-ranch-sync',
      FIREBASE_WEB_API_KEY: 'public-web-key',
      VIMO_DRIVE_FOLDER_ID: 'root',
      GEMINI_ENABLED: 'true',
      GEMINI_PROJECT_ID: 'vimo-free-test',
      GEMINI_API_KEY: 'server-only-key',
    },
    billing: {billingEnabled: false},
    modelOk: true,
    geminiStatus: 200,
    geminiText: JSON.stringify({schema: 'vimo.milk.v2', intent: 'milk_record', uncertain: true,
      entries: [{cow: 'C1', litres: null, litresChoices: [5, 6], session: null}]}),
    member: {active: true, status: 'active', role: 'Editor'},
    users: {['good-token'.padEnd(120, 'x')]: 'uid-1', ['other-token'.padEnd(120, 'y')]: 'uid-2'},
    calls: [],
    geminiCalls: 0,
    geminiBodies: [],
    files: new Map(), // path -> {content, trashed}
    cache: {},
    cacheSeconds: {},
    logs: [],
  };
  const reply = (data, status = 200) => ({getResponseCode: () => status, getContentText: () => JSON.stringify(data)});
  // A small Drive REST v3 (drive.file) fake. A file's ID is its path, so the
  // checks below can look at w.files by path.
  const bytesOf = arr => Buffer.from(arr.map(b => b & 255));
  const parentOf = k => k.replace(/\/$/, '').split('/').slice(0, -1).join('/');
  function driveFetch(url, options) {
    if (!(options.headers && options.headers.Authorization === 'Bearer script-token')) return reply({}, 401);
    if (!options.muteHttpExceptions) throw Error('drive calls must mute HTTP exceptions');
    const u = new URL(url);
    const method = (options.method || 'get').toLowerCase();
    const id = decodeURIComponent(u.pathname.replace(/^\/(upload\/)?drive\/v3\/files\/?/, ''));
    if (method === 'get' && !id) {
      const q = u.searchParams.get('q');
      const parent = /^'((?:[^'\\]|\\.)*)' in parents and trashed = false and /.exec(q)[1].replace(/\\(.)/g, '$1');
      const name = /name = '((?:[^'\\]|\\.)*)'/.exec(q);
      const folders = q.includes("mimeType = 'application/vnd.google-apps.folder'");
      const files = [];
      for (const [k, v] of w.files) {
        const dir = k.endsWith('/');
        if (v.trashed || dir !== folders || parentOf(k) !== parent) continue;
        const n = k.replace(/\/$/, '').split('/').pop();
        if (name && n !== name[1].replace(/\\(.)/g, '$1')) continue;
        files.push({id: k.replace(/\/$/, ''), name: n});
      }
      w.driveLists = (w.driveLists || 0) + 1;
      return reply({files});
    }
    if (method === 'get' && u.searchParams.get('alt') === 'media') {
      const f = w.files.get(id);
      return f && !f.trashed ? {getResponseCode: () => 200, getContentText: () => String(f.content)} : reply({}, 404);
    }
    if (method === 'post' && !url.includes('/upload/')) {
      const meta = JSON.parse(options.payload);
      assert.equal(meta.mimeType, 'application/vnd.google-apps.folder');
      const k = (meta.parents ? meta.parents[0] + '/' : '') + meta.name;
      w.files.set(k + '/', {dir: true});
      return reply({id: k});
    }
    if (method === 'post' && u.searchParams.get('uploadType') === 'multipart') {
      const boundary = /boundary=(\S+)/.exec(options.contentType)[1];
      const parts = bytesOf(options.payload).toString('latin1').split('--' + boundary);
      const body = part => part.slice(part.indexOf('\r\n\r\n') + 4).replace(/\r\n$/, '');
      const meta = JSON.parse(Buffer.from(body(parts[1]), 'latin1').toString('utf8'));
      const raw = Buffer.from(body(parts[2]), 'latin1');
      const k = meta.parents[0] + '/' + meta.name;
      w.files.set(k, {content: meta.mimeType === 'application/json' ? raw.toString('utf8') : raw, mime: meta.mimeType});
      return reply({id: k});
    }
    if (method === 'patch' && u.searchParams.get('uploadType') === 'media') {
      w.files.get(id).content = bytesOf(options.payload).toString('utf8');
      return reply({id});
    }
    if (method === 'patch' && JSON.parse(options.payload).trashed === true) {
      for (const [k, v] of w.files) if (k === id || k.startsWith(id + '/')) v.trashed = true;
      return reply({id});
    }
    throw Error('unexpected drive call ' + method + ' ' + url);
  }
  w.runtime = vm.createContext({
    PropertiesService: {getScriptProperties: () => ({
      getProperty: k => (k in w.props ? w.props[k] : null),
      setProperty: (k, v) => { w.props[k] = v; },
      deleteProperty: k => { delete w.props[k]; },
      getProperties: () => Object.assign({}, w.props),
    })},
    CacheService: {getScriptCache: () => ({
      get: k => (w.cache[k] === undefined ? null : w.cache[k]),
      put: (k, v, seconds) => { w.cache[k] = v; w.cacheSeconds[k] = seconds; },
    })},
    ScriptApp: {getOAuthToken: () => 'script-token'},
    LockService: {getScriptLock: () => ({tryLock: () => true, releaseLock: () => {}})},
    ContentService: {MimeType: {JSON: 'json'}, createTextOutput: s => ({setMimeType: () => JSON.parse(s)})},
    Utilities: {
      DigestAlgorithm: {SHA_256: 'sha256'},
      Charset: {UTF_8: 'utf8'},
      computeDigest: (_, text) => [...crypto.createHash('sha256').update(text, 'utf8').digest()].map(b => (b > 127 ? b - 256 : b)),
      formatDate: () => '2026-11-16',
      base64Decode: s => [...Buffer.from(s, 'base64')],
      newBlob: () => ({
        data: [],
        setDataFromString(text) { this.data = [...Buffer.from(text, 'utf8')].map(b => (b > 127 ? b - 256 : b)); return this; },
        getBytes() { return this.data.slice(); },
      }),
      getUuid: () => crypto.randomUUID(),
    },
    console: {log: m => w.logs.push(m)},
    UrlFetchApp: {fetch(url, options = {}) {
      w.calls.push(url);
      if (url.startsWith('https://www.googleapis.com/')) return driveFetch(url, options);
      if (url.includes('identitytoolkit')) {
        const uid = w.users[JSON.parse(options.payload).idToken];
        return uid ? reply({users: [{localId: uid}]}) : reply({error: {message: 'INVALID_ID_TOKEN'}}, 400);
      }
      if (url.includes('firestore.googleapis.com')) {
        if (!w.member || !url.endsWith('/members/uid-1')) return reply({}, 403);
        return reply({fields: {
          active: {booleanValue: w.member.active}, status: {stringValue: w.member.status}, role: {stringValue: w.member.role}}});
      }
      if (url.includes('apikeys.googleapis.com')) return reply({parent: 'projects/123/locations/global', name: 'k'});
      if (url.includes('cloudresourcemanager')) return reply({projectId: 'vimo-free-test'});
      if (url.includes('cloudbilling')) return w.billing ? reply(w.billing) : reply({}, 403);
      if (url.endsWith(':generateContent')) {
        w.geminiCalls++;
        w.geminiBodies.push(options.payload);
        return w.geminiStatus === 200
          ? reply({candidates: [{content: {parts: [{text: w.geminiText}]}}]})
          : reply({}, w.geminiStatus);
      }
      if (url === 'https://generativelanguage.googleapis.com/v1beta/auth_tokens') {
        w.tokenCalls = (w.tokenCalls || 0) + 1;
        w.tokenBodies = (w.tokenBodies || []).concat([options.payload]);
        assert.equal(options.headers['x-goog-api-key'], 'server-only-key');
        return w.tokenStatus && w.tokenStatus !== 200 ? reply({}, w.tokenStatus)
          : reply({name: 'auth_tokens/ephemeral-' + w.tokenCalls + '-abcdef'});
      }
      if (url.endsWith('/models/gemini-transcribe-live-1')) {
        w.liveModelChecks = (w.liveModelChecks || 0) + 1;
        return w.liveModelOk === false ? reply({}, 404) : reply({supportedGenerationMethods: ['bidiGenerateContent']});
      }
      if (url.includes('generativelanguage.googleapis.com/v1beta/models/')) {
        return w.modelOk ? reply({supportedGenerationMethods: ['generateContent']}) : reply({}, 404);
      }
      throw Error('unexpected ' + url);
    }},
  });
  vm.runInContext(fs.readFileSync(path.join(__dirname, 'Code.gs'), 'utf8'), w.runtime);
  w.post = (over = {}) => w.runtime.doPost({postData: {contents: JSON.stringify({
    idToken: 'good-token'.padEnd(120, 'x'), ranchId: 'ranch_1', op: 'milk', geminiOptIn: true,
    request: {schema: 'vimo.milk.req.v2', text: 'C1 அஞ்சா ஆறா லிட்டர்', candidates: ['C1']}, ...over,
  })}});
  return w;
}

const example = (over = {}) => ({
  schema: 'vimo.example.v1', eventId: crypto.randomBytes(16).toString('hex'), lang: 'ta',
  text: 'செவ்வாள அஞ்சு லிட்டர்', cowId: 'cow_7', cowSpoken: 'செவ்வாள', litres: 5, session: 'Morning',
  intent: 'milk_record', label: 'confirmed', provenance: 'vimo', datasetVersion: 1, ...over,
});

check('setup makes one private folder with drive.file only, never the full Drive scope', () => {
  const w = makeWorld();
  delete w.props.VIMO_DRIVE_FOLDER_ID;
  const id = w.runtime.setupVimoFolder();
  assert.equal(id, 'VIMO AI');
  assert.ok(w.files.get('VIMO AI/').dir);
  assert.equal(w.props.VIMO_DRIVE_FOLDER_ID, 'VIMO AI');
  assert.equal(w.runtime.setupVimoFolder(), 'VIMO AI');
  assert.equal([...w.files.keys()].length, 1);
  assert.ok(w.logs.length === 2 && !w.logs.join(' ').includes('script-token'));
  const code = fs.readFileSync(path.join(__dirname, 'Code.gs'), 'utf8');
  assert.ok(!/DriveApp\s*\./.test(code));
  const manifest = JSON.parse(fs.readFileSync(path.join(__dirname, 'appsscript.json'), 'utf8'));
  const scopes = manifest.oauthScopes;
  assert.ok(!/\bDrive\.[A-Z]/.test(code));
  assert.deepEqual(manifest.dependencies.enabledAdvancedServices.map(x => x.serviceId), ['drive']);
  assert.ok(scopes.includes('https://www.googleapis.com/auth/drive.file'));
  assert.ok(!scopes.some(x => /\/auth\/drive(\.readonly)?$/.test(x)));
});

check('Drive keeps Tamil text and voice bytes exactly', () => {
  const w = makeWorld();
  w.post({op: 'consent', text: true, voice: true});
  const wav = Buffer.alloc(44 + 1600); wav.write('RIFF', 0); wav.write('WAVE', 8);
  for (let i = 44; i < wav.length; i++) wav[i] = i % 256;
  assert.equal(w.post({op: 'sample', eventId: crypto.randomBytes(16).toString('hex'),
    wav: wav.toString('base64'), transcript: 'செவ்வாள அஞ்சு லிட்டர்'}).ok, true);
  const saved = [...w.files.entries()].filter(([k]) => k.includes('/audio-opt-in/'));
  const audio = saved.find(([k]) => k.endsWith('.wav'))[1];
  assert.ok(Buffer.compare(audio.content, wav) === 0 && audio.mime === 'audio/wav');
  const json = JSON.parse(saved.find(([k]) => k.endsWith('.json'))[1].content);
  assert.equal(json.transcript, 'செவ்வாள அஞ்சு லிட்டர்');
  const consent = [...w.files.entries()].find(([k, v]) => k.includes('/consent/') && !v.dir);
  assert.equal(JSON.parse(consent[1].content).voice, true);
  w.post({op: 'consent', text: true, voice: false});
  assert.equal(JSON.parse(consent[1].content).voice, false);
});

check('checkGeminiSetup: logs each free check, never the key; tests only when all pass', () => {
  let w = makeWorld();
  assert.equal(w.runtime.checkGeminiSetup(), true);
  assert.equal(w.geminiCalls, 1);
  assert.ok(w.logs.at(-1).startsWith('READY'));
  assert.ok(w.logs.every(l => !l.includes('server-only-key') && !l.includes('script-token')));
  for (const [label, change, words] of [
    ['billing on', x => { x.billing = {billingEnabled: true}; }, 'Billing is linked'],
    ['billing api off', x => { x.billing = null; }, 'Enable "Cloud Billing API"'],
    ['key with a space', x => { x.props.GEMINI_API_KEY = 'server-only-key '; }, 'no spaces'],
    ['switch off', x => { x.props.GEMINI_ENABLED = 'yes'; }, 'GEMINI_ENABLED'],
    ['model gone', x => { x.modelOk = false; }, 'Generative Language API'],
  ]) {
    w = makeWorld();
    change(w);
    assert.equal(w.runtime.checkGeminiSetup(), false, label);
    assert.equal(w.geminiCalls, 0, label);
    assert.ok(w.logs.some(l => l.startsWith('FIX') && l.includes(words)), label + ': ' + w.logs.join(' | '));
    assert.ok(w.logs.at(-1).startsWith('NOT READY'), label);
    assert.ok(w.logs.every(l => !l.includes('server-only-key')), label);
  }
});

check('sign-in is checked once per 5 minutes per token; the token is never a cache key', () => {
  const w = makeWorld();
  w.post({op: 'status'});
  const lookups = () => w.calls.filter(u => u.includes('identitytoolkit') || u.includes('firestore.googleapis.com')).length;
  assert.equal(lookups(), 2);
  w.post({op: 'status'});
  w.post({op: 'status'});
  assert.equal(lookups(), 2);
  assert.ok(Object.keys(w.cache).every(k => !k.includes('good-token')));
  assert.ok(Object.values(w.cache).every(v => !String(v).includes('good-token')));
  // Another ranch or another token is checked on its own.
  w.post({op: 'status', ranchId: 'ranch_2'});
  assert.equal(lookups(), 4);
  assert.ok(w.calls.some(u => u.includes('/documents/ranches/ranch_2/members/')));
  assert.deepEqual(w.post({op: 'status', idToken: 'other-token'.padEnd(120, 'y')}), {error: 'access'});
  assert.equal(lookups(), 6);
});

check('old shared access code and missing tokens are refused with zero Gemini calls', () => {
  const w = makeWorld();
  assert.deepEqual(w.post({idToken: undefined, code: 'a'.repeat(64), scope: 'b'.repeat(64)}), {error: 'access'});
  assert.deepEqual(w.post({idToken: 'bad'.padEnd(120, 'z')}), {error: 'access'});
  assert.equal(w.geminiCalls, 0);
});

check('a valid token for a non-member, inactive member, or other ranch is refused', () => {
  let w = makeWorld();
  assert.deepEqual(w.post({idToken: 'other-token'.padEnd(120, 'y')}), {error: 'access'});
  w = makeWorld(); w.member.status = 'pending';
  assert.deepEqual(w.post(), {error: 'access'});
  w = makeWorld(); w.member.active = false;
  assert.deepEqual(w.post(), {error: 'access'});
  assert.equal(w.geminiCalls, 0);
});

check('membership is read with the caller token, so Firestore rules decide', () => {
  const w = makeWorld();
  w.post({op: 'status'});
  assert.ok(w.calls.some(u => u.includes('/documents/ranches/ranch_1/members/uid-1')));
});

check('happy path: tokenized request, validated v2 reply, no cow names sent', () => {
  const w = makeWorld();
  const r = w.post();
  assert.equal(r.ok, true);
  assert.deepEqual(r.reply.entries[0].litresChoices, [5, 6]);
  assert.equal(w.geminiCalls, 1);
  const sent = w.geminiBodies[0];
  assert.ok(sent.includes('C1') && !sent.includes('Kanmani') && !sent.includes('ranch_1') && !sent.includes('uid-1'));
  assert.ok(w.calls.some(u => u.endsWith('gemini-3.1-flash-lite:generateContent')));
});

check('kill switch, no opt-in, billing on, billing account, model gone: zero Gemini calls', () => {
  for (const [label, change, expected] of [
    ['switch off', w => { delete w.props.GEMINI_ENABLED; }, 'billing'],
    ['no opt-in', w => {}, 'consent'],
    ['billing enabled', w => { w.billing = {billingEnabled: true}; }, 'billing'],
    ['billing unknown', w => { w.billing = {}; }, 'billing'],
    ['billing account linked', w => { w.billing = {billingEnabled: false, billingAccountName: 'billingAccounts/1'}; }, 'billing'],
    ['model unavailable', w => { w.modelOk = false; }, 'billing'],
  ]) {
    const w = makeWorld();
    change(w);
    const r = w.post(label === 'no opt-in' ? {geminiOptIn: false} : {});
    assert.deepEqual(r, {error: expected}, label);
    assert.equal(w.geminiCalls, 0, label);
  }
});

check('unsanitized or off-schema requests are refused before Gemini', () => {
  for (const request of [
    {schema: 'vimo.milk.req.v1', text: 'x', candidates: []},
    {schema: 'vimo.milk.req.v2', text: 'Kanmani 98765 43210', candidates: []},
    {schema: 'vimo.milk.req.v2', text: 'see https://x.y', candidates: []},
    {schema: 'vimo.milk.req.v2', text: 'x'.repeat(161), candidates: []},
    {schema: 'vimo.milk.req.v2', text: 'C1 5', candidates: ['Kanmani']},
  ]) {
    const w = makeWorld();
    assert.deepEqual(w.post({request}), {error: 'input'});
    assert.equal(w.geminiCalls, 0);
  }
});

check('quota: reserved before calling; per-ranch and global limits; 429 never retried', () => {
  const w = makeWorld();
  w.props.GEMINI_RANCH_DAILY = '2';
  assert.equal(w.post().ok, true);
  assert.equal(w.post().ok, true);
  assert.deepEqual(w.post(), {error: 'quota'});
  assert.equal(w.geminiCalls, 2);
  const g = makeWorld();
  g.props.GEMINI_GLOBAL_DAILY = '0';
  assert.deepEqual(g.post(), {error: 'quota'});
  assert.equal(g.geminiCalls, 0);
  const q = makeWorld();
  q.geminiStatus = 429;
  assert.deepEqual(q.post(), {error: 'quota'});
  assert.equal(q.geminiCalls, 1);
});

check('malformed or unsafe model replies are dropped', () => {
  for (const text of [
    'not json',
    JSON.stringify({schema: 'vimo.milk.v2', intent: 'save', uncertain: false, entries: []}),
    JSON.stringify({schema: 'vimo.milk.v2', intent: 'milk_record', uncertain: false, entries: [{cow: 'C7'}]}),
    JSON.stringify({schema: 'vimo.milk.v2', intent: 'milk_record', uncertain: false, entries: [{cow: 'C1', litres: -5}]}),
    JSON.stringify({schema: 'vimo.milk.v2', intent: 'milk_record', uncertain: false, entries: [{cow: 'C1', litres: 500}]}),
    JSON.stringify({schema: 'vimo.milk.v2', intent: 'not_milk', uncertain: false, entries: [{cow: 'C1'}]}),
  ]) {
    const w = makeWorld();
    w.geminiText = text;
    assert.deepEqual(w.post(), {error: 'unavailable'}, text);
  }
});

check('learning needs consent; examples are immutable, deduplicated and ranch-scoped', () => {
  const w = makeWorld();
  const e = example();
  assert.deepEqual(w.post({op: 'example', example: e}), {error: 'consent'});
  assert.equal(w.post({op: 'consent', text: true, voice: false}).ok, true);
  assert.deepEqual(w.post({op: 'example', example: e}), {ok: true, duplicate: false});
  assert.deepEqual(w.post({op: 'example', example: e}), {ok: true, duplicate: true});
  assert.deepEqual(w.post({op: 'example', example: {...example(), litres: -1}}), {error: 'input'});
  assert.deepEqual(w.post({op: 'example', example: {...example(), label: 'guessed'}}), {error: 'input'});
  const paths = [...w.files.entries()].filter(([k, v]) => k.includes('/examples/') && !v.dir).map(([k]) => k);
  assert.equal(paths.length, 1);
  assert.ok(!paths[0].includes('ranch_1') && !paths[0].includes('uid-1'), 'opaque Drive names');
  assert.equal(w.geminiCalls, 0);
});

check('voice samples need their own consent', () => {
  const w = makeWorld();
  w.post({op: 'consent', text: true, voice: false});
  const wav = Buffer.alloc(44 + 3200); wav.write('RIFF', 0); wav.write('WAVE', 8);
  const sample = {op: 'sample', eventId: crypto.randomBytes(16).toString('hex'), wav: wav.toString('base64'), transcript: 'கண்மணி அஞ்சு'};
  assert.deepEqual(w.post(sample), {error: 'consent'});
  w.post({op: 'consent', text: true, voice: true});
  assert.deepEqual(w.post(sample), {ok: true, duplicate: false});
  assert.deepEqual(w.post(sample), {ok: true, duplicate: true});
});

check('VIMO AI learning: labelled voice samples, counted per person, removed with my data', () => {
  const w = makeWorld();
  w.post({op: 'consent', text: true, voice: true, gemini: true, geminiVoice: true});
  const wav = Buffer.alloc(44 + 3200); wav.write('RIFF', 0); wav.write('WAVE', 8);
  const label = {cowId: 'cow_7', litres: 5, session: 'Morning', heardBy: 'gemini'};
  const post = (over = {}) => w.post({op: 'sample', eventId: crypto.randomBytes(16).toString('hex'),
    wav: wav.toString('base64'), transcript: 'லட்சுமி 5 லிட்டர்', label, ...over});
  assert.equal(post().ok, true);
  assert.equal(w.post({op: 'example', example: example()}).ok, true);
  const json = [...w.files.entries()].find(([k, v]) => k.endsWith('.json') && k.includes('/audio-opt-in/'));
  const saved = JSON.parse(json[1].content);
  assert.deepEqual(saved.confirmed, {cowId: 'cow_7', litres: 5, session: 'Morning'});
  assert.equal(saved.heardBy, 'gemini');
  assert.deepEqual(JSON.parse(JSON.stringify(w.post({op: 'status'}).learned)), {examples: 1, samples: 1});
  for (const bad of [{litres: 500}, {cowId: 'a/b'}, {session: 'Night'}, {heardBy: 'other'}]) {
    assert.deepEqual(post({label: {...label, ...bad}}), {error: 'input'});
  }
  w.member.role = 'Viewer';
  w.cache = {}; // the 5-minute sign-in cache has run out
  assert.deepEqual(post(), {error: 'access'});
  w.member.role = 'Editor';
  w.cache = {};
  w.post({op: 'deleteMine'});
  assert.deepEqual(JSON.parse(JSON.stringify(w.post({op: 'status'}).learned)), {examples: 0, samples: 0});
  assert.equal(w.geminiCalls, 0);
});

check('alias learning: two confirmations, conflicts kept apart, manifest checksum', () => {
  const w = makeWorld();
  w.post({op: 'consent', text: true});
  w.post({op: 'example', example: example()});
  assert.deepEqual(w.post({op: 'lessons'}).aliases, []);
  w.post({op: 'example', example: example()});
  w.post({op: 'example', example: example({cowSpoken: 'லச்சு', cowId: 'cow_1'})});
  w.post({op: 'example', example: example({cowSpoken: 'லச்சு', cowId: 'cow_2'})});
  w.runtime.rebuildAliases();
  const l = w.post({op: 'lessons'});
  assert.equal(l.version, 1);
  assert.deepEqual(l.aliases.map(a => [a.spoken, a.cowId]), [['செவ்வாள', 'cow_7']]);
  assert.deepEqual(l.conflicts.map(c => c.spoken), ['லச்சு']);
  // A tampered dictionary fails closed.
  for (const [k, v] of w.files) if (k.endsWith('aliases-v1.json')) v.content = v.content.replace('cow_7', 'cow_9');
  assert.deepEqual(w.post({op: 'lessons'}), {error: 'manifest'});
});

check('regression gate keeps an active alias that new data would silently move', () => {
  const w = makeWorld();
  const learned = w.runtime.learnAliases([example(), example(), example({cowId: 'cow_8', cowSpoken: 'செவ்வாள'})],
    [{spoken: 'செவ்வாள', cowId: 'cow_7', evidence: 2}]);
  // Now it conflicts: the alias is withdrawn and asked about, never moved.
  assert.equal(JSON.stringify(learned.aliases), '[]');
  assert.equal(learned.conflicts.length, 1);
});

check('delete my data trashes only the caller files and schedules a rebuild', () => {
  const w = makeWorld();
  w.post({op: 'consent', text: true});
  w.post({op: 'example', example: example()});
  const r = w.post({op: 'deleteMine'});
  assert.equal(r.ok, true);
  assert.ok(r.removed >= 2);
  assert.ok([...w.files.entries()].filter(([k, v]) => k.includes('/examples/') && !v.dir).every(([, v]) => v.trashed));
  assert.ok(Object.keys(w.props).some(k => k.startsWith('VIMO_REBUILD_')));
});

check('errors never echo request content', () => {
  const w = makeWorld();
  const out = w.runtime.doPost({postData: {contents: '{"op":"milk","text":"கண்மணி' }});
  assert.deepEqual(out, {error: 'unavailable'});
});

function wav(seconds = 1, {rate = 16000, channels = 1} = {}) {
  const data = Math.round(rate * seconds) * 2 * channels;
  const b = Buffer.alloc(44 + data);
  b.write('RIFF', 0); b.writeUInt32LE(36 + data, 4); b.write('WAVE', 8);
  b.write('fmt ', 12); b.writeUInt32LE(16, 16); b.writeUInt16LE(1, 20); b.writeUInt16LE(channels, 22);
  b.writeUInt32LE(rate, 24); b.writeUInt32LE(rate * 2 * channels, 28); b.writeUInt16LE(2 * channels, 32);
  b.writeUInt16LE(16, 34); b.write('data', 36); b.writeUInt32LE(data, 40);
  return b.toString('base64');
}
const milkReading = (over = {}) => ({schema: 'vimo.milk.v2', intent: 'milk_record', uncertain: false,
  entries: [{cow: 'லட்சுமி', cowWords: null, litres: 5, litresChoices: [], session: null}], ...over});
const hearReply = (text, reading = milkReading()) => JSON.stringify({schema: 'vimo.hear.v1', text, reading});
const hearPost = (w, over = {}) => w.post({op: 'hear', request: undefined, geminiOptIn: undefined,
  geminiVoiceOptIn: true, audio: wav(), locale: 'ta-IN', hints: ['லட்சுமி', 'Kanmani'], ...over});

check('hear: opted-in recorder gets the transcript; audio goes inline, never to Drive', () => {
  const w = makeWorld();
  w.geminiText = hearReply('  லட்சுமி   5 லிட்டர் ');
  const r = hearPost(w);
  const out = JSON.parse(JSON.stringify(r));
  assert.equal(out.ok, true);
  assert.equal(out.text, 'லட்சுமி 5 லிட்டர்');
  assert.equal(out.reading.intent, 'milk_record');
  assert.equal(out.reading.entries[0].cow, 'லட்சுமி');
  assert.equal(out.reading.entries[0].litres, 5);
  assert.equal(w.geminiCalls, 1);
  const sent = JSON.parse(w.geminiBodies[0]);
  assert.equal(sent.contents[0].parts[0].inlineData.mimeType, 'audio/wav');
  assert.ok(sent.contents[0].parts[1].text.includes('Kanmani'));
  assert.ok(!w.geminiBodies[0].includes('ranch_1') && !w.geminiBodies[0].includes('uid-1'));
  assert.equal([...w.files.keys()].filter(k => !w.files.get(k).dir).length, 0);
  assert.ok(Object.keys(w.props).some(k => k.startsWith('GEMINI_AUDIO_COUNT_')));
});

check('hear: no opt-in, viewer role, kill switch or billing on → zero Gemini calls', () => {
  let w = makeWorld();
  assert.deepEqual(hearPost(w, {geminiVoiceOptIn: false}), {error: 'consent'});
  w = makeWorld(); w.member.role = 'Viewer';
  assert.deepEqual(hearPost(w), {error: 'access'});
  w = makeWorld(); delete w.props.GEMINI_ENABLED;
  assert.deepEqual(hearPost(w), {error: 'billing'});
  w = makeWorld(); w.billing = {billingEnabled: true};
  assert.deepEqual(hearPost(w), {error: 'billing'});
  assert.equal(w.geminiCalls, 0);
});

check('hear: only short 16 kHz mono WAV is accepted', () => {
  const w = makeWorld();
  for (const audio of ['', 'not base64!', wav(1, {rate: 44100}), wav(1, {channels: 2}), wav(16), wav(0.05),
    Buffer.from('hello world, not a wav file at all, definitely').toString('base64')]) {
    assert.deepEqual(hearPost(w, {audio}), {error: 'input'});
  }
  assert.equal(w.geminiCalls, 0);
});

check('hear: own daily voice quota; 429 never retried; bad replies dropped', () => {
  let w = makeWorld();
  w.props.GEMINI_AUDIO_RANCH_DAILY = '2';
  w.geminiText = hearReply('ஒன்று');
  assert.equal(hearPost(w).ok, true);
  assert.equal(hearPost(w).ok, true);
  assert.deepEqual(hearPost(w), {error: 'quota'});
  assert.equal(w.geminiCalls, 2);
  w.geminiText = makeWorld().geminiText;
  assert.equal(w.post().ok, true, 'text quota is separate');
  w = makeWorld(); w.geminiStatus = 429;
  assert.deepEqual(hearPost(w), {error: 'quota'});
  assert.equal(w.geminiCalls, 1);
  for (const status of [500, 503]) {
    w = makeWorld(); w.geminiStatus = status;
    assert.deepEqual(hearPost(w), {error: 'overloaded'}, 'busy Free Tier ' + status);
    assert.deepEqual(w.post(), {error: 'overloaded'}, 'text call, busy ' + status);
    assert.equal(w.geminiCalls, 2, 'never retried');
  }
  for (const bad of ['not json', JSON.stringify({schema: 'other', text: 'x'}), hearReply('x'.repeat(401)),
    JSON.stringify({schema: 'vimo.hear.v1', text: 5})]) {
    w = makeWorld(); w.geminiText = bad;
    assert.deepEqual(hearPost(w), {error: 'unavailable'});
  }
});

check('hear: one call gives words and reading; unknown cows or bad readings are dropped, text kept', () => {
  let w = makeWorld();
  w.geminiText = hearReply('வணக்கம்', milkReading({intent: 'not_milk', entries: []}));
  let r = hearPost(w);
  assert.equal(r.reading.intent, 'not_milk');
  assert.equal(w.geminiCalls, 1);
  w = makeWorld();
  w.geminiText = hearReply('ராணி 5 லிட்டர்', milkReading({entries: [{cow: 'ராணி', litres: 5}]}));
  r = hearPost(w);
  assert.equal(r.ok, true);
  assert.equal(r.text, 'ராணி 5 லிட்டர்');
  assert.equal(r.reading, null);
  w = makeWorld();
  w.geminiText = hearReply('லட்சுமி 500 லிட்டர்', milkReading({entries: [{cow: 'லட்சுமி', litres: 500}]}));
  assert.equal(hearPost(w).reading, null);
  const schema = JSON.parse(w.geminiBodies[0]).generationConfig.responseSchema;
  assert.deepEqual(schema.required, ['schema', 'text', 'reading']);
});

check('free check is cached for 5 minutes per key; a new key is checked again', () => {
  const w = makeWorld();
  w.geminiText = hearReply('ஒன்று');
  hearPost(w); hearPost(w);
  assert.equal(w.calls.filter(u => u.includes('cloudbilling')).length, 1);
  assert.equal(w.cacheSeconds.VIMO_GEMINI_FREE, 300);
  w.props.GEMINI_API_KEY = 'another-key';
  hearPost(w);
  assert.equal(w.calls.filter(u => u.includes('cloudbilling')).length, 2);
});

check('consent stores and reports the separate Gemini voice choice', () => {
  const w = makeWorld();
  w.post({op: 'consent', text: false, voice: false, gemini: false, geminiVoice: true});
  const s = w.post({op: 'status'});
  assert.equal(s.consent.geminiVoice, true);
  assert.equal(s.consent.gemini, false);
});

const livePost = (w, over = {}) => w.post({op: 'live', request: undefined, geminiOptIn: undefined,
  geminiVoiceOptIn: true, hints: ['லட்சுமி', 'Kanmani', '', 'x'.repeat(41)], ...over});

check('live: one-use, short-lived token locked to transcription-only setup; key never returned', () => {
  const w = makeWorld();
  w.props.GEMINI_LIVE_ENABLED = 'true';
  const r = JSON.parse(JSON.stringify(livePost(w)));
  assert.equal(r.ok, true);
  assert.equal(r.schema, 'vimo.live.v1');
  assert.equal(r.token, 'auth_tokens/ephemeral-1-abcdef');
  assert.ok(r.url.startsWith('wss://generativelanguage.googleapis.com/ws/'));
  assert.ok(r.url.endsWith('BidiGenerateContentConstrained'));
  assert.ok(!JSON.stringify(r).includes('server-only-key'));
  assert.equal(r.setup.model, 'models/gemini-transcribe-live-1');
  assert.deepEqual(r.setup.generationConfig, {responseModalities: ['TEXT']});
  assert.deepEqual(r.setup.inputAudioTranscription, {languageCodes: [], customVocabulary: ['லட்சுமி', 'Kanmani']});
  const sent = JSON.parse(w.tokenBodies[0]);
  assert.equal(sent.uses, 1);
  assert.deepEqual(sent.bidiGenerateContentSetup, r.setup);
  const start = Date.parse(sent.newSessionExpireTime) - Date.now();
  const end = Date.parse(sent.expireTime) - Date.now();
  assert.ok(start > 0 && start <= 90 * 1000 + 50, 'session must start within 90 s');
  assert.ok(end > start && end <= 10 * 60 * 1000, 'messages stop within 10 min');
  assert.equal(w.geminiCalls, 0, 'no generateContent call');
  assert.ok(Object.keys(w.props).some(k => k.startsWith('GEMINI_LIVE_COUNT_')));
  assert.ok(!w.logs.join(' ').includes('ephemeral'), 'token never logged');
  assert.equal(w.post({op: 'status'}).liveSwitch, true);
});

check('live: off by default; no opt-in, viewer, kill switch, billing or missing model → no token', () => {
  let w = makeWorld();
  assert.deepEqual(livePost(w), {error: 'off'});
  assert.equal(w.post({op: 'status'}).liveSwitch, false);
  const on = () => { const x = makeWorld(); x.props.GEMINI_LIVE_ENABLED = 'true'; return x; };
  w = on(); assert.deepEqual(livePost(w, {geminiVoiceOptIn: false}), {error: 'consent'});
  w = on(); w.member.role = 'Viewer'; assert.deepEqual(livePost(w), {error: 'access'});
  w = on(); delete w.props.GEMINI_ENABLED; assert.deepEqual(livePost(w), {error: 'billing'});
  assert.equal(w.post({op: 'status'}).liveSwitch, false, 'GEMINI_ENABLED is the master switch');
  w = on(); w.billing = {billingEnabled: true}; assert.deepEqual(livePost(w), {error: 'billing'});
  w = on(); w.billing = {billingEnabled: false, billingAccountName: 'billingAccounts/1'}; assert.deepEqual(livePost(w), {error: 'billing'});
  w = on(); w.liveModelOk = false; assert.deepEqual(livePost(w), {error: 'unavailable'});
  assert.equal(w.tokenCalls || 0, 0);
  w = on(); w.member = null; assert.deepEqual(livePost(w), {error: 'access'});
});

check('live: own daily session quota; 429 is quota, 5xx busy, bad token reply refused', () => {
  let w = makeWorld();
  w.props.GEMINI_LIVE_ENABLED = 'true';
  w.props.GEMINI_LIVE_RANCH_DAILY = '2';
  assert.equal(livePost(w).ok, true);
  assert.equal(livePost(w).ok, true);
  assert.deepEqual(livePost(w), {error: 'quota'});
  assert.equal(w.tokenCalls, 2);
  w.geminiText = hearReply('ஒன்று');
  assert.equal(hearPost(w).ok, true, 'sentence quota is separate');
  for (const [status, error] of [[429, 'quota'], [500, 'overloaded'], [503, 'overloaded'], [400, 'unavailable']]) {
    w = makeWorld(); w.props.GEMINI_LIVE_ENABLED = 'true'; w.tokenStatus = status;
    assert.deepEqual(livePost(w), {error}, 'token HTTP ' + status);
    assert.equal(w.tokenCalls, 1, 'never retried');
  }
});

check('live: languages come only from a valid GEMINI_LIVE_LANGUAGES list', () => {
  const w = makeWorld();
  w.props.GEMINI_LIVE_ENABLED = 'true';
  w.props.GEMINI_LIVE_LANGUAGES = 'ta-IN, en-IN, bad value, xx-yy-zz';
  assert.deepEqual(livePost(w, {hints: []}).setup.inputAudioTranscription, {languageCodes: ['ta-IN', 'en-IN']});
});

check('checkLiveSetup: reports each live check, never logs the key or the token', () => {
  let w = makeWorld();
  w.props.GEMINI_LIVE_ENABLED = 'true';
  assert.equal(w.runtime.checkLiveSetup(), true);
  const log = w.logs.join('\n');
  assert.ok(log.includes('READY: live words'));
  assert.ok(!log.includes('server-only-key') && !log.includes('ephemeral'), 'no key, no token in the log');
  assert.equal(JSON.parse(w.tokenBodies[0]).uses, 1);
  w = makeWorld();
  w.props.GEMINI_LIVE_ENABLED = 'true';
  w.liveModelOk = false;
  w.tokenStatus = 400;
  assert.equal(w.runtime.checkLiveSetup(), false);
  assert.ok(w.logs.some(l => l.startsWith('FIX') && l.includes('live streaming')));
  assert.ok(w.logs.some(l => l.startsWith('FIX') && l.includes('HTTP 400')));
  w = makeWorld();
  assert.equal(w.runtime.checkLiveSetup(), false, 'switch off');
});

const lineRequest = {op:'voiceLine',id:'line01',geminiVoiceOptIn:true};
function voiceWorld(){
  const w=makeWorld();
  Object.assign(w.props,{GEMINI_TTS_ENABLED:'true',GEMINI_TTS_VOICE:'Leda'});
  w.post({op:'consent',geminiVoice:true});
  const original=w.runtime.UrlFetchApp.fetch;
  w.synth=0;
  w.runtime.UrlFetchApp.fetch=(url,options)=>{
    if (!url.endsWith('/interactions')) return original(url,options);
    w.synth++;
    const payload=JSON.parse(options.payload);
    assert.equal(payload.store,false);
    const b=Buffer.alloc(124);
    b.write('RIFF');b.write('WAVE',8);b.writeUInt16LE(1,20);b.writeUInt16LE(1,22);
    b.writeUInt16LE(24000,24);b.writeUInt16LE(16,34);
    return {getResponseCode:()=>w.ttsCode||200,getContentText:()=>JSON.stringify({
      steps:[{type:'model_output',content:[{type:'audio',data:b.toString('base64')}]}]})};
  };
  return w;
}
check('TTS disabled by default, server consent and membership required',()=>{
  const w=makeWorld();
  assert.equal(w.post(lineRequest).error,'off');
  w.props.GEMINI_TTS_ENABLED='true';
  assert.equal(w.post(lineRequest).error,'consent');
  assert.equal(w.post({...lineRequest,idToken:''}).error,'access');
  assert.equal(w.post({...lineRequest,ranchId:'elsewhere'}).error,'consent');
});
check('TTS rejects free text, invalid voices, viewer, billing and unknown models',()=>{
  for(const mutate of [w=>w.billing={billingEnabled:true},w=>w.props.GEMINI_TTS_MODEL='unknown',
    w=>w.props.GEMINI_TTS_VOICE='unlisted',w=>{w.member.role='Viewer';w.cache={};}]){
    const w=voiceWorld();mutate(w);
    assert.ok(w.post(lineRequest).error);assert.equal(w.synth,0);
  }
  const w=voiceWorld();
  for(const extra of [{id:'other'},{text:'no'},{audition:'Leda'},{geminiVoiceOptIn:false}]){
    assert.ok(w.post({...lineRequest,...extra}).error);
  }
  assert.equal(w.synth,0);
});
check('TTS Drive cache, both quotas and 429 no retry',()=>{
  for(const limit of ['RANCH','GLOBAL']){
    const w=voiceWorld();w.props['GEMINI_TTS_'+limit+'_DAILY']='1';
    assert.ok(w.post(lineRequest).wav);
    assert.ok(w.post(lineRequest).wav);
    assert.deepEqual(w.post({...lineRequest,op:'voiceLines'}).ids,['line01']);
    assert.equal(w.post({...lineRequest,id:'line02'}).error,'quota');
    assert.equal(w.synth,1);
  }
  const w=voiceWorld();w.ttsCode=429;
  assert.equal(w.post(lineRequest).error,'quota');assert.equal(w.synth,1);
});
check('TTS bridge matches Flutter catalogue and public audition text',()=>{
  const catalogue=JSON.parse(fs.readFileSync(path.join(__dirname,'../../assets/voice/catalogue.json')));
  const w=voiceWorld();
  assert.deepEqual(JSON.parse(vm.runInContext('JSON.stringify(voiceCatalogue)',w.runtime)),catalogue);
  assert.ok(catalogue.length>=40 && catalogue.every(l=>l.ta.length<=120 && /[அ-ஹ]/.test(l.ta)));
  w.member.role='Admin';w.cache={};
  assert.equal(w.post({...lineRequest,id:'line14',audition:'Sulafat'}).voice,'Sulafat');
});
check('TTS slots resolve a real ranch cow using caller access, bound quarters and reject text',()=>{
  const w=voiceWorld();
  const fetch=w.runtime.UrlFetchApp.fetch;
  w.runtime.UrlFetchApp.fetch=(url,opt)=>{
    if(url.endsWith('/ranches/ranch_1/animals/C1')){
      assert.ok(opt.headers.Authorization.startsWith('Bearer '));
      return {getResponseCode:()=>200,getContentText:()=>JSON.stringify({fields:{
        type:{stringValue:'cow'},nameTamil:{stringValue:'கண்மணி'}}})};
    }
    return fetch(url,opt);
  };
  const line={...lineRequest,id:'drafted',cowId:'C1',quarters:22};
  for(const bad of [{quarters:161},{quarters:2.5},{cowId:'../other'},{text:'custom'},{cowId:'C2'}]){
    assert.equal(w.post({...line,...bad}).error,'input');
  }
  assert.equal(w.synth,0);
  assert.equal(w.post(line).hash,w.runtime.sha256Hex('கண்மணிக்கு 5.5 லிட்டர் சேர்த்தேன்.'));
  assert.equal(w.post({...line,id:'litresFor'}).hash,w.runtime.sha256Hex('கண்மணிக்கு எத்தனை லிட்டர்?'));
  assert.equal(w.synth,2);
});
for (const r of results) console.log(r.join(' | '));
const failed = results.filter(r => r[0] === 'FAIL').length;
console.log(`voice bridge: ${results.length - failed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
