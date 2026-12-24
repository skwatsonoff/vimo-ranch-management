// The real voice milk screen on the capture path (iPhone web), driven by a
// fake microphone and a fake speech-to-text service.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' hide Ink;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:ranch_management/main.dart';
import 'package:ranch_management/voice_capture.dart';
import 'package:ranch_management/mascot/living_rig_renderer.dart';
import 'package:ranch_management/voice_session.dart';

class ScriptedAsr implements SpeechToTextService {
  bool ready = true;
  final List<Completer<String?>> calls = [];
  @override
  String get name => 'scripted';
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

class ScreenLive implements LiveWords {
  final List<Completer<LiveTicket>> asks = [];
  @override
  bool get enabled => true;
  @override
  Future<LiveTicket> ticket({List<String> hints = const []}) {
    final c = Completer<LiveTicket>();
    asks.add(c);
    return c.future;
  }
}

void main() {
  late Directory directory;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('vimo_capture_');
    Hive.init(directory.path);
    for (final name in backupBoxNames) {
      await Hive.openBox(name);
    }
  });
  tearDownAll(() async {
    debugVoiceCapture = false;
    debugCaptureBackend = null;
    debugSpeechToText = null;
    await Future.any<void>([
      Hive.close(),
      Future<void>.delayed(const Duration(seconds: 3)),
    ]);
    try {
      await directory.delete(recursive: true);
    } catch (_) {}
  });

  setUp(() async {
    AutoSyncService.stop();
    for (final name in backupBoxNames) {
      await Hive.box(name).clear();
    }
    await Hive.box('settings').putAll({
      'currentRole': 'Admin',
      'currentUser': 'Tester',
      'languageMode': 'Tamil',
      'workspaceSyncEnabled': false,
    });
    for (final cow in ['Kanmani', 'Lakshmi']) {
      await Hive.box('animals').add({
        'type': 'cow',
        'name': cow,
        'status': 'Active',
        'gender': 'Female',
      });
    }
  });

  late FakeCaptureBackend mic;
  late ScriptedAsr asr;
  late List<String> spoken;
  /// 0: the phone refuses to speak.
  var ttsAnswer = 1;
  Future<void> hear(WidgetTester tester, String words) =>
      hearWith(tester, mic, asr, words);

  Future<void> open(WidgetTester tester, {SpeechToTextService? stt}) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    mic = FakeCaptureBackend();
    asr = ScriptedAsr();
    debugVoiceCapture = true;
    debugCaptureBackend = () => mic;
    debugSpeechToText = stt ?? asr;
    spoken = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter_tts'),
      (call) async {
        if (call.method == 'speak') spoken.add('${call.arguments}');
        return call.method == 'speak' && ttsAnswer == 0
            ? throw PlatformException(code: 'tts')
            : 1;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        supportedLocales: const [Locale('en'), Locale('ta')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const VoiceMilkScreen(),
      ),
    );
    await settle(tester);
  }

  final scenarios = <String, Future<void> Function(WidgetTester)>{};

  scenarios['no mic until the tap; listening only after real audio; a sentence is understood'] =
      (tester) async {
        await open(tester);
        expect(find.text('கேட்கத் தொடங்கு'), findsOneWidget);
        expect(
          find.text('கையால் பதிவு'),
          findsOneWidget,
          reason: 'Manual Entry is always there',
        );
        expect(
          mic.calls,
          isEmpty,
          reason: 'opening the screen must not touch the microphone',
        );

        await tapAction(tester);
        await tester.pump();
        expect(mic.calls, ['start:1']);
        expect(
          find.bySemanticsLabel('மைக்குடன் இணைகிறது'),
          findsOneWidget,
          reason: 'permission/connecting, not "listening"',
        );
        expect(
          find.textContaining('இணைகிறது'),
          findsNothing,
          reason: 'said to screen readers only, never written on screen',
        );
        expect(spoken, isEmpty);

        mic.ready();
        await settle(tester);
        // The tap is the wake word: listening for milk straight away.
        expect(spoken.last, contains('மாடும் லிட்டரும்'));
        await hear(tester, 'கண்மணி அஞ்சு லிட்டர்');
        expect(spoken.last, contains('5 லிட்டர் சேர்த்தேன்'));
        expect(
          mic.calls.where((c) => c.startsWith('gate:1:true')),
          isNotEmpty,
          reason: 'input gated while VIMO speaks',
        );
        await close(tester);
      };

  scenarios['interruption: paused card, late transcript dropped, explicit resume'] =
      (tester) async {
        await open(tester);
        await tapAction(tester);
        await tester.pump();
        mic.ready();
        await settle(tester);
        mic.speak(1);
        await tester.pump();
        mic.emit(
          const CapturePhaseEvent(
            1,
            'interrupted',
            reason: 'audio-session-interrupted',
          ),
        );
        await settle(tester);
        expectNoChatter();
        final before = spoken.length;
        asr.calls.last.complete('கண்மணி அஞ்சு லிட்டர்');
        await settle(tester);
        expect(
          spoken.length,
          before,
          reason: 'late result after interruption does nothing',
        );
        expect(find.textContaining('சேர்த்தேன்'), findsNothing);
        final starts = mic.calls.where((c) => c.startsWith('start:')).length;
        await settle(tester);
        expect(
          mic.calls.where((c) => c.startsWith('start:')).length,
          starts,
          reason: 'no automatic restart',
        );

        expect(find.text('மீண்டும் கேள்'), findsOneWidget);
        await tapAction(tester);
        await tester.pump();
        expect(mic.calls.last, startsWith('start:'));
        mic.ready();
        await settle(tester);
        expect(spoken.last, startsWith('கேட்கிறேன்.'));
        await close(tester);
      };

  scenarios['talk that is not a milk entry: stops after three, mic released, resume by tap'] =
      (tester) async {
        await open(tester);
        await tapAction(tester);
        await tester.pump();
        mic.ready();
        await settle(tester);
        await hear(tester, 'இன்னைக்கு மழை வருமா');
        await hear(tester, 'சாப்பிட்டியா');
        expect(find.text('மீண்டும் கேள்'), findsNothing);
        await hear(tester, 'டிவி போடு');
        expect(find.text('மீண்டும் கேள்'), findsOneWidget);
        expectNoChatter();
        expect(
          find.text('டிவி போடு'),
          findsOneWidget,
          reason: 'the conversation stays on screen when listening ends',
        );
        expect(mic.calls.last, startsWith('stop:'), reason: 'microphone released');
        final sent = asr.calls.length;
        await settle(tester);
        expect(asr.calls.length, sent, reason: 'nothing more goes to the speech service');
        await tapAction(tester);
        await tester.pump();
        expect(mic.calls.last, startsWith('start:'));
        mic.ready();
        await settle(tester);
        await hear(tester, 'லட்சுமி மூணு லிட்டர்');
        expect(spoken.last, contains('3 லிட்டர் சேர்த்தேன்'));
        await close(tester);
      };

  scenarios['the iOS permission sheet does not cancel a pending start'] =
      (tester) async {
        await open(tester);
        await tapAction(tester);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        mic.ready();
        await settle(tester);
        expect(spoken.last, startsWith('கேட்கிறேன்.'));
        expect(mic.calls.where((c) => c.startsWith('start:')).length, 1);
        await close(tester);
      };

  scenarios['speech that starts near the idle deadline keeps the same mic'] =
      (tester) async {
        await open(tester);
        await tapAction(tester);
        await tester.pump();
        mic.ready();
        await settle(tester);
        await tester.pump(const Duration(seconds: 37));
        mic.emit(const CapturePhaseEvent(1, 'speech-start'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 5));
        expect(mic.openGeneration, 1);
        await hear(tester, 'லட்சுமி');
        expect(spoken.last, contains('எத்தனை லிட்டர்'));
        expect(mic.calls.where((c) => c.startsWith('start:')).length, 1);
        await close(tester);
      };

  scenarios['no milk entry for a while: VIMO AI rests and stops the microphone'] =
      (tester) async {
        await open(tester);
        await tapAction(tester);
        await tester.pump();
        mic.ready();
        await settle(tester);
        await tester.pump(const Duration(seconds: 45));
        await settle(tester);
        expect(find.text('மீண்டும் கேள்'), findsOneWidget);
        expectNoChatter();
        expect(mic.calls.last, startsWith('stop:'));
        await close(tester);
      };

  scenarios['allowed but no audio frames: actionable message, never "listening"'] =
      (tester) async {
        await open(tester);
        await tapAction(tester);
        await tester.pump();
        mic.fail('no-frames');
        await settle(tester);
        expect(find.text('மைக்கிலிருந்து ஒலி வரவில்லை'), findsOneWidget);
        expect(find.text('மீண்டும் முயற்சி'), findsOneWidget);
        expect(spoken, isEmpty);
        await close(tester);
      };

  scenarios['Safari extra tap: one more tap resumes the same capture'] =
      (tester) async {
        await open(tester);
        await tapAction(tester);
        await tester.pump();
        mic.fail('needs-gesture');
        await settle(tester);
        expect(find.text('கேட்கத் தொடங்கத் தட்டுங்கள்'), findsOneWidget);
        await tapAction(tester);
        await tester.pump();
        expect(mic.calls.last, 'resumeAudio:1');
        mic.ready();
        await settle(tester);
        expect(spoken, isNotEmpty);
        await close(tester);
      };

  scenarios['no speech service: unavailable state, Manual Entry, mic never opened'] =
      (tester) async {
        await open(tester);
        asr.ready = false;
        // Re-open with the service unavailable.
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          MaterialApp(
            supportedLocales: const [Locale('en'), Locale('ta')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const VoiceMilkScreen(),
          ),
        );
        await settle(tester);
        expect(
          find.text('குரல் அறிதல் இன்னும் அமைக்கப்படவில்லை'),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('capture-action')), findsNothing);
        expect(find.text('கையால் பதிவு'), findsOneWidget);
        expect(mic.calls.where((c) => c.startsWith('start')), isEmpty);
        await close(tester);
      };

  scenarios['Gemini path: an unknown name is told, a busy moment asks again'] =
      (tester) async {
        // Gemini's replies, one per sentence, through the real hear client.
        final replies = <Object>[];
        GeminiSpeechToText.forgetReadings();
        await open(
          tester,
          stt: GeminiSpeechToText(
            ready: () => true,
            call: (op, fields) async {
              final next = replies.removeAt(0);
              if (next is Exception || next is Error) throw next;
              return next as Map<String, dynamic>;
            },
          ),
        );
        Future<void> say(Object reply) async {
          replies.add(reply);
          mic.speak(mic.openGeneration ?? 1);
          await tester.pump();
          await settle(tester);
        }

        await tapAction(tester);
        await tester.pump();
        mic.ready();
        await settle(tester);

        // A name that is not in the ranch: say so, then ask which cow.
        await say({
          'schema': 'vimo.hear.v1',
          'text': 'செல்லம் அஞ்சு லிட்டர்',
          'reading': {
            'schema': 'vimo.milk.v2',
            'intent': 'milk_record',
            'uncertain': true,
            'entries': [
              {'cowWords': 'செல்லம்', 'litres': 5},
            ],
          },
        });
        expect(
          spoken.last,
          '"செல்லம்"-ன்னு ஒரு மாடு நம்ம லிஸ்ட்ல இல்ல. 5 லிட்டர் எந்த மாட்டுக்கு?',
        );
        expect(find.textContaining('சேர்த்தேன்'), findsNothing);

        // Gemini busy (503) for a moment: one polite "say it again",
        // still listening, the question still open.
        await say(StateError('overloaded'));
        expect(spoken.last, 'சரியா கேட்கல. இன்னொரு தடவை சொல்லுங்க.');
        expect(mic.calls.last, isNot(startsWith('stop:')));

        // The answer completes the same entry.
        // (Lakshmi already has 3 L from an earlier scenario: VIMO asks.)
        await say({'schema': 'vimo.hear.v1', 'text': 'லட்சுமி'});
        expect(
          spoken.last,
          'லட்சுமிக்கு ஏற்கனவே 3 லிட்டர் இருக்கு. இன்னும் 5 லிட்டர் சேர்க்கவா?',
        );
        await say({'schema': 'vimo.hear.v1', 'text': 'ஆமா'});
        expect(spoken.last, contains('5 லிட்டர் சேர்த்தேன்'));
        await close(tester);
      };

  scenarios['dots while the sentence is written down; the words replace them'] =
      (tester) async {
        await open(tester);
        await tapAction(tester);
        await tester.pump();
        mic.ready();
        await settle(tester);
        mic.speak(1);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('live-words')), findsOneWidget);
        expectNoChatter();
        asr.calls.last.complete('கண்மணி அஞ்சு லிட்டர்');
        await settle(tester);
        expect(find.byKey(const ValueKey('live-words')), findsNothing);
        expect(find.text('கண்மணி அஞ்சு லிட்டர்'), findsOneWidget);
        await close(tester);
      };

  scenarios['not understood: VIMO says so aloud; it is written only if the phone is silent'] =
      (tester) async {
        for (final answer in [1, 0]) {
          ttsAnswer = answer;
          await open(tester);
          await tapAction(tester);
          await tester.pump();
          mic.ready();
          await settle(tester);
          mic.speak(1);
          await tester.pump();
          asr.calls.last.completeError(
            const SpeechMissed(CaptureError.recognitionUnavailable),
          );
          await settle(tester);
          await settle(tester);
          expect(spoken.any((t) => t.startsWith('சரியா கேட்கல')), isTrue);
          expect(
            find.textContaining('சரியா கேட்கல'),
            answer == 1 ? findsNothing : findsOneWidget,
          );
          expect(mic.calls.last, 'gate:1:false', reason: 'listening again');
          await close(tester);
        }
        ttsAnswer = 1;
      };

  scenarios['leaving the screen releases the microphone'] = (tester) async {
    await open(tester);
    await tapAction(tester);
    await tester.pump();
    mic.ready();
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    expect(
      mic.calls.any((c) => c.startsWith('stop:') && c.contains('navigation')),
      isTrue,
    );
    await close(tester);
  };

  scenarios['live words: shown while speaking, never acted on; final words saved once'] =
      (tester) async {
        final live = ScreenLive();
        debugLiveWords = live;
        addTearDown(() => debugLiveWords = null);
        await open(tester);
        await tapAction(tester);
        await tester.pump();
        expect(mic.calls, ['start:1', 'expectLive:1']);
        live.asks.single.complete(
          const LiveTicket('wss://generativelanguage.googleapis.com/ws/x', 't', '{"model":"m"}'),
        );
        mic.ready();
        await settle(tester);
        expect(mic.calls, contains('connectLive:1'));
        mic.liveWords(1, 'partial', text: 'கண்மணி');
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('live-words')),
            matching: find.text('கண்மணி'),
          ),
          findsOneWidget,
          reason: 'interim words on screen',
        );
        expect(mic.calls.where((c) => c.startsWith('endSilence')), isEmpty,
            reason: 'no full entry yet: normal pause');
        mic.liveWords(1, 'partial', text: 'கண்மணி அஞ்சு லிட்டர்');
        await tester.pump(const Duration(milliseconds: 100));
        expect(mic.calls, contains('endSilence:1:450'), reason: 'a full entry ends sooner');
        // Waiting long after the interim words: nothing is acted on.
        await settle(tester);
        await settle(tester);
        expect(find.textContaining('சேர்த்தேன்'), findsNothing);
        expect(asr.calls, isEmpty, reason: 'never a second transcription');
        mic.speakLive(1, 1);
        await tester.pump();
        mic.liveWords(1, 'final', text: 'கண்மணி அஞ்சு லிட்டர்');
        await settle(tester);
        // The final words entered the normal dialogue: an earlier scenario
        // already saved 5 L for Kanmani, so the existing duplicate guard asks.
        expect(spoken.last, contains('ஏற்கனவே 5 லிட்டர் இருக்கு'));
        expect(asr.calls, isEmpty);
        await close(tester);
      };

  test('Tamil voice respects locale, quality, gender and explicit choice', () {
    const voices = [
      {'name': 'English', 'locale': 'en-IN', 'gender': 'female'},
      {'name': 'A', 'locale': 'ta-IN', 'gender': 'male'},
      {'name': 'B', 'locale': 'ta_IN', 'gender': 'female', 'quality': 'enhanced'},
      {'name': 'C', 'locale': 'ta-IN', 'gender': 'female'},
    ];
    expect(preferredTamilVoice(voices, '')?['name'], 'B');
    expect(preferredTamilVoice(voices, 'C')?['name'], 'C');
    expect(preferredTamilVoice([voices.first], ''), isNull);
  });

  testWidgets('enabled living screen stays interactive without loading the dance', (tester) async {
    await tester.runAsync(() => Hive.box('settings').putAll({
      accountSetting('mascotLab'): true,
      accountSetting('vimoLivingMascot'): true,
    }));
    await open(tester);
    final stage = find.byType(LivingRigRenderer);
    expect(stage, findsOneWidget);
    expect(tester.widget<LivingRigRenderer>(stage).state, isNot(VoiceState.listening));
    expect(find.byType(HtmlElementView), findsNothing);
    expect(find.byWidgetPredicate((w) => w.runtimeType.toString() == '_VoiceOrb'), findsNothing);
    expect(find.text('கையால் பதிவு'), findsOneWidget);
    expect(mic.calls, isEmpty);
    await tester.ensureVisible(stage);
    await tester.pump();
    await tester.tap(stage);
    await tester.pump();
    expect(mic.calls, ['start:1']);
    expect(tester.widget<LivingRigRenderer>(stage).state, isNot(VoiceState.listening));
    mic.ready();
    await settle(tester);
    expect(find.byType(HtmlElementView), findsNothing);
    expect(tester.widget<LivingRigRenderer>(stage).lips!.playing,isFalse);
    await close(tester);
  });

  testWidgets('capture path on the real voice screen', (tester) async {
    for (final entry in scenarios.entries) {
      await entry.value(tester);
    }
  });
}

/// The words the owner asked to be gone: what VIMO is doing is seen and
/// heard, not written.
void expectNoChatter() {
  for (final words in [
    'பேசுகிறது',
    'நிறுத்தியது',
    'நிறுத்தப்பட்டது',
    'இடைநிறுத்த',
    'ஓய்வில்',
    'அழைப்பில்',
    'புரிந்துகொள்கிறேன்',
    'Gemini',
  ]) {
    expect(find.textContaining(words), findsNothing, reason: words);
  }
}

/// One sentence heard: the fake mic delivers audio, the fake service
/// writes it down.
Future<void> hearWith(
  WidgetTester tester,
  FakeCaptureBackend mic,
  ScriptedAsr asr,
  String words,
) async {
  final gen = mic.openGeneration ?? 1;
  mic.speak(gen);
  await tester.pump();
  asr.calls.last.complete(words);
  await settle(tester);
}

Future<void> tapAction(WidgetTester tester) async {
  final button = find.byKey(const ValueKey('capture-action'));
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
}

/// Closes the screen and lets Hive writes from the fake clock finish.
Future<void> close(WidgetTester tester) async {
  await drain(tester);
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 30));
  await drain(tester);
}

Future<void> drain(WidgetTester tester) async {
  for (int i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump();
  }
}

Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}
