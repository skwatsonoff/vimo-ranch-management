# VIMO Voice 2.0 — Test Report

Environment: Linux container, Flutter 3.50.3 stable (Dart ≥ 3.13), Node 22, Chromium (Playwright). No iPhone.

## Results

| Suite | Before the change | After |
|---|---|---|
| `flutter test` (all) | 362 passed | **382 passed** (+13 live words, +7 "which cow" answers) |
| `flutter analyze` | 54 infos, all pre-existing (deprecations, style) | 54, the same set; **none in changed files** |
| `node test/js/vimo_mic_test.cjs` (real Chromium, fake mic) | 17 passed | **24 passed** (+7 new) |
| `node test/js/capture_interop_test.cjs` (real Dart compiled to JS ↔ vimo_mic.js) | 7 passed | **8 passed** (+1 new) |
| `node tools/voice_bridge/bridge_test.cjs` (Code.gs, fake Google) | 26 passed | **30 passed** (+4 new) |
| `flutter build web --release` | — | ✅ built |

Existing tests were changed only to add the new `live: false` field to the `held()` resource check, which asserts nothing is held after stop. No test was deleted, skipped or weakened.

Flakiness: one new timing check (the endSilence clamp) was too strict on a busy CPU. It was rewritten to compare the two pauses (about 550 ms apart), not an absolute time. It then passed 3 runs in a row.

## New checks

**Bridge (`bridge_test.cjs`)**
- The token is one-use, starts within 90 s, ends within 10 min, and is locked to `gemini-transcribe-live-1` with TEXT-only transcription. The key is never in the reply or the logs.
- Off by default. Missing consent, viewer role, no `GEMINI_ENABLED`, billing on, a billing account linked, model unavailable, or not a member → no token and zero token calls.
- Its own daily session quota. 429 means quota; 5xx means busy; never retried. A bad token reply is refused.
- `GEMINI_LIVE_LANGUAGES` accepts only valid codes.

**Browser (`vimo_mic_test.cjs`)**
- Setup goes first. Audio is sent only after `setupComplete`, in 100 ms PCM16 chunks. Partials, then final words appended. The WAV is flagged as a live clip. Diagnostics carry no words. Nothing is sent after stop, and everything is released.
- No ticket → the waiting sentence goes batch, and no socket is opened.
- Link drops after audio left → that sentence is `lost`, the link `failed`, later sentences batch, and no final is invented.
- No final in time → `lost`, then batch for the rest of the tap. Interim words are never used as final.
- A bad ticket URL is refused without opening a socket.
- While VIMO speaks (gate), nothing is sent and no result is produced.
- A full entry ends the sentence about 550 ms sooner. The clamp is 450 ms.

**Dart (`voice_live_words_test.dart`, `voice_capture_screen_test.dart`)**
- The tap opens the mic first, `expectLive` happens in the same gesture, and the ticket is never logged.
- Live off → exactly the old path.
- Partials are display only. The final goes on once, with its clip, and duplicate finals are ignored.
- No ticket → `cancelLive` → batch exactly once.
- `lost` → asked again, never resent. Three in a row stop the session.
- Stale generation events and late tickets are ignored.
- An idle close reopens at most twice.
- `quickEnd` works only while listening.
- An empty sentence is silent.
- The `BridgeLiveWords` reply is validated, and errors map to short codes.
- **Real screen:** interim words show. Waiting long on interim words does nothing (no entry, no second transcription). A full entry triggers `endSilence:450`. The final words reach the normal dialogue, and the **existing duplicate guard** still asks ("ஏற்கனவே 5 லிட்டர் இருக்கு").

**"Which cow?" answers (`voice_parser_test.dart`, `voice_milk_test.dart`)** (after the owner's screenshot: "செவ்வாள" was asked again forever, because the ranch also has "Chevala", which sounds the same)
- The name said exactly as registered, or echoed ("செவ்வாளா", "செவ்வாள் தான்"), picks that cow over its sound-alike twin. It picks only as the answer to VIMO's question. A first sentence with such a name is still asked.
- Ordinals pick by place: first / first one / முதல் / முதலாவது / ஃபர்ஸ்ட் / 1st, second / ரெண்டாவது / இரண்டாவது / செகண்ட் / 2nd, மூணாவது / third, கடைசி / last. An amount said with it is kept ("the first one 5 litres").
- A bare number picks ("1", "ஒன்னு", "2", "ரெண்டு"). A number with a unit ("ரெண்டு லிட்டர்") stays an amount. A number past the list, two places at once, or both names → asked again.
- Names that sound the same, or a question already asked once → asked by place ("முதல் …வா, ரெண்டாவது …வா?"). The chips are numbered "1 · …".
- **Real screen, end to end:** the screenshot sentence → by-place question → "செவ்வாள" → litres → yes. "ரெண்டாவது", "first one" and "2" each go to the right cow, and the existing duplicate guard still asks. Saved rows: செவ்வாள 5+4, Chevala 3+2, and nothing else.

**Interop (`capture_interop_test.cjs`)**
- Real Dart ↔ real `vimo_mic.js` ↔ fake Google socket: Dart gets `partial:கண்மணி`, then exactly one final sentence and its clip. The sentence path is not used. The token is in the socket URL.

## VIMO's speaking voice (2026-12-23)

| Suite | Result |
|---|---|
| `flutter test` (all) | 391 passed |
| `node test/js/vimo_voice_test.cjs` (new) | 22 passed; with the old `vimo_mic.js`, 5 of them fail |
| `node test/js/vimo_mic_test.cjs` | 25 passed |
| `node test/js/capture_interop_test.cjs` | 10 passed (+1: Dart → `vimo_voice.js` → mic recovery) |
| `node test/js/mic_continuity.cjs` | 4 passed |
| `node tools/voice_bridge/bridge_test.cjs` | 31 passed |
| `flutter analyze` | no errors or warnings, 58 infos |
| `flutter build web --release` | built |

- **Voice, pretend speech engine:** Safari's tap rule, the unlock inside the tap, lost start/end events, missing or failing voices, replacing and stopping a reply, a hidden page.
- **Microphone, real Chromium:** VIMO's voice mutes the track (WebKit bug 218815) or stops the audio context → the mic is opened again and hears the next sentence. A real interruption, a hidden page or a refused mic still stops at once.
- **Not verified:** a real iPhone. The iPhone behaviour is imitated from WebKit's source and bug reports.

## Understanding whole talks, kept conversations (2026-12-24)

| Suite | Result |
|---|---|
| `flutter test` (all, with the mascot tests) | 488 passed |
| `test/voice_conversation_test.dart` (new) | whole talks on the real voice screen with a scripted microphone, each sentence with what VIMO must do |
| `test/voice_dataset_test.dart` | 2633 entries, 3169 sales, 216 corrections, 121 removals: all read correctly |
| `node test/js/vimo_mic_test.cjs`, `vimo_voice_test.cjs`, `capture_interop_test.cjs` | 27, 22, 10 passed |
| `mic_continuity.cjs`, `companion_delivery.cjs`, `bridge_test.cjs` | passed, passed, 36 passed |
| Firestore rules, emulator (`voice_training_rules_test.cjs`) | 48 checks passed |
| `pytest` (`tools/voice_training/tests`, `tools/voice_review/tests`) | 18 passed |
| `flutter analyze` | no errors or warnings |

- **Found by the talks and fixed:** "மூணே கால்" was entered as 0.25 and "அஞ்சே முக்கால்" as 0.75; "அரை லிட்டர் கம்மியா அஞ்சு லிட்டர்" as 0.5. "இல்ல ஏழு லிட்டர்", "அத பன்னெண்டா மாத்து", "கண்மணி இல்ல லட்சுமி", "மொத்தம் எவ்வளவு" and "பால் கறக்கல" were not understood. "ஐநூறு ரூபாய்" was not taken out of kept text.
- **Fetching the conversations:** tested against a stand-in for GitHub that runs the real encryption step of the workflow.
- **Not verified:** a real iPhone, and Tamil hearing by the real live model. The talks test what VIMO makes of the words, not how well the words were heard.

## Status by category

| | Items |
|---|---|
| **Verified** (automated) | Everything listed above |
| **Verified on the owner's real bridge (2026-12-17, `checkLiveSetup`)** | `gemini-transcribe-live-1` lists `bidiGenerateContent` for the owner's free key (HTTP 200); Google issued a one-use token with the top-level `bidiGenerateContentSetup` lock (HTTP 200); billing off; GEMINI_LIVE_ENABLED on |
| **Implemented, not verified** | Against real Google: live session setup over the WebSocket, Tamil/Tanglish accuracy, interim cumulative/delta semantics, latency on iPhone Safari and the Home Screen app, Bluetooth/phone-call interruptions with live words on |
| **Blocked** | Real-device tests and real-API tests: no iPhone and no key in this environment (owner action) |
| **Not built** (future) | Provisional cow/litres preview under the live words; on-device VIMO model; automatic `gemini-4-live` trial |
| **Failed** | None |
