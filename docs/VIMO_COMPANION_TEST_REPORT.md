# Living companion • 21 December 2026

**தமிழில் சுருக்கம்** — சோதனை branch-ல் குரல், நேரலை எழுத்து, மைக் இடைவேளை, ஓவிய இயக்கம் ஆகியவை இணைக்கப்பட்டுள்ளன. ஓவியம் இன்னும் முதல் வரைவு. உரிமையாளரின் சோதனை முடிவுகள் கிடைக்கவில்லை. வெளியீடு செய்யவில்லை.

## English technical appendix

[Baseline](VIMO_COMPANION_BASELINE.md) • [Architecture and limits](VIMO_COMPANION_ARCHITECTURE.md) • [Phone guide](VIMO_COMPANION_OWNER_GUIDE_TAMIL.md) • [Rollback](VIMO_COMPANION_ROLLBACK.md)

| Automated check | Main snapshot | First complete rig check | Recovery and telemetry revision |
|---|---:|---:|---:|
| GitHub Actions | [50663748473](https://github.com/skwatsonoff/vimo-ranch-management/actions/runs/50663748473) | [50713740744](https://github.com/skwatsonoff/vimo-ranch-management/actions/runs/50713740744) | [50715106957](https://github.com/skwatsonoff/vimo-ranch-management/actions/runs/50715106957) |
| Flutter passed | 386 | 443 | 445 |
| Analyzer infos | 58 | 59 | 57 |
| Bridge | 31 | 36 | 36 |
| Playwright mic | 25 | 27 | 27 |
| Dart–JS interop | 9 | 9 | 9 |
| Synthetic continuity | 4 | 5 | 8 |
| Delivery checks | — | 1 | 1 |
| Release web build | Passed | Passed | Passed |

The P9 release-check run [50715774555](https://github.com/skwatsonoff/vimo-ranch-management/actions/runs/50715774555) confirmed the same 445 passing tests and 57 infos on b272a69.

[50753206929](https://github.com/skwatsonoff/vimo-ranch-management/actions/runs/50753206929) passed 448 Flutter tests including the screen integration, immediate mouth rest and rapid transcript turns. The [review frames](../test/mascot/goldens/README.md) capture a later eyelid revision. The comparison suite reads reviewed PNGs without regenerating expectations. See the [branch checks](https://github.com/skwatsonoff/vimo-ranch-management/actions/workflows/flutter-checks.yml?query=branch%3Aastra%2Fvimo-living-companion) for the latest test counts.

The original analysis policy permits info diagnostics. The Flutter command in this repository is flutter analyze --no-fatal-infos --no-pub. Release verification uses flutter build web --release --no-pub --no-wasm-dry-run. The local workspace had no Flutter SDK. Full Flutter, browser, interop and build results are from branch Actions. The synthetic checks use time and audio doubles. Intermediate rig commits failed on ambiguous Dart decimal expressions. fe8785e corrected those errors. The subsequent telemetry revision failed analysis on a dropdown callback inferred as Object. 2bd674d explicitly typed it as RenderTier. No test was removed or weakened. The Python training suite also ran in the checks. No paid dependency, real AI request, service deployment or ranch write was needed for verification.

### Reproducible art check

Verified (automated) — Rebuilt the three WebP atlases (211,700, 210,388 and 126,046 bytes), versioned mesh JSON and 16-colour palette from source drawings in an empty output directory. All produced files matched byte-for-byte in this environment. The builder now creates its rig output folder. The rest reconstruction returned the recorded histogram and face-edge statistics. These scores compare different poses and cannot establish identity. Manual checks of fingers, layer seams, expression, silhouette and clothing in motion remain necessary.

### Root causes

Each status applies to the precise scope in its row. A simulated result gives no physical-device guarantee.

| ID | Status | Evidence and limits |
|---|---|---|
| RC-1 | Verified (automated) | Renderer tap test excludes HtmlElementView across enum states. A real Voice Milk widget test enables the drawing, starts the fake microphone with a tap, and checks for the legacy widget and platform view. Old media remains in the rollback path. Full app DOM verification is outstanding. |
| RC-2 | Verified (automated) | V2 fake-player tests cover missing start, failure, cancel and stale starts. Physical silence is not measurable from web callbacks. |
| RC-3 | Verified (automated) | Browser Tamil selection rejects missing voices. English transliteration needs explicit opt-in in V2. |
| RC-4 | Implemented, not verified | Gesture priming, voice list refresh and timeout. Cold Safari playback awaits device evidence. |
| RC-5 | Blocked | Speaker route, volume and echo cancellation require the owner's iPhone and AirPods. |
| RC-6 | Implemented, not verified | Best-effort silent-mode preference. Recording can require a different audio session. No switch detection. |
| RC-7 | Implemented, not verified | Explicit device choice takes precedence. Consent, bridge and Gemini switches gate the default. Requires a real account check. |
| RC-8 | Verified (automated) | Ten controller ticket cycles using fakes, repeated final ignored, lost result recovered from one held WAV. The two-reopen policy survives only outside on-demand mode. |
| RC-9 | Verified (automated) | Fixed tail scroll layout at 320, 390 and 430 logical pixels. The top edge fades with overflow. Rapid turns keep the previous final for 2.5 s within available space. Newest words take priority on overflow. |
| RC-10 | Implemented, not verified | Flagged soft idle with local wake, hard release and off-topic path. Synthetic wake tests do not exercise the entire Flutter timer and permission chain. |
| RC-11 | Verified (automated) | Simulated healthy route stays live. A detected broken route retries once with a known grant. Unknown permission requires a tap. Calls and unexplained mute still interrupt. |
| RC-12 | Implemented, not verified | The same stream survives synthetic pauses. New visits, hard stops and Home Screen permission prompts are controlled by the browser. |
| RC-13 | Blocked | Opt-in Android capture exists. Family-phone restart, first-word and beep measurements are missing. |
| RC-14 | Verified (automated) | PCM split and 250 ms overlap join test. Actual Tamil long-form recognition accuracy is unmeasured. |
| RC-15 | Verified (automated) | Tier simulations include low-tier blinks, breath, buffer reuse and bounded motion. |
| RC-16 | Implemented, not verified | Regular and Bold Tamil font files total 148,348 bytes. Cold offline font rendering has no device capture. |
| RC-17 | Implemented, not verified | Draft and successful persistence have different feedback. No end-to-end injected Hive/Firestore failure check of the overlay. |
| RC-18 | Implemented, not verified | Read-only projection and event priorities are tested in part. Some pose variants and interaction events remain lab-only. |

### Global acceptance

| Criterion | Status | Remaining evidence |
|---|---|---|
| Enabled mascot excludes video and animated WebP | Implemented, not verified | Renderer, feature-enabled Voice Milk widget and source selection covered. Full signed-in browser DOM and asset-request assertion still needed. |
| All state rows, immediate interruption | Blocked | Shared poses remain. Full hand, expression, spin and cuddle artwork and performance approval are missing. |
| Honest mouth movement | Implemented, not verified | Playback lifecycle and estimated timing tested. 200 generated Tamil cases check initial closures only. No real bank exists to compute the 40-line MBP score. No phoneme-accuracy claim. |
| Live text | Implemented, not verified | Widget tail layout and controller partial isolation covered. Six [pixel references](../test/mascot/goldens/README.md) cover interim and final words. A full fake-mic-to-Flutter browser flow is outstanding. |
| Continuity | Implemented, not verified | Simulations cover 30 one-minute pauses and ten controller reopens. No 30-minute device report or measured 700 ms response. |
| Cost | Verified (automated) | Mock bridge refuses billing, unknown models, access failures, free input and exhausted quota. Live project status is untested. |
| Performance | Implemented, not verified | Asset budgets pass. Pixel references cover 36 sampled poses. Owner approval, profile snapshots, measured GPU costs and phone FPS remain outstanding. |
| Regression safety | Verified (automated) | Existing Flutter and bridge suites retained. No marketplace edits. Physical sync, roles and offline device behaviour still need smoke tests. |

### Owner evidence

**Blocked** — No new phone test was supplied for this branch. Historical reports on other builds were excluded. All twenty phone checks are in the owner guide. Never infer audible sound from volume settings or browser events.

| Device and mode | Tier | Requested state | p50 / p95 ms | Late intervals | Status |
|---|---|---|---|---|---|
| iPhone 14 Pro Max Safari | — | idle / speaking / saved | — | — | Blocked |
| iPhone 14 Pro Max Home Screen | — | idle / speaking / saved | — | — | Blocked |
| Family Android Chrome | — | idle / speaking / saved | — | — | Blocked |

A lab speaking pose without audio intentionally leaves the mouth at rest. Ticker and browser interval samples are distinct. Recheck under real speech and a save on a test account. A web refresh target cannot be guaranteed. The app does not alter browser feature flags.

### Documentation rechecked

The [standard pricing table](https://aistudio.google.com/docs/pricing#gemini-3.8-flash-tts) lists free-tier input and output for Flash and Flash-Lite TTS. [Speech generation](https://aistudio.google.com/docs/speech-generation) lists Tamil. This does not establish account availability or quota. Billing must stay off. [Apps Script version management](https://developers.google.com/apps-script/concepts/deployments) is separate from a web release. [WebKit 272226](https://bugs.webkit.org/show_bug.cgi?id=272226) cannot establish the owner's iPhone refresh rate.
