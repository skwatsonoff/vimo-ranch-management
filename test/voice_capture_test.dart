import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/voice_capture.dart';

class FakeAsr implements SpeechToTextService {
  final List<Completer<String?>> calls = [];
  bool ready = true;
  @override
  String get name => 'fake';
  @override
  bool get configured => ready;
  @override
  Future<String?> transcribe(
    Uint8List wav, {
    required String locale,
    List<String> hints = const [],
  }) {
    final c = Completer<String?>();
    calls.add(c);
    return c.future;
  }
}

void main() {
  late FakeCaptureBackend mic;
  late FakeAsr asr;
  late VoiceCaptureController voice;
  late List<String> heard;
  late List<Map<String, Object?>> logs;

  setUp(() {
    mic = FakeCaptureBackend();
    asr = FakeAsr();
    heard = [];
    logs = [];
    voice = VoiceCaptureController(
      backend: mic,
      speechToText: asr,
      locale: 'ta-IN',
      log: (t, d) => logs.add({'type': t, ...d}),
    );
    voice.transcripts.listen(heard.add);
  });
  tearDown(() => voice.dispose());

  test(
    'a tap opens the mic synchronously; listening only after ready',
    () async {
      final gen = voice.startFromTap();
      expect(mic.calls, ['start:$gen']);
      expect(voice.phase, CapturePhase.connecting);
      await pumpEventQueue();
      expect(
        voice.phase,
        CapturePhase.connecting,
        reason: 'permission alone is not listening',
      );
      mic.ready();
      await pumpEventQueue();
      expect(voice.phase, CapturePhase.listening);
    },
  );

  test('a sentence is written down and handed to the dialogue', () async {
    final gen = voice.startFromTap();
    mic.ready();
    await pumpEventQueue();
    mic.speak(gen);
    expect(voice.phase, CapturePhase.processing);
    asr.calls.single.complete('கண்மணி அஞ்சு லிட்டர்');
    await pumpEventQueue();
    expect(heard, ['கண்மணி அஞ்சு லிட்டர்']);
    expect(voice.phase, CapturePhase.listening);
    // Diagnostics never carry the words.
    expect(jsonEncode(logs), isNot(contains('கண்மணி')));
  });

  test('refused, blocked, busy, no frames and muted are told apart', () async {
    for (final (code, error) in [
      ('not-allowed', CaptureError.denied),
      ('not-allowed:blocked', CaptureError.blocked),
      ('audio-busy', CaptureError.busy),
      ('no-frames', CaptureError.noFrames),
      ('muted', CaptureError.muted),
      ('policy-blocked', CaptureError.unsupported),
    ]) {
      voice.startFromTap();
      mic.fail(code);
      await pumpEventQueue();
      expect(voice.phase, CapturePhase.error, reason: code);
      expect(voice.error, error, reason: code);
    }
  });

  test(
    'Safari needs one more tap: needsTap, then resumeAudio on that tap',
    () async {
      final gen = voice.startFromTap();
      mic.fail('needs-gesture');
      await pumpEventQueue();
      expect(voice.phase, CapturePhase.needsTap);
      expect(voice.startFromTap(), gen);
      expect(mic.calls.last, 'resumeAudio:$gen');
      mic.ready();
      await pumpEventQueue();
      expect(voice.phase, CapturePhase.listening);
    },
  );

  test('double tap: only the newest start counts', () async {
    final first = voice.startFromTap();
    final firstStart = mic.pendingStart!;
    final second = voice.startFromTap();
    expect(second, greaterThan(first));
    firstStart.completeError(const CaptureFailure('cancelled'));
    await pumpEventQueue();
    expect(voice.phase, CapturePhase.connecting);
    mic.ready();
    await pumpEventQueue();
    expect(voice.phase, CapturePhase.listening);
    expect(voice.generation, second);
  });

  test(
    'interruption drops the late transcript and needs an explicit resume',
    () async {
      final gen = voice.startFromTap();
      mic.ready();
      await pumpEventQueue();
      mic.speak(gen);
      mic.emit(
        CapturePhaseEvent(
          gen,
          'interrupted',
          reason: 'audio-session-interrupted',
        ),
      );
      expect(voice.phase, CapturePhase.interrupted);
      expect(
        voice.interruption!.isCall,
        isFalse,
        reason: 'a browser cannot know it is a call',
      );
      asr.calls.single.complete('கண்மணி அஞ்சு லிட்டர்');
      await pumpEventQueue();
      expect(heard, isEmpty, reason: 'late ASR result after interruption');
      expect(logs.any((l) => l['type'] == 'asr_late_dropped'), isTrue);
      // Events of the old session do nothing.
      mic.speak(gen);
      expect(asr.calls.length, 1);
      // Nothing restarts by itself.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(mic.calls.where((c) => c.startsWith('start:')).length, 1);
      // Resume is a new tap and a new generation.
      final next = voice.startFromTap();
      expect(next, greaterThan(gen));
      mic.ready();
      await pumpEventQueue();
      expect(voice.phase, CapturePhase.listening);
    },
  );

  test('app lifecycle pause interrupts and releases the mic', () async {
    final gen = voice.startFromTap();
    mic.ready();
    await pumpEventQueue();
    voice.interrupt(const CaptureInterruption('lifecycle-paused'));
    expect(mic.calls.last, 'stop:$gen:interrupt-lifecycle-paused');
    expect(voice.phase, CapturePhase.interrupted);
    voice.interrupt(const CaptureInterruption('again'));
    expect(mic.calls.where((c) => c.startsWith('stop')).length, 1);
  });

  test(
    'VIMO speaking gates input, and only the same session listens again',
    () async {
      final gen = voice.startFromTap();
      mic.ready();
      await pumpEventQueue();
      voice.beginSpeaking();
      expect(mic.calls.last, 'gate:$gen:true');
      expect(voice.phase, CapturePhase.speaking);
      voice.endSpeaking();
      expect(mic.calls.last, 'gate:$gen:false');
      voice.beginSpeaking();
      voice.stop();
      voice.endSpeaking(); // a late TTS completion after Stop
      expect(voice.phase, CapturePhase.stopped);
      expect(mic.calls.last, startsWith('stop:'));
    },
  );

  test(
    'no speech service: no mic is opened, the screen says unavailable',
    () async {
      asr.ready = false;
      voice.startFromTap();
      expect(mic.calls, isEmpty);
      expect(voice.error, CaptureError.recognitionUnavailable);
    },
  );

  test('speech service quota or outage stops capture, never retries', () async {
    final gen = voice.startFromTap();
    mic.ready();
    await pumpEventQueue();
    mic.speak(gen);
    asr.calls.single.completeError(
      const SpeechServiceFailure(CaptureError.quota),
    );
    await pumpEventQueue();
    expect(voice.phase, CapturePhase.error);
    expect(voice.error, CaptureError.quota);
    expect(mic.calls.last, 'stop:$gen:asr-quota');
    mic.speak(gen);
    expect(asr.calls.length, 1);
  });

  test('a busy or slow moment loses one sentence, not the session', () async {
    final missed = <CaptureError>[];
    voice.missed.listen(missed.add);
    final gen = voice.startFromTap();
    mic.ready();
    await pumpEventQueue();
    mic.speak(gen);
    asr.calls.single.completeError(
      const SpeechMissed(CaptureError.recognitionUnavailable),
    );
    await pumpEventQueue();
    expect(missed, [CaptureError.recognitionUnavailable]);
    expect(voice.phase, CapturePhase.listening);
    expect(mic.calls.where((c) => c.startsWith('stop')), isEmpty);
    // The next sentence is heard as usual and resets the count.
    mic.speak(gen);
    asr.calls.last.complete('லட்சுமி அஞ்சு லிட்டர்');
    await pumpEventQueue();
    expect(heard, ['லட்சுமி அஞ்சு லிட்டர்']);
    for (var i = 0; i < VoiceCaptureController.missedLimit - 1; i++) {
      mic.speak(gen);
      asr.calls.last.completeError(const SpeechMissed(CaptureError.offline));
      await pumpEventQueue();
    }
    expect(voice.phase, CapturePhase.listening);
  });

  test('three missed sentences in a row stop and say why', () async {
    final gen = voice.startFromTap();
    mic.ready();
    await pumpEventQueue();
    for (var i = 0; i < VoiceCaptureController.missedLimit; i++) {
      mic.speak(gen);
      asr.calls.last.completeError(const SpeechMissed(CaptureError.offline));
      await pumpEventQueue();
    }
    expect(voice.phase, CapturePhase.error);
    expect(voice.error, CaptureError.offline);
    expect(mic.calls.last, 'stop:$gen:asr-offline');
    expect(asr.calls.length, VoiceCaptureController.missedLimit);
    // Words never reach the diagnostics.
    expect(logs.where((l) => l['type'] == 'asr_missed').length, 3);
  });

  test('a delayed reply from a previous route cannot pin processing', () async {
    final first = voice.startFromTap();
    mic.ready();
    await pumpEventQueue();
    mic.speak(first);
    voice.stop();
    final next = voice.startFromTap();
    mic.ready();
    await pumpEventQueue();
    mic.speak(next);
    asr.calls.last.complete('கண்மணி');
    await pumpEventQueue();
    expect(voice.phase, CapturePhase.listening);
    asr.calls.first.complete('old');
    await pumpEventQueue();
    expect(voice.inFlight, 0);
    expect(heard, ['கண்மணி']);
  });

  test('a stuck start times out', () async {
    final v = VoiceCaptureController(
      backend: mic,
      speechToText: asr,
      locale: 'ta-IN',
      startTimeout: const Duration(milliseconds: 30),
    );
    v.startFromTap();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(v.phase, CapturePhase.error);
    expect(v.error, CaptureError.timeout);
    await v.dispose();
  });
}
