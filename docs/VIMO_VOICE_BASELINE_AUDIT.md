# VIMO Voice — Baseline Audit (before Voice 2.0)

Date: 2026-12-16 · Branch audited: `main` at `ec0aaf6` · Work branch: `claude/hopeful-pasteur-nr0nvh`

The repository was read fresh. Nothing below is taken from older hand-offs without checking the code.

## 1. Voice files (verified to exist)

| File | Role |
|---|---|
| `web/vimo_mic.js` | The only microphone owner on the web. AudioWorklet tap (ScriptProcessor fallback), energy speech finder, 16 kHz WAV per sentence, interruption handling, screen wake lock |
| `lib/voice_capture.dart` | `VoiceCaptureController`: generations, phases, missed-sentence rules, gating while VIMO speaks |
| `lib/voice_capture_web.dart` | Dart ↔ JS interop for `vimoMic` |
| `lib/voice_capture_engine.dart` | `CaptureVoiceEngine`: adapts the controller to the dialogue's `VoiceEngine` interface |
| `lib/voice_engine.dart` | `VoiceEngine` interface, `SystemSpeechEngine` (speech_to_text, Android/desktop) |
| `lib/voice_bridge.dart` | Bridge client, `GeminiSpeechToText` (op `hear`), Drive learning uploads, Settings → VIMO குரல் screen |
| `lib/voice_milk.dart` | The milk dialogue screen (4,330 lines): understanding, clarification, confirmation, save, learning |
| `lib/voice_parser.dart`, `voice_understanding.dart`, `voice_heard_fixes.dart`, `voice_animal_check.dart`, `milk_recognition_model.dart` | Local, deterministic Tamil/Tanglish/English understanding |
| `lib/milk_gemini.dart` | Sanitised text request/response schema for the Gemini text fallback |
| `lib/voice_diagnostics.dart` | Redacted diagnostics log |
| `tools/voice_bridge/Code.gs` | Apps Script bridge (auth, Drive, free-tier checks, quotas, Gemini) |
| `tools/voice_training/*` | Offline training/evaluation tools (Colab) |
| Tests | `test/voice_*_test.dart`, `test/js/vimo_mic_test.cjs`, `test/js/capture_interop_test.cjs`, `tools/voice_bridge/bridge_test.cjs` |

`lib/voice_learning.dart` and `lib/voice_training_*.dart` also exist (legacy local training screen). No file from the prompt's list was missing; `voice_capture_platform.dart` is a 6-line conditional import.

## 2. Things the prompt asked to verify

| Claim | Verified in code |
|---|---|
| `END_SILENCE_MS = 1000` | ✅ `web/vimo_mic.js` (also `MAX_SPEECH_MS 14000`, `MIN_SPEECH_MS 280`, `PREROLL_FRAMES 6`, `WATCHDOG_MS 4000`) |
| `CaptureVoiceEngine` emits only final results | ✅ every transcript was `VoiceHeard(text, isFinal: true)` |
| Sentence-based audio submission | ✅ one WAV per sentence after the silence; nothing is streamed |
| Apps Script bridge | ✅ op `hear`, POST `text/plain` (no preflight), 14 s timeout |
| One Gemini call does transcription + milk reading | ✅ `hear` returns `text` + `reading` (`gemini-3.1-flash-lite`, JSON schema) |
| Background learning | ✅ `example` + `sample` after a confirmed save, unawaited, 3 tries, never blocks saving |
| No second Gemini call on iPhone | ✅ `_handle`: `bridge.gemini && _capture == null` |

## 3. Lifecycle as built (one sentence)

```
tap ─► vimoMic.start (inside the gesture) ─► "listening" only after real frames
speak ─► energy VAD (2 loud frames) ─► buffer ─► 1000 ms quiet ─► WAV (16 kHz)
      ─► Dart ─► base64 ─► Firebase ID token ─► POST Apps Script /exec (302 → googleusercontent)
      ─► doPost: verify token (cached 5 min) ─► member check (cached) ─► free-tier check (cached 5 min)
      ─► LockService + reserve quota ─► Gemini generateContent (inline WAV) ─► validate ─► reply
      ─► Dart: transcript ─► local parser (+Gemini's reading) ─► clarify/confirm ─► save (Hive + Firestore)
      ─► unawaited: Drive example + voice sample
```

## 4. Where the time goes (the "slow" the owner feels)

The screen shows **nothing** between the end of speech and the answer. Every piece is serial:

| Step | Cost | Status |
|---|---|---|
| End-of-sentence silence | 1.0 s, fixed | measured in code |
| Upload of WAV (base64, ~43 KB per second of speech) | small on Wi-Fi, larger on mobile | not measured on device |
| Apps Script web-app overhead (cold start, redirect, `doPost`, LockService, property writes) | commonly 0.5–2 s+ | **not measured** (needs the owner's deployment) |
| Gemini audio `generateContent` | commonly 1–4 s | **not measured** (needs the owner's key) |
| Local parser | ~1.5 ms per sentence (see Performance report) | measured in the Dart test VM on Linux, not iPhone |

**Baseline device numbers were not measured in this session**: the work environment has no iPhone and no access to the owner's bridge or key. The app already logs `asr_done.ms` (bridge round trip) and `msSinceTap` in VoiceDiagnostics, so the owner's own phone can show them.

## 5. Bottlenecks and risks found

1. No live feedback: words appear only after the whole round trip.
2. Fixed 1 s end pause, even when the words already form a complete entry.
3. The resampler (48 kHz → 16 kHz) was linear interpolation per block with no low-pass: aliasing and small clicks at block edges.
4. Apps Script on the hot path for every sentence.
5. Partial-transcript handling in the dialogue (`_settle`, 1250 ms) acts on partials for the browser engine. On the capture path there were no partials, so this was not a risk until live words were added (handled in 2.0: capture partials never reach `_sentence`).

## 6. Preservation checklist (built before changing code)

Milk entry · Morning/Evening · cow/calf rules · registered-cow resolution and aliases · date/session selection · corrections · delete/undo · multiple entries (`parseMilkBatch`) · duplicate-entry question · confirmation before save · manual entry ("கையால் பதிவு") · offline-first Hive save + Firestore sync · Firebase auth · ranch membership and roles (`canRecord`) · per-person consent (text, voice, Gemini, Gemini voice) · delete-my-data · Drive learning (examples, samples, aliases, 2000-clip goal) · off-topic pause (3) · 40 s idle pause · missed-sentence stop (3) · gating while VIMO speaks · interruption = full stop, explicit resume · screen wake lock · no background recording · Tamil/English UI · Liquid Glass design · all unrelated features.

Each item is still covered by the existing tests, which all still pass (see `VIMO_VOICE_TEST_REPORT.md`).
