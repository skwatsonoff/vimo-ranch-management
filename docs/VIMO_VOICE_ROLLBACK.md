# VIMO Voice 2.0 — Rollback

Live words are additive and **off by default**. Rolling back never touches milk records, settings, consent, Drive learning data or any other feature.

| Level | How | Takes effect | Affects |
|---|---|---|---|
| 1. One phone | Settings → VIMO குரல் → turn off **பேசும்போதே எழுத்து (சோதனை)** | next tap on "கேட்கத் தொடங்கு" | that phone only |
| 2. Whole ranch | Apps Script → Project Settings → Script properties → delete `GEMINI_LIVE_ENABLED` | the next ticket request (immediately) | everyone; the app falls back to sentence-by-sentence by itself |
| 3. All Gemini | delete `GEMINI_ENABLED` | immediately | voice then shows "not set up" and offers manual entry (existing behaviour) |
| 4. Code | `git revert <Voice 2.0 commit>` on `main`, then the existing "Deploy VIMO web" workflow runs | after deploy | restores the exact previous code |

After level 4, the old bridge code still works with the new app and vice versa: the app only asks for op `live` when the bridge's `status` says `liveSwitch: true`, and the old `Code.gs` never says that.

Data safety: live words only change **how the words are heard**. Saving still goes through the unchanged `saveVoiceMilkEntries` path, after the owner confirms. No data migration was made.
