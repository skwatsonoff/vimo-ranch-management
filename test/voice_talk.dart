// A talk with VIMO on the real voice screen: a scripted microphone and ear,
// and the journal that Claude or ChatGPT reads as the record of what happened.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' hide Ink;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:ranch_management/main.dart';
import 'package:ranch_management/voice_capture.dart';
import 'package:ranch_management/voice_journal.dart';

class _Ear implements SpeechToTextService {
  String? words;
  @override
  String get name => 'scripted';
  @override
  bool get configured => true;
  @override
  Future<String?> transcribe(Uint8List wav, {required String locale, List<String> hints = const []}) async {
    if (words == null) throw const SpeechMissed(CaptureError.offline);
    return words;
  }
}

/// One cow of the test ranch: name in the app, Tamil name, more fields.
typedef TestCow = (String, String, Map<String, Object?>);

class VoiceTalk {
  VoiceTalk(this.tester);
  static MemoryJournalStore journal = MemoryJournalStore();

  final WidgetTester tester;
  final mic = FakeCaptureBackend();
  final _ear = _Ear();
  final spoken = <String>[];
  bool voiceWorks = true;

  static Future<Directory> openBoxes() async {
    final dir = await Directory.systemTemp.createTemp('vimo_talk_');
    Hive.init(dir.path);
    for (final name in backupBoxNames) {
      await Hive.openBox(name);
    }
    return dir;
  }

  static Future<void> reset(List<TestCow> cows) async {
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
    for (final (name, tamil, more) in cows) {
      await Hive.box('animals').add({
        'type': 'cow', 'name': name, 'nameTamil': tamil,
        'status': 'Active', 'gender': 'Female', ...more,
      });
    }
    debugJournalStore = journal = MemoryJournalStore();
  }

  /// [reset] between talks of one test: Hive's writes belong to the test's
  /// own clock, so they are helped along instead of awaited.
  Future<void> begin(List<TestCow> cows) async {
    var ready = false;
    unawaited(reset(cows).then((_) => ready = true));
    for (int i = 0; i < 200 && !ready; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump();
    }
    expect(ready, isTrue, reason: 'the test ranch is ready');
    await open();
  }

  static void done() {
    debugJournalStore = null;
    debugVoiceCapture = false;
    debugCaptureBackend = null;
    debugSpeechToText = null;
  }

  Future<void> open() async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugVoiceCapture = true;
    debugCaptureBackend = () => mic;
    debugSpeechToText = _ear;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter_tts'),
      (call) async {
        if (call.method != 'speak') return 1;
        if (!voiceWorks) throw PlatformException(code: 'tts');
        spoken.add('${call.arguments}');
        return 1;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        supportedLocales: const [Locale('en'), Locale('ta')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const VoiceMilkScreen(),
      ),
    );
    await settle();
    final start = find.byKey(const ValueKey('capture-action'));
    await tester.ensureVisible(start);
    await tester.tap(start);
    await tester.pump();
    mic.ready();
    await settle();
  }

  /// The owner says [words] (null: the words never come back). Returns what
  /// the journal has about it.
  Future<Json> say(String? words) async {
    _ear.words = words;
    final gen = mic.openGeneration!;
    mic.emit(CapturePhaseEvent(gen, 'speech-start'));
    await tester.pump(const Duration(milliseconds: 200));
    mic.emit(CapturePhaseEvent(gen, 'speech-end'));
    mic.speak(gen);
    await settle();
    await tester.pump(const Duration(seconds: 2));
    final turns = record?['turns'] as List? ?? const [];
    return turns.isEmpty ? const {} : Json.from(turns.last as Map);
  }

  /// What was kept of this talk.
  Json? get record => journal.visits.values.lastOrNull;

  /// All that VIMO did in [turn], such as `entry_added Kanmani 5.0`.
  static List<String> did(Json turn) => [
    for (final a in (turn['did'] as List? ?? const []).cast<Map>())
      [a['act'], a['cow'], a['litres']].where((v) => v != null).join(' '),
  ];

  static String answer(Json turn) =>
      (turn['vimo'] as List? ?? const []).cast<Map>().map((l) => '${l['say']}').join(' ');

  Future<void> close() async {
    await _drain();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
    await _drain();
  }

  Future<void> _drain() async {
    for (int i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
    }
  }

  Future<void> settle() async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
  }
}
