# VIMO குரல் bridge (பதிப்பு 2) — Google Drive & இலவச Gemini

இந்த bridge உங்கள் சொந்த Google கணக்கில் இயங்கும் Apps Script. VIMO-வின் கற்றல் தரவு உங்கள் தனிப்பட்ட Drive-இல் மட்டுமே இருக்கும். **Access code இனி இல்லை**: ஒவ்வொரு கோரிக்கையும் உள்நுழைந்த நபரின் Firebase அடையாளத்துடன் வரும். அவர் உங்கள் ranch உறுப்பினரா என்பதை Firestore விதிகள் சரிபார்க்கும்.

## 1. ஒருமுறை அமைப்பு (iPhone Safari, “Request Desktop Website”)

1. [Google Apps Script](https://script.google.com/home) → பழைய VIMO project-ஐத் திறங்கள் (அல்லது **New project**).
2. [Code.gs](Code.gs) முழுவதையும் editor-இல் ஒட்டி Save.
3. **Project Settings → Show “appsscript.json” manifest file in editor** இயக்கி, [appsscript.json](appsscript.json) உள்ளடக்கத்தை ஒட்டி Save.
   இது கேட்கும் அனுமதிகள்: Drive-இல் **இந்த script உருவாக்கிய கோப்புகள் மட்டும்** (`drive.file`), வெளி இணைப்பு, Cloud billing/project-ஐ **படிக்க மட்டும்**.
   (Google-இன் `DriveApp` முழு Drive அனுமதி கேட்கும்; அதனால் இந்த script Drive REST API-ஐ `drive.file` உடன் பயன்படுத்துகிறது. Manifest-இல் உள்ள **Drive advanced service** Drive API-ஐ இயக்க மட்டுமே.)
4. **Project Settings → Script properties**:
   - `FIREBASE_PROJECT_ID` = `my-ranch-sync`
   - `FIREBASE_WEB_API_KEY` = VIMO app-இன் பொது Web API key (`lib/firebase_options.dart` → web `apiKey`; இது ரகசியம் அல்ல)
   - பழைய `VIMO_ACCESS_CODE` இருந்தால் **நீக்குங்கள்**.
5. Editor-இல் `setupVimoFolder` தேர்வு செய்து **Run**. Google அனுமதி கேட்கும் — உங்கள் கணக்கைத் தேர்ந்தெடுங்கள். உங்கள் Drive-இல் **VIMO AI** என்ற தனிப்பட்ட folder உருவாகும். அதை யாருடனும் share செய்ய வேண்டாம்; public ஆக்க வேண்டாம்.
6. **Triggers (கடிகாரக் குறி) → Add Trigger** → function `rebuildAliases`, event source **Time-driven**, **Day timer**. (மாட்டுப் பெயர் கற்றல் தினமும் தானாக நடக்கும்.)
7. **Deploy → Manage deployments → Edit (பென்சில்) → Version: New version → Deploy**. (புதிய deployment என்றால்: **Web app**, Execute as **Me**, Who has access **Anyone**.) `/exec` என முடியும் URL-ஐ நகலெடுங்கள்.
8. VIMO-வில் **Settings → VIMO குரல்** → URL ஒட்டி **Google Drive இணை**. “Google Drive இணைந்தது” வர வேண்டும்.

## 2. இலவச Gemini (விருப்பம்; இயல்பாக அணைந்திருக்கும்)

Gemini **மூன்றும்** இருந்தால் மட்டுமே அழைக்கப்படும்: (1) `GEMINI_ENABLED` = `true`, (2) அந்த நபர் VIMO குரல் திரையில் Gemini-ஐத் தேர்ந்தெடுத்தார், (3) ஒவ்வொரு அழைப்புக்கும் முன் project-இல் billing அணைந்துள்ளது என உறுதி. சந்தேகம் இருந்தால் ஒரு அழைப்பும் இல்லை.

1. [Google AI Studio → API keys](https://aistudio.google.com/api-keys) — **billing account இணைக்காத தனி project**-இல் key உருவாக்குங்கள். Card சேர்க்க வேண்டாம்.
2. அதே project-இல் [Cloud Console API Library](https://console.cloud.google.com/apis/library)-இல் **API Keys API**, **Cloud Resource Manager API**, **Cloud Billing API**, **Generative Language API** Enable.
3. Script properties: `GEMINI_PROJECT_ID`, `GEMINI_API_KEY` (key-ஐ **இங்கே மட்டும்** — chat-இலோ app-இலோ அல்ல), பிறகு `GEMINI_ENABLED` = `true`.
   - பிறகு Editor-இல் `checkGeminiSetup` தேர்வு செய்து **Run**. ஒவ்வொரு சோதனைக்கும் `OK` அல்லது `FIX` வரி வரும் (key ஒருபோதும் log-இல் வராது); கடைசியில் `READY` வர வேண்டும். AI Studio இப்போது `AQ.` எனத் தொடங்கும் key மட்டுமே தருகிறது; அது சரியானதே.
4. விருப்ப வரம்புகள்: `GEMINI_RANCH_DAILY` (இயல்பு 40), `GEMINI_GLOBAL_DAILY` (இயல்பு 150).

### Gemini உங்கள் குரலைக் கேட்க (iPhone குரல் பதிவு)

மேலே உள்ள Gemini அமைப்பு முடிந்த பிறகு, VIMO-வில் **Settings → VIMO குரல் → “என் குரலுக்கு VIMO AI”** இயக்குங்கள். அதன் பிறகு iPhone-இல் பால் பதிவு செய்யும்போது நீங்கள் பேசும் ஒவ்வொரு வாக்கியமும் (≤ 15 வினாடி) bridge வழியாக Gemini-க்குச் சென்று எழுத்தாகத் திரும்பும் (op `hear`). இந்த அழைப்பின் குரல் Drive-இல் சேமிக்கப்படாது; நீங்கள் உறுதிசெய்த பதிவின் குரல் மாதிரி மட்டும் VIMO AI கற்றலுக்காக உங்கள் Drive-இல் (`audio-opt-in/`) சேமிக்கப்படும். இலவச நிலையில் இந்தக் குரலை Google தன் சேவைகளை மேம்படுத்தப் பயன்படுத்தலாம், ஊழியர்கள் கேட்கலாம் — உரிமையாளர் 2026-12-07 அன்று இதை ஏற்றுக்கொண்டார். குடும்பத்தில் ஒவ்வொருவரும் தங்கள் phone-இல் தாங்களே இயக்க வேண்டும்.
வரம்புகள்: `GEMINI_AUDIO_RANCH_DAILY` (இயல்பு 300), `GEMINI_AUDIO_GLOBAL_DAILY` (இயல்பு 1000). Free Tier-இன் சொந்த வரம்பு முடிந்தால் “இன்றைய குரல் வரம்பு முடிந்தது” + கையால் பதிவு; கட்டணம் இல்லை.

**உடனே அணைக்க:** `GEMINI_ENABLED`-ஐ நீக்குங்கள் (அல்லது `false`). Key-ஐ ரத்து செய்ய: AI Studio → API keys → அந்த key → Delete.
Model: `gemini-3.1-flash-lite` (2026-11-16 அன்று Free Tier விலைப் பக்கத்தில் சரிபார்த்தது). இலவச நிலையில் அனுப்பும் உரையை Google தன் சேவைகளை மேம்படுத்தப் பயன்படுத்தலாம் — அதனால் மாட்டுப் பெயர்கள் C1, C2 என மாற்றப்பட்டே அனுப்பப்படும்; ஒலி ஒருபோதும் அனுப்பப்படாது.

### பேசும்போதே எழுத்து (VIMO Voice 2.0, op `live`; இயல்பாக அணைந்திருக்கும்)

பேசும்போதே சொற்கள் திரையில் வர: `GEMINI_LIVE_ENABLED` = `true` சேர்த்து **Deploy → New version**. பிறகு ஒவ்வொரு phone-இலும் **Settings → VIMO குரல் → "பேசும்போதே எழுத்து (சோதனை)"** இயக்க வேண்டும்.

- Bridge ஒவ்வொரு "கேட்கத் தொடங்கு" தட்டுக்கும் ஒருமுறை மட்டும் பயன்படும், 90 வினாடிக்குள் தொடங்க வேண்டிய, 9 நிமிடத்தில் காலாவதியாகும் token தரும் (`/v1beta/auth_tokens`). அந்த token `gemini-transcribe-live-1` model-க்கும், எழுத்து மட்டும் தரும் அமைப்புக்கும் பூட்டப்பட்டிருக்கும். Key ஒருபோதும் phone-க்கு வராது.
- மேலே உள்ள அதே சோதனைகள் அனைத்தும் (உறுப்பினர், ஒப்புதல், billing அணைந்துள்ளது, model கிடைக்கிறது) + தனி தினசரி வரம்பு: `GEMINI_LIVE_RANCH_DAILY` (இயல்பு 120), `GEMINI_LIVE_GLOBAL_DAILY` (இயல்பு 400).
- விருப்பம்: `GEMINI_LIVE_LANGUAGES` (எ.கா. `en-IN`). காலியாக விட்டால் model மொழியைத் தானே கண்டுபிடிக்கும். ⚠️ இந்த model-இன் மொழிப் பட்டியலில் தமிழ் இல்லை; iPhone-இல் சோதித்த பிறகே பயன்படுத்துங்கள்.
- சரிபார்க்க: Editor-இல் `checkLiveSetup` → **Run**. கடைசியில் `READY: live words can be switched on in the app.` வர வேண்டும் (ஒரு சோதனை token மட்டும்; குரல் இல்லை, செலவு இல்லை).
- Token கிடைக்காவிட்டால் app தானாகப் பழைய `hear` முறைக்கு மாறும்; இரட்டை அனுப்புதல் இல்லை.
- **உடனே அணைக்க:** `GEMINI_LIVE_ENABLED`-ஐ நீக்குங்கள்.
- விவரம்: [`docs/VIMO_VOICE_OWNER_GUIDE_TAMIL.md`](../../docs/VIMO_VOICE_OWNER_GUIDE_TAMIL.md)

## 3. Drive-இல் என்ன இருக்கும்

```
VIMO AI/ranches/<மறைக்கப்பட்ட ranch பெயர்>/
  consent/        ஒவ்வொரு நபரின் ஒப்புதல்
  examples/       உறுதிசெய்த பால் வாக்கியங்கள் (மாற்ற முடியாத கோப்புகள்)
  audio-opt-in/   தனி ஒப்புதல் கொடுத்தவரின் குரல் மாதிரிகள் மட்டும்
  dictionaries/   கற்ற மாட்டுப் பெயர்ப் பதிப்புகள்
  active-manifest.json   செயலில் உள்ள பதிப்பு + checksum
```

சோதனை: `node tools/voice_bridge/bridge_test.cjs`
