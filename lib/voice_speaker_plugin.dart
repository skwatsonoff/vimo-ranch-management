/// VIMO's voice in the Android and iPhone apps, through flutter_tts.
library;

import 'dart:async';

import 'package:flutter_tts/flutter_tts.dart';

import 'voice_speaker.dart';

/// The phone's own voice in the Android and iPhone apps.
class PluginSpeaker implements VoiceSpeaker {
  PluginSpeaker([FlutterTts? tts]) : _tts = tts ?? FlutterTts();

  final FlutterTts _tts;
  bool _ready = false;
  int _turn = 0;
  static const _setup = Duration(seconds: 1);

  @override
  void arm() {}
  @override
  void disarm() {}
  @override
  void unlock() {}

  Future<void> _prepare() async {
    if (_ready) return;
    await _tts.awaitSpeakCompletion(true).timeout(_setup);
    await _tts.setPitch(1).timeout(_setup);
    await _tts.setVolume(1).timeout(_setup);
    await _tts.setSpeechRate(.48).timeout(_setup);
    _ready = true;
  }

  @override
  Future<List<Map<dynamic, dynamic>>> voices() async {
    try {
      final found = await _tts.getVoices.timeout(_setup);
      return found is List ? [...found.whereType<Map>()] : const [];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<bool?> speaks(String language) async {
    try {
      final answer = await _tts.isLanguageAvailable(language).timeout(_setup);
      if (answer is bool) return answer;
      return answer is int ? answer == 1 : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<SpeakOutcome> speak(
    String text, {
    required String language,
    Map<String, String>? voice,
    void Function()? onStart,
  }) async {
    final turn = ++_turn;
    try {
      await _prepare();
      await _tts.setLanguage(language).timeout(_setup);
      if (voice != null) {
        try {
          await _tts.setVoice(voice).timeout(_setup);
        } catch (_) {
          // The language alone still picks a voice of the phone.
        }
      }
      if (turn != _turn) return SpeakOutcome.stopped;
      onStart?.call();
      final answer = await _tts.speak(text).timeout(speakingLimit(text));
      if (turn != _turn) return SpeakOutcome.stopped;
      return answer == 0 || answer == false
          ? SpeakOutcome.failed
          : SpeakOutcome.done;
    } on TimeoutException {
      // The phone never said it was finished; it may well have spoken, so
      // the words are not said a second time.
      if (turn == _turn) await stop();
      return SpeakOutcome.stopped;
    } catch (_) {
      return SpeakOutcome.failed;
    }
  }

  @override
  Future<void> stop() async {
    _turn++;
    try {
      await _tts.stop().timeout(_setup);
    } catch (_) {
      // Nothing was speaking.
    }
  }
}
