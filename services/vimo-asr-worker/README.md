# VIMO குரல் → எழுத்து (Cloudflare Workers AI, இலவசம்)

iPhone app-இன் ஒரு வாக்கியக் குரலை (≤ 15 வினாடி, 16 kHz WAV) எழுத்தாக்கும் சிறு சேவை.
`services/vimo-asr` (Python) உள்ள அதே `POST /v1/transcribe` → `vimo.asr.v1` ஒப்பந்தம்; app-க்கு `VIMO_ASR_URL` மட்டும் போதும்.

* **செலவு:** Cloudflare **Workers Free** plan மட்டும். Workers AI தினசரி இலவச அளவு 10,000 neurons
  (`whisper-large-v3-turbo` ≈ 46.63 neurons/நிமிடம் → தினம் சுமார் 200 நிமிடக் குரல்). அளவு முடிந்தால் **பிழை மட்டும், கட்டணம் இல்லை**;
  app “பிறகு முயலுங்கள்” + கையால் பதிவு காட்டும். Workers Paid-க்கு மாற்ற வேண்டாம்; card சேர்க்க வேண்டாம்.
* **அனுமதி:** Firebase ID token இங்கே சரிபார்க்கப்படுகிறது (Google public keys, issuer, audience, expiry);
  ranch உறுப்பினர் நிலையை அந்த நபரின் சொந்த token-உடன் Firestore-இல் படிக்கிறது. App முகவரிகளிலிருந்து (CORS) மட்டும்.
* **தனியுரிமை:** குரல் அந்தக் கோரிக்கையின் நினைவகத்தில் மட்டும்; log, சேமிப்பு, cache எதுவும் இல்லை (`no-store`, observability அணைப்பு).
  Cloudflare: “Zero data retention”, “does not use Customer Content … to train AI models” (2026-12-07 சரிபார்த்தது).
* **வரம்பு:** ஒருவருக்கு நிமிடத்துக்கு 20.

Model: `@cf/openai/whisper-large-v3-turbo` (OpenAI Whisper, MIT). Wrangler 4.171.1-இல் சரிபார்த்தது.

சோதனை: `node services/vimo-asr-worker/test/worker_test.mjs`
Deploy (Cloudflare API token, `Workers Scripts:Edit` + `Workers AI:Read`): `npx wrangler@4.171.1 deploy`
