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

  test('bridge errors map to quota, offline or unavailable', () async {
    Future<CaptureError> errorFor(Object thrown) async {
      final stt = GeminiSpeechToText(ready: () => true, call: (op, fields) async => throw thrown);
      try {
        await stt.transcribe(wav(8000), locale: 'ta-IN');
      } on SpeechServiceFailure catch (e) {
        return e.error;
      }
      fail('no failure');
    }

    expect(await errorFor(StateError('quota')), CaptureError.quota);
    expect(await errorFor(StateError('busy')), CaptureError.quota);
    expect(await errorFor(TimeoutException('slow')), CaptureError.offline);
    expect(await errorFor(StateError('billing')), CaptureError.recognitionUnavailable);
    expect(await errorFor(StateError('consent')), CaptureError.recognitionUnavailable);
  });

  test('without a bridge or opt-in, the default service is not configured', () {
    VoiceDriveState.reset();
    expect(GeminiSpeechToText().configured, isFalse);
    expect(voiceSpeechToText().name, 'gemini-bridge');
    expect(voiceSpeechToText().configured, isFalse);
  });
}
