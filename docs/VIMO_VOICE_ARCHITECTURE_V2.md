# VIMO Voice 2.0 — Architecture

## Before

```
mic ─► vimo_mic.js (VAD) ─► 1000 ms quiet ─► WAV ─► Dart ─► Apps Script ─► Gemini (audio→text+reading)
                                                         (screen shows nothing)          │
dialogue ◄──────────────────────────────── text + reading ◄──────────────────────────────┘
```

## After (live words switched on)

```
tap ─┬─► vimoMic.start()            (mic opens inside the gesture, as before)
     ├─► vimoMic.expectLive()       (sentences from now on wait for the link)
     └─► Dart: bridge op "live" ─► Apps Script: auth · consent · billing-off · model · quota
                                       └─► POST /v1beta/auth_tokens (uses 1, 90 s to start, 9 min)
         vimoMic.connectLive(url, one-use token, locked setup)
                 │
mic ─► VAD ─► speech: 100 ms PCM16 chunks ─► WebSocket (BidiGenerateContentConstrained) ─► Google
                 │                                     ◄── interimInputTranscription (live words)
                 │  quiet 1000 ms (450 ms if the words already make a full entry)
                 └─► audioStreamEnd                     ◄── inputTranscription (final words)
                     WAV clip kept in memory
Dart: partial ─► screen only          final ─► dialogue (unchanged) ─► confirm ─► save ─► learning
```

With live words off (the default), the flow is exactly the "Before" path. No code was removed.

## Layers (one responsibility each)

| Layer | File | Knows nothing about |
|---|---|---|
| Capture, VAD, resampling, transport, per-sentence routing | `web/vimo_mic.js` | cows, milk, Dart |
| Session state, exactly-once routing, fallback, missed/stop rules | `lib/voice_capture.dart` (`VoiceCaptureController`) | Gemini, Apps Script |
| Ticket source (provider adapter) | `lib/voice_bridge.dart` (`BridgeLiveWords implements LiveWords`) | the microphone |
| Engine adapter to the dialogue | `lib/voice_capture_engine.dart` | providers |
| Understanding, clarification, confirmation, save, learning | `lib/voice_milk.dart` + parser files | which ASR produced the words |
| Trust, keys, quota, free-tier checks | `tools/voice_bridge/Code.gs` | the UI |

To swap the provider later (for example VIMO's own model), write a new `LiveWords` (a ticket source) and keep the same event protocol. The milk workflow does not change.

## Event protocol (JS → Dart)

| Event | Meaning | Dart action |
|---|---|---|
| `segment(gen, wav, s, utt, live=false)` | batch sentence | transcribe through `hear` (as before) |
| `segment(…, live=true)` | live sentence ended; the WAV is only its clip | hold the clip, phase `processing` |
| `live partial(utt, text)` | interim words | `partials` stream → screen only |
| `live final(utt, text)` | the sentence's final words | `transcripts` → dialogue; clip → learning memory |
| `live unsent(utt)` | none of its audio left the phone | transcribe the held clip through `hear` (first and only time) |
| `live lost(utt)` | audio left, no words came | "say again" (missed); never resent |
| `live empty(utt)` | nothing was said | back to listening |
| `live state(pending/connecting/open/closed/failed)` | link state | log; reopen after an idle close (≤ 2 per tap) |

Every event carries the generation. Anything for an older generation is dropped, in both JS and Dart.

## Routing rules (data integrity)

1. A sentence's route (live or batch) is fixed when its speech starts.
2. A live sentence is never also sent to `hear`, except as `unsent`, where provably none of its audio left the phone.
3. Server words always belong to the oldest unresolved live sentence.
4. If final words do not arrive within 3.5 s of the sentence end, the sentence is `lost`. The link is then dropped **for the rest of that tap**, so late words can never be pinned to the next sentence. Later sentences go batch.
5. Partial words never enter `_sentence` / `_handle`. Only finals do, and finals still go through the unchanged confirmation, duplicate check and save path.
6. While VIMO speaks (gate), nothing is sent and a half sentence is dropped quietly.

## Architecture decision record

**ADR-1: Live words via `gemini-transcribe-live-1` with ephemeral tokens, off by default.**
Context: the owner finds voice slow. Requirements: ₹0, no key on the client, no downloads, Tamil first.
Decision: stream from the browser directly to the Live API with a one-use token minted by the existing Apps Script bridge. Apps Script is not a WebSocket relay; it only issues the ticket, once per tap.
Consequences: per-sentence latency no longer includes Apps Script or a batch Gemini call. The words show while speaking. Tamil quality is unproven, so the feature is behind two switches. Gemini's milk "reading" is not available on the live path. The local parser and the dialogue's own questions handle understanding (no extra AI call, so the one-call rule is kept).

**ADR-2: Semantic endpointing.** A full entry in the live words shortens the end pause to 450 ms. Partial or uncertain words keep 1000 ms.

**ADR-3: Anti-aliased, stateful resampler** for both paths: a box low-pass over each output sample's span, with state carried across blocks.
