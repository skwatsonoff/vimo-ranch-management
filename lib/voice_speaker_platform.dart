/// The browser's voice (web/vimo_voice.js) on the web, none elsewhere.
library;

export 'voice_speaker_stub.dart'
    if (dart.library.js_interop) 'voice_speaker_web.dart';
