# VIMO Voice 2.0 — Performance Report

**Honest status:** no iPhone and no access to the owner's bridge or key in this environment, so **no real-device latency was measured**. The numbers below are either measured locally (marked) or expected budgets (marked). The instrumentation needed to measure on the iPhone is built in.

## Measured here

| What | Result | Where |
|---|---|---|
| Local parser (`parseVoiceCommand`), 6 Tamil/Tanglish/English sentences × 3,000 | **~1.5 ms per sentence** | Dart test VM, Linux x64 (iPhone dart2js will be slower; the target is < 30 ms) |
| Ambiguity safeguard | செவ்வாளை vs செவளை → `cowIsSure = false`, both offered | same run |
| Flexible order | "அஞ்சு லிட்டர் கண்மணி", "Innaikku Kanmani 5 litre", "Kanmani five litres today" → same cow, 5.0 L | same run |
| Fake-socket round trip in Chromium | partial words before the sentence end; final words after `audioStreamEnd`; 100 ms chunks of exactly 3,200 bytes | `test/js/vimo_mic_test.cjs` (protocol check, not a speed claim) |
| Semantic endpointing | a full entry ends **~550 ms sooner** (1000 → 450 ms pause) | `test/js/vimo_mic_test.cjs`, real Chromium audio clock |

## Expected budget after the change (not measured)

| Step | Before | After (live words on) |
|---|---|---|
| First words on screen | none until the end (whole round trip) | about 0.3–1 s after speaking starts (Google's interim words; network-dependent) |
| End pause | 1.0 s | 0.45 s for a full entry; 1.0 s otherwise |
| After the pause | upload + Apps Script + batch Gemini (commonly 2–6 s) | `audioStreamEnd` → final words (server finalisation; no Apps Script, no upload burst) |
| Per tap | — | one ticket request to Apps Script, done **while the mic opens**; speech before the link is ready is buffered (≤ 15 s) and sent on open |

## Instrumentation (VoiceDiagnostics; never words or audio)

| T-point | Log event |
|---|---|
| T0 tap | `capture_tap` |
| T1 mic ready | `capture_ready` (`msSinceTap`) |
| ticket time | `live_ticket.ms` |
| link open | `capture_diag step=live-open` (`ms`, `queued`) |
| T4/T5 first words | `capture_diag step=live-utt.firstPartialMs`, `first_words.ms` |
| T7 final words | `live-utt.finalAfterEndMs` |
| outcome | `live-utt.outcome` (final, lost, unsent, silent), chunk counts |
| protocol check | `interimGrowth` / `interimReplace` (shows whether Google's interim text is cumulative) |
| batch path | `asr_done.ms` (unchanged) |

**Next step (owner, iPhone):** run the test table in `VIMO_VOICE_OWNER_GUIDE_TAMIL.md`, then open the diagnostics. Median and P95 per T-point can be read from there. Those will be the first real numbers, and this report should then be updated with them.
