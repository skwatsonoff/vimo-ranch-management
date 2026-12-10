import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/main.dart';
import 'package:ranch_management/voice_capture.dart';

Uint8List wav(int samples) => Uint8List(44 + samples * 2);

void main() {
  test('not ready: says unavailable and never calls the bridge', () async {
    var calls = 0;
    final stt = GeminiSpeechToText(
      ready: () => false,
      call: (op, fields) async {
        calls++;
        return {};
      },
    );
    expect(stt.configured, isFalse);
    await expectLater(
      stt.transcribe(wav(16000), locale: 'ta-IN'),
      throwsA(isA<SpeechServiceFailure>().having((e) => e.error, 'error', CaptureError.recognitionUnavailable)),
    );
    expect(calls, 0);
  });

  test('sends one WAV sentence with hints and opt-in; returns clean text', () async {
    late Map<String, Object?> sent;
    late String sentOp;
    final stt = GeminiSpeechToText(
      ready: () => true,
      call: (op, fields) async {
        sentOp = op;
        sent = fields;
        return {'ok': true, 'schema': 'vimo.hear.v1', 'text': '  லட்சுமி   5 லிட்டர் '};
      },
    );
    final text = await stt.transcribe(wav(16000), locale: 'ta-IN', hints: ['லட்சுமி', ' ', 'x' * 41]);
    expect(text, 'லட்சுமி 5 லிட்டர்');
    expect(sentOp, 'hear');
    expect(sent['geminiVoiceOptIn'], true);
    expect(sent['locale'], 'ta-IN');
    expect(sent['hints'], ['லட்சுமி']);
    expect((sent['audio'] as String).isNotEmpty, isTrue);
    expect(stt.name, 'gemini-bridge');
  });

  test('one call: the milk reading and the audio are kept (memory only) for that sentence', () async {
    GeminiSpeechToText.forgetReadings();
    final reading = {
      'schema': 'vimo.milk.v2',
      'intent': 'milk_record',
      'uncertain': false,
      'entries': [
        {'cow': 'லட்சுமி', 'litres': 5},
      ],
    };
    final stt = GeminiSpeechToText(
      ready: () => true,
      call: (op, fields) async => {'schema': 'vimo.hear.v1', 'text': 'லட்சுமி 5 லிட்டர்', 'reading': reading},
    );
    final audio = wav(16000);
    expect(await stt.transcribe(audio, locale: 'ta-IN', hints: ['லட்சுமி']), 'லட்சுமி 5 லிட்டர்');
    final kept = GeminiSpeechToText.readingFor('லட்சுமி  5 லிட்டர்');
    expect(kept?.reading, reading);
    expect(kept?.names, ['லட்சுமி']);
    expect(GeminiSpeechToText.readingFor('லட்சுமி 5 லிட்டர்'), isNull, reason: 'taken once');
    // The confirmed entry's words may carry VIMO's own corrections.
    expect(GeminiSpeechToText.clipFor('Lakshmi 5 லிட்டர்', (t) => t.replaceAll('லட்சுமி', 'Lakshmi')), same(audio));
    expect(GeminiSpeechToText.clipFor('லட்சுமி 5 லிட்டர்', (t) => t), isNull, reason: 'taken once');
  });

  test('forgetting clears audio and readings', () async {
    final stt = GeminiSpeechToText(
      ready: () => true,
      call: (op, fields) async => {'schema': 'vimo.hear.v1', 'text': 'கண்மணி 3 லிட்டர்'},
    );
    await stt.transcribe(wav(8000), locale: 'ta-IN');
    GeminiSpeechToText.forgetReadings();
    expect(GeminiSpeechToText.clipFor('கண்மணி 3 லிட்டர்', (t) => t), isNull);
    expect(GeminiSpeechToText.readingFor('கண்மணி 3 லிட்டர்'), isNull);
  });

  test('empty, off-schema or oversized answers are "not understood"', () async {
    for (final reply in [
      {'schema': 'vimo.hear.v1', 'text': '  '},
      {'schema': 'other', 'text': 'x'},
      {'schema': 'vimo.hear.v1', 'text': 'x' * 401},
      {'schema': 'vimo.hear.v1'},
    ]) {
      final stt = GeminiSpeechToText(ready: () => true, call: (op, fields) async => reply);
      expect(await stt.transcribe(wav(8000), locale: 'ta-IN'), isNull);
    }
  });

  test('too long or too short audio is not sent', () async {
    var calls = 0;
    final stt = GeminiSpeechToText(
      ready: () => true,
      call: (op, fields) async {
        calls++;
        return {};
      },
    );
    expect(await stt.transcribe(Uint8List(10), locale: 'ta-IN'), isNull);
    expect(await stt.transcribe(wav(16000 * 16), locale: 'ta-IN'), isNull);
    expect(calls, 0);
  });

  test('bridge errors: a passing hiccup is a "missed" sentence, the rest end the session', () async {
    Future<Object> errorFor(Object thrown) async {
      final stt = GeminiSpeechToText(ready: () => true, call: (op, fields) async => throw thrown);
      try {
        await stt.transcribe(wav(8000), locale: 'ta-IN');
      } on SpeechMissed catch (e) {
        return ('missed', e.error);
      } on SpeechServiceFailure catch (e) {
        return ('failed', e.error);
      }
      fail('no failure');
    }

    // The day's free limit is used up: stop, the screen says so.
    expect(await errorFor(StateError('quota')), ('failed', CaptureError.quota));
    // Gemini busy or overloaded (503), slow or no network: only this sentence
    // is lost; the listener keeps going and asks to say it again.
    expect(await errorFor(StateError('busy')), ('missed', CaptureError.recognitionUnavailable));
    expect(await errorFor(StateError('overloaded')), ('missed', CaptureError.recognitionUnavailable));
    expect(await errorFor(StateError('unavailable')), ('missed', CaptureError.recognitionUnavailable));
    expect(await errorFor(TimeoutException('slow')), ('missed', CaptureError.offline));
    expect(await errorFor(Exception('XMLHttpRequest error.')), ('missed', CaptureError.offline));
    // Setup problems are not fixed by speaking again.
    expect(await errorFor(StateError('billing')), ('failed', CaptureError.recognitionUnavailable));
    expect(await errorFor(StateError('consent')), ('failed', CaptureError.recognitionUnavailable));
  });

  test('without a bridge or opt-in, the default service is not configured', () {
    VoiceDriveState.reset();
    expect(GeminiSpeechToText().configured, isFalse);
    expect(voiceSpeechToText().name, 'gemini-bridge');
    expect(voiceSpeechToText().configured, isFalse);
  });
}
