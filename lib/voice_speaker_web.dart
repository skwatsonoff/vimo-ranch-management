// Dart side of web/vimo_voice.js.
import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'voice_speaker.dart';

@JS('vimoVoice')
external _Voice? get _voice;

extension type _Voice(JSObject _) implements JSObject {
  external bool get usable;
  external bool get apple;
  external void arm();
  external void disarm();
  external void unlock();
  external void stop();
  external JSPromise<JSString> voices(int waitMs);
  external JSPromise<JSString> speak(
    String text,
    String language,
    String voice,
    double rate,
    JSFunction onStart,
  );
}

VoiceSpeaker? webSpeaker() {
  final voice = _voice;
  return voice == null || !voice.usable ? null : WebSpeaker._(voice);
}

class WebSpeaker implements VoiceSpeaker {
  WebSpeaker._(this._js);
  final _Voice _js;

  @override
  void arm() => _js.arm();
  @override
  void disarm() => _js.disarm();
  @override
  void unlock() => _js.unlock();

  @override
  Future<List<Map<dynamic, dynamic>>> voices() async {
    try {
      final raw = (await _js.voices(700).toDart).toDart;
      return [...(jsonDecode(raw) as List).whereType<Map>()];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<bool?> speaks(String language) async {
    final want = language.toLowerCase().split('-').first;
    final all = await voices();
    final found = all.any((v) {
      final tag = '${v['locale']}'.toLowerCase().replaceAll('_', '-');
      return tag == want || tag.startsWith('$want-');
    });
    if (found) return true;
    // An empty list is only late. iPhones bring a Tamil voice even when
    // Safari does not list it: the language alone picks it.
    return all.isEmpty || _js.apple ? null : false;
  }

  @override
  Future<SpeakOutcome> speak(
    String text, {
    required String language,
    Map<String, String>? voice,
    void Function()? onStart,
  }) async {
    try {
      final spoken = _js.speak(
        text,
        language,
        voice?['name'] ?? '',
        .96,
        (() => onStart?.call()).toJS,
      );
      final outcome = (await spoken.toDart.timeout(
        // The script keeps its own, shorter limits; this is the last resort.
        speakingLimit(text) + const Duration(seconds: 8),
      )).toDart;
      return switch (outcome) {
        'done' => SpeakOutcome.done,
        'stopped' => SpeakOutcome.stopped,
        'blocked' => SpeakOutcome.blocked,
        _ => SpeakOutcome.failed,
      };
    } on TimeoutException {
      _js.stop();
      return SpeakOutcome.failed;
    } catch (_) {
      return SpeakOutcome.failed;
    }
  }

  @override
  Future<void> stop() async => _js.stop();
}
