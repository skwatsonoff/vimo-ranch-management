/// VIMO's speaking voice: something that says a reply aloud.
///
/// Native apps use the phone's voice through flutter_tts
/// (voice_speaker_plugin.dart). The web uses web/vimo_voice.js
/// (voice_speaker_web.dart), because browser speech has to be unlocked inside
/// a tap and often loses its events.
///
/// The promise every speaker keeps: [VoiceSpeaker.speak] always completes, so
/// a voice problem can never leave the microphone waiting.
library;

/// How one reply ended.
enum SpeakOutcome {
  /// It was spoken to the end.
  done,

  /// It was stopped or replaced on purpose.
  stopped,

  /// The browser wants a tap before VIMO may speak.
  blocked,

  /// This phone could not say it (no such voice, no speech service).
  failed,
}

abstract class VoiceSpeaker {
  /// While a voice screen is open, a tap on it also unlocks the voice.
  void arm();
  void disarm();

  /// Call synchronously inside a tap, before the microphone opens.
  void unlock();

  /// The voices this phone offers: name, locale and what else it tells.
  Future<List<Map<dynamic, dynamic>>> voices();

  /// Whether this phone speaks [language]. Null when it does not say: then
  /// trying is better than guessing.
  Future<bool?> speaks(String language);

  /// Says [text]. [onStart] is called when the voice is really heard.
  Future<SpeakOutcome> speak(
    String text, {
    required String language,
    Map<String, String>? voice,
    void Function()? onStart,
  });

  Future<void> stop();
}

/// How long [text] may take at most, with room for a slow voice.
Duration speakingLimit(String text) =>
    Duration(milliseconds: (3000 + text.length * 130).clamp(4000, 24000));
