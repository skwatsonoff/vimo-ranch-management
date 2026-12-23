import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/main.dart';
import 'package:ranch_management/voice_capture.dart';
import 'package:ranch_management/voice_speaker.dart';
import 'package:ranch_management/voice_speaker_plugin.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_tts');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('plugin voice: Tamil is asked for, the voice starts, the reply ends', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add('${call.method}:${call.arguments}');
      return 1;
    });
    final speaker = PluginSpeaker();
    var heard = 0;
    final outcome = await speaker.speak(
      'சரி, விட்டுட்டேன்.',
      language: 'ta-IN',
      onStart: () => heard++,
    );
    expect(outcome, SpeakOutcome.done);
    expect(heard, 1);
    expect(calls, contains('setLanguage:ta-IN'));
    expect(calls.last, 'speak:சரி, விட்டுட்டேன்.');
    expect(await speaker.speaks('ta-IN'), isTrue);
  });

  test('plugin voice: a phone without speech fails instead of hanging', () async {
    final speaker = PluginSpeaker();
    expect(await speaker.speaks('ta-IN'), isNull);
    expect(await speaker.voices(), isEmpty);
    expect(
      await speaker.speak('சரி', language: 'ta-IN'),
      SpeakOutcome.failed,
    );
  });

  test('long Tamil replies get the time they need, stuck ones do not hold the mic', () {
    expect(speakingLimit('ம்ம்?'), const Duration(seconds: 4));
    expect(speakingLimit('அ' * 100).inSeconds, 16);
    expect(speakingLimit('அ' * 900), const Duration(seconds: 24));
  });

  test('live words: Tamil and English show, neighbouring scripts wait', () {
    expect(liveWordsToShow('  மைனா  5 லிட்டர் ', 'ta-IN'), 'மைனா 5 லிட்டர்');
    expect(liveWordsToShow('Maina 5 litre', 'ta-IN'), 'Maina 5 litre');
    expect(liveWordsToShow('மைனா add பண்ணு', 'ta-IN'), 'மைனா add பண்ணு');
    for (final other in ['మైనా 5', 'മൈന 5', 'मैना 5', 'ಮೈನಾ 5', 'ไมนา', 'майна']) {
      expect(liveWordsToShow(other, 'ta-IN'), isEmpty, reason: other);
    }
    expect(liveWordsToShow('मैना 5', 'hi-IN'), 'मैना 5');
  });

  test('the mic coming back after VIMO\'s voice keeps the session open', () async {
    final mic = FakeCaptureBackend();
    final controller = VoiceCaptureController(
      backend: mic,
      speechToText: _Asr(),
      locale: 'ta-IN',
    );
    final seen = <bool>[];
    controller.recoveries.listen(seen.add);
    controller.startFromTap();
    mic.ready();
    await pumpEventQueue();
    controller.pause();
    controller.endSpeaking();
    mic.emit(const CapturePhaseEvent(1, 'recovering', reason: 'track-muted'));
    expect(controller.recovering, isTrue);
    expect(controller.open, isTrue);
    mic.emit(const CapturePhaseEvent(1, 'recovered'));
    expect(controller.recovering, isFalse);
    expect(controller.phase, CapturePhase.listening);
    // It did not come back: an ordinary interruption, nothing left hanging.
    mic.emit(const CapturePhaseEvent(1, 'recovering'));
    mic.emit(const CapturePhaseEvent(1, 'interrupted', reason: 'reopen-NotAllowedError'));
    expect(controller.phase, CapturePhase.interrupted);
    expect(controller.recovering, isFalse);
    await pumpEventQueue();
    expect(seen, [true, false, true, false]);
    await controller.dispose();
  });
}

class _Asr implements SpeechToTextService {
  @override
  String get name => 'none';
  @override
  bool get configured => true;
  @override
  Future<String?> transcribe(
    Uint8List wav, {
    required String locale,
    List<String> hints = const [],
  }) async => null;
}
