# VIMO Voice 2.0 — Research and Provider Decision

Accessed 2026-12-16. "Verified" means read on the official page that day. "Not re-verified" means it comes from general knowledge or earlier repository notes and was not checked again.

## 1. Official sources read

All `ai.google.dev/gemini-api/docs/*` links now redirect (301) to `aistudio.google.com/docs/*`. The pages actually read:

| Page | What it settled |
|---|---|
| https://aistudio.google.com/docs/pricing | `gemini-transcribe-live-1`: Free Tier input and output **"Free of charge"**. `gemini-4-live`: also free. Free Tier content is **used to improve Google's products**. |
| https://aistudio.google.com/docs/live-api/live-transcribe | Transcription-only Live setup, interim and final transcripts, `customVocabulary`, ephemeral tokens, audio format, VAD modes |
| https://aistudio.google.com/docs/models/gemini-transcribe-live-1 | Stable model ID, "Latest update: December 2026", 10-minute sessions |
| https://aistudio.google.com/docs/live-api/ephemeral-tokens | `POST /v1beta/auth_tokens`, `uses`, `expireTime`, `newSessionExpireTime`. Tokens work only with the Live API |
| https://aistudio.google.com/docs/live-api/capabilities | Live language list (99 languages, **"Tamil `ta`"**), VAD fields, native-audio models answer only in AUDIO |
| https://aistudio.google.com/docs/rate-limits | Free tier limits (below). Limits are per project |
| https://aistudio.google.com/api-reference/live | `interimInputTranscription`: "Low latency transcription updated while the user is speaking" |

### Verified facts used in the build

- **Setup** (transcribe page): `{"setup":{"model":"models/gemini-transcribe-live-1","generationConfig":{"responseModalities":["TEXT"]},"inputAudioTranscription":{"languageCodes":[]}}}`. An empty `languageCodes` list means automatic detection, "including multilingual speech and code-switching".
- **Interim words**: `serverContent.interimInputTranscription.text`, "speculative partial hypotheses updated while the speaker is actively talking".
- **Final words**: `serverContent.inputTranscription.text`, "emitted when the speaker pauses, the turn completes, or speech is finalized". In VERBATIM mode (the default) each final is that segment's text, so pieces are **appended**.
- **Hybrid end of speech**: keep server VAD on and send `{"realtimeInput":{"audioStreamEnd":true}}`. The server "treats `audio_stream_end` as an immediate turn finalization prompt".
- **Audio**: raw 16-bit PCM, mono, little-endian, 16 kHz, `audio/pcm;rate=16000`. Chunks of about **100 ms** are recommended.
- **Ephemeral token**: `POST https://generativelanguage.googleapis.com/v1beta/auth_tokens` with header `x-goog-api-key`. Body: `uses`, `expireTime`, `newSessionExpireTime`, and `bidiGenerateContentSetup` to lock the setup. The token comes back in the response field `name`. Connect to `…BidiGenerateContentConstrained?access_token=…`; plain `BidiGenerateContent` fails with WS 1008.
- **Free tier, gemini-transcribe-live-1**: RPM "Not set", **TPM 50,000**, RPD "Not set". No concurrent-session limit is published.
- **Custom vocabulary**: up to 1,000 terms (best results up to 100).

### Facts that are a real risk

1. **Tamil is not in `gemini-transcribe-live-1`'s language table.** The neighbouring rows are Tajik, Telugu and Thai. The page says the table is "including the following" (so it may not be complete) and that auto-detect covers code-switching. **Nobody can promise Tamil quality from the documentation.** It must be tried on the owner's iPhone. This is the main reason the feature ships **switched off**.
2. The token docs disagree on the lock field: the REST example puts `bidiGenerateContentSetup` at the top level, the resource page describes a `config` union. A proto `oneof` is flattened in JSON, so the top level is the correct REST shape. Still, it has **not been tested against Google** here (there is no key in this environment). If Google rejects it, the bridge returns `unavailable` and the app silently keeps the sentence path.
3. Whether interim text is cumulative or a delta is not stated. VIMO treats it as the current hypothesis (replace). The diagnostics record `interimGrowth` and `interimReplace` per sentence so the first iPhone test shows which it is.

## 2. Provider comparison

| | A. `gemini-transcribe-live-1` (chosen, behind a switch) | B. `gemini-4-live` | C. Existing batch (`hear`, `gemini-3.1-flash-lite`) | D. Safari Web Speech | E. On-device (whisper.cpp, sherpa-onnx, IndicConformer, Transformers.js) |
|---|---|---|---|---|---|
| Cost | Free Tier, verified | Free Tier, verified | Free Tier (checked 2026-11-16 in the bridge) | No API cost | No API cost, but large model downloads |
| Live words | ✅ interim + final, documented | Input transcription documented; interim not documented for this model | ❌ | Interim results exist in the API | Depends on the model; mostly not streaming in a browser |
| Tamil | ⚠️ not listed; auto-detect claimed | ✅ "Tamil `ta`" in the Live list | ✅ works today (owner uses it) | ❌ per repository notes: no Tamil, blocked in the Home Screen app (not re-verified) | IndicConformer has Tamil (not re-verified) |
| Code-switching | ✅ claimed | not stated | ✅ prompt-driven | — | varies |
| Key safety | ✅ one-use ephemeral token | ✅ token | ✅ key stays in Apps Script | n/a | n/a |
| Fits "no downloads, no new hosting" | ✅ | ✅ | ✅ | ✅ | ❌ (hundreds of MB, new assets) |
| Waste | none (TEXT only) | answers in AUDIO only (capabilities page), so it burns output tokens on speech nobody wants | — | — | — |

**Decision**

- **A** is the only option that gives real live words, keeps the key on the server, costs ₹0 and needs no downloads. It is built in full, but it stays **off by default**, behind both the owner's bridge switch and a per-phone switch, until Tamil is proven on the iPhone.
- **C** stays as the default and as the automatic fallback. No existing code was removed.
- **B** is kept in reserve. If A fails on Tamil, B is the next thing to test, by changing one constant in the bridge. Its AUDIO-only output and the undocumented interim words make it a worse first choice.
- **D** was rejected: the repository records that Apple's speech service has no Tamil and does not work in the Home Screen app.
- **E** was rejected: the requirements forbid model downloads.

## 3. Engineering principles applied (and their sources)

| Principle | Where it is used | Source |
|---|---|---|
| Partial hypotheses are unstable and must never trigger actions | Partials are display-only; only the final words of a sentence reach the dialogue | Google's own wording ("speculative partial hypotheses"); Jurafsky & Martin, *Speech and Language Processing* 3rd ed., ch. on ASR (https://web.stanford.edu/~jurafsky/slp3/) |
| Semantic end-of-query detection: end sooner once the query is complete | `quickEnd`: a full entry (a sure cow plus one amount) shortens the pause from 1000 ms to 450 ms; anything else keeps 1000 ms | Shannon et al., "Improved End-of-Query Detection for Streaming Speech Recognition", Interspeech 2017 (not re-fetched) |
| Hybrid client/server endpointing | Local VAD sends `audioStreamEnd`; server VAD still runs | live-transcribe page (verified) |
| Anti-aliasing before decimation | Box low-pass resampler with state carried between blocks | Standard DSP |
| Contextual biasing with in-domain vocabulary | Registered cow names go in as `customVocabulary`, the same names the batch path already sends as hints, so nothing new is exposed | live-transcribe page (verified) |
| Exactly-once routing for business-critical data | Each sentence goes live **or** batch, never both. A sentence lost on a failed link is asked again, never resent | VIMO data-integrity requirement |

## 4. Not done (and why)

- Silero VAD: it needs an ONNX model and onnxruntime-web, which are extra downloads. The energy VAD, server VAD and semantic endpointing cover the need.
- Training a VIMO model: forbidden in this task. The Drive learning pipeline is unchanged. Live sentences still give aligned clips, because one local sentence produces one `audioStreamEnd` and one set of final words.
- GitHub repositories (whisper.cpp, sherpa-onnx, AI4Bharat, Transformers.js, speech_to_text) were **not re-read** today. They were rejected on the download/hosting rule, not on a code study.
