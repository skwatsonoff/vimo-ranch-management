import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' hide Ink;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:ranch_management/main.dart';
import 'package:ranch_management/mic_permission.dart';
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';

import 'fake_mic_backend.dart';

/// The phone's recogniser, scripted: [hear] delivers one spoken sentence.
class FakeSpeech extends SpeechToTextPlatform {
  int listens = 0;
  String? locale;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<bool> initialize({
    debugLogging = false,
    List<SpeechConfigOption>? options,
  }) async => true;

  @override
  Future<bool> listen({
    String? localeId,
    partialResults = true,
    onDevice = false,
    int listenMode = 0,
    sampleRate = 0,
    SpeechListenOptions? options,
  }) async {
    listens++;
    locale = localeId;
    onStatus?.call('listening');
    return true;
  }

  @override
  Future<void> stop() async => onStatus?.call('done');

  @override
  Future<void> cancel() async {}

  @override
  Future<List<dynamic>> locales() async => [];

  void fail(String code) {
    onError?.call(jsonEncode({'errorMsg': code, 'permanent': true}));
    onStatus?.call('done');
  }

  void hear(String words) {
    onTextRecognition?.call(
      jsonEncode({
        'alternates': [
          {'recognizedWords': words, 'confidence': .9},
        ],
        'resultType': 2,
      }),
    );
    onStatus?.call('done');
  }
}

/// One recogniser for every test, as in the app: the speech plugin binds
/// its callbacks to the platform only on its first start.
final sharedSpeech = FakeSpeech();

/// Lets Hive writes started under the test's fake clock finish, so the next
/// test's set-up is not left waiting on them.
Future<void> drainHive(WidgetTester tester) async {
  for (int i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump();
  }
}

void main() {
  late Directory directory;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('vimo_voice_');
    Hive.init(directory.path);
    for (final name in backupBoxNames) {
      await Hive.openBox(name);
    }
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
  });
  tearDownAll(() async {
    AutoSyncService.stop();
    // Draft writes started inside the widget test's fake clock never finish;
    // they hold Hive's write queue, so closing must not wait on them.
    await Future.any<void>([
      Hive.close(),
      Future<void>.delayed(const Duration(seconds: 3)),
    ]);
    try {
      await directory.delete(recursive: true);
    } catch (_) {}
  });

  test('Tamil phrasing of cow names', () {
    expect(tamilDative('மைனா'), 'மைனாவுக்கு');
    expect(tamilDative('பொன்னி'), 'பொன்னிக்கு');
    expect(tamilDative('ராஜன்'), 'ராஜனுக்கு');
    expect(tamilQuestion('மைனா'), 'மைனாவா');
    expect(tamilQuestion('பொன்னி'), 'பொன்னியா');
  });

  test(
    'voice entries save as milk records with their own time and session',
    () async {
      for (final (id, name) in [('C001', 'Maina'), ('C002', 'Ponni')]) {
        await Hive.box('animals').add({
          'id': id,
          'name': name,
          'type': 'cow',
          'status': 'Active',
          'gender': 'Female',
        });
      }
      final morning = DateTime(2026, 11, 5, 6, 12);
      final evening = DateTime(2026, 11, 5, 17, 40);
      final draft = [
        VoiceMilkEntry(
          id: '1',
          cow: 'Maina',
          litres: 5,
          at: morning,
          heard: 'மைனா 5 லிட்டர்',
        ),
        VoiceMilkEntry(
          id: '2',
          cow: 'Ponni',
          litres: 2.5,
          at: evening,
          heard: '',
        ),
      ];
      final saved = await Future.wait([
        saveVoiceMilkEntries(draft),
        saveVoiceMilkEntries(draft),
      ]);
      expect(saved.reduce((a, b) => a + b), 2);
      expect(await saveVoiceMilkEntries(draft), 0);
      final rows = Hive.box('milk_records').values.map(asMap).toList();
      expect(rows, hasLength(2));
      expect(rows[0]['cow'], 'Maina');
      expect(rows[0]['cowId'], 'animal_c001');
      expect(rows[0]['quantity'], 5);
      expect(rows[0]['date'], '2026-11-05');
      expect(rows[0]['time'], '06:12');
      expect(rows[0]['session'], 'Morning');
      expect(rows[0]['source'], 'voice');
      expect(rows[0].containsKey('voiceText'), isFalse);
      expect(rows[1]['session'], 'Evening');
      expect(Hive.box('settings').get('voiceMilkDraft'), isNull);
    },
  );

  test(
    'a malformed voice batch leaves valid rows and draft untouched',
    () async {
      await Hive.box(
        'animals',
      ).add({'id': 'C001', 'name': 'Maina', 'type': 'cow'});
      final now = DateTime.now();
      final good = VoiceMilkEntry(
        id: 'valid',
        cow: 'Maina',
        litres: 5,
        at: now,
        heard: '',
      );
      for (final (cow, litres, session) in [
        ('Unknown', 5.0, 'Morning'),
        ('Maina', double.nan, 'Morning'),
        ('Maina', 100.0, 'Morning'),
        ('Maina', 5.0, 'Noon'),
      ]) {
        final invalid = VoiceMilkEntry(
          id: 'invalid',
          cow: cow,
          litres: litres,
          at: now,
          heard: '',
          session: session,
        );
        await expectLater(
          saveVoiceMilkEntries([good, invalid]),
          throwsStateError,
        );
        expect(milkRows(), isEmpty);
      }
      expect(CloudSyncService.isLocalSetting('voiceMilkDraft'), isTrue);
    },
  );

  testWidgets(
    'a whole milking by voice: wake, add, ask, confirm, finish, save',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final cow in ['Maina', 'Ponni', 'Meena']) {
        await tester.runAsync(
          () => Hive.box('animals').add({
            'type': 'cow',
            'name': cow,
            'status': 'Active',
            'gender': 'Female',
          }),
        );
      }
      // Not milking: a calf and a bull.
      for (final (name, type, gender) in [
        ('Rani', 'calf', 'Female'),
        ('Raja', 'cow', 'Male'),
      ]) {
        await tester.runAsync(
          () => Hive.box('animals').add({
            'type': type,
            'name': name,
            'status': 'Active',
            'gender': gender,
          }),
        );
      }
      final speech = sharedSpeech..listens = 0;
      SpeechToTextPlatform.instance = speech;
      MicPermission.backend = FakeMicBackend(statuses: [MicAccess.granted]);
      final spoken = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter_tts'),
        (call) async {
          if (call.method == 'speak') spoken.add('${call.arguments}');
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
      Future<void> settle() async {
        for (int i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 250));
          expect(tester.takeException(), isNull);
        }
      }

      Future<void> say(String words) async {
        speech.hear(words);
        await settle();
      }

      await settle();
      expect(speech.locale, 'ta-IN');
      expect(spoken.last, contains('ஹே விமோ'));

      // Talk nearby without the wake word is ignored.
      await say('இன்னைக்கு மழை வருமா');
      expect(spoken.last, contains('ஹே விமோ'));

      await say('ஹே விமோ');
      expect(spoken.last, 'ம்ம்?');

      await say('மைனா 5 லிட்டர் ஆட் பண்ணு');
      expect(spoken.last, contains('5 லிட்டர் சேர்த்தேன்'));

      // "5 இல்லை 6": the entry just added is corrected, not duplicated.
      await say('5 இல்லை 6 லிட்டர்');
      expect(spoken.last, contains('6 லிட்டர் என்று மாற்றினேன்'));

      // Asleep again: talk nearby changes nothing, his name with a question or
      // a correction wakes him and is answered at once.
      await tester.pump(const Duration(seconds: 20));
      await settle();
      final before = spoken.length;
      await say('மைனா 9 லிட்டர் குடுக்குமாம்');
      expect(spoken, hasLength(before));
      await say('ஹே விமோ மொத்தம் எவ்வளவு');
      expect(spoken.last, 'இதுவரை 1 மாட்டுக்கு 6 லிட்டர்.');
      expect(spoken, hasLength(before + 1));

      // Milk sold to a person is never taken as milking.
      await say('செல்விக்கு 2 லிட்டர் பால் விற்றேன்');
      expect(spoken.last, contains('விற்பனை'));

      // A name that only sounds close is confirmed first.
      await say('mena 3 litre');
      expect(spoken.last, 'மீனாவா? மீனாவுக்கு 3 லிட்டர் சேர்க்கவா?');
      await say('ஆமா');
      expect(spoken.last, 'மீனாவுக்கு 3 லிட்டர் சேர்த்தேன்.');

      // A missing amount is asked for.
      await say('பொன்னி');
      expect(spoken.last, 'பொன்னிக்கு எத்தனை லிட்டர்?');
      await say('ரெண்டரை');
      expect(spoken.last, 'பொன்னிக்கு 2.5 லிட்டர் சேர்த்தேன்.');

      // A missing cow is asked for.
      await say('4 லிட்டர்');
      expect(spoken.last, '4 லிட்டர் எந்த மாட்டுக்கு?');
      await say('வேண்டாம்');
      expect(spoken.last, contains('விட்டுட்டேன்'));

      // A calf or a bull: VIMO says why there is no milk for it.
      await say('ராணி 3 லிட்டர்');
      expect(spoken.last, contains('கன்னுக்குட்டி'));
      expect(spoken.last, endsWith('3 லிட்டர் எந்த மாட்டுக்கு?'));
      await say('வேண்டாம்');
      expect(spoken.last, contains('விட்டுட்டேன்'));
      await say('ராஜா 2 லிட்டர்');
      expect(spoken.last, contains('காளை'));
      await say('வேண்டாம்');
      expect(spoken.last, contains('விட்டுட்டேன்'));

      await say('பால் கறந்து முடிச்சிட்டேன்');
      expect(spoken.last, contains('மொத்தம் 3 மாட்டுக்கு 11.5 லிட்டர்'));
      expect(find.text('சேமி'), findsOneWidget);
      expect(find.text('11.5 L'), findsWidgets);
      expect(Hive.box('milk_records').isEmpty, isTrue);

      await tester.runAsync(() => tester.tap(find.text('சேமி')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(Hive.box('milk_records').isEmpty, isTrue);
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('milk-session-Morning')));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await settle();
      final rows = Hive.box('milk_records').values.map(asMap).toList();
      expect(
        {for (final row in rows) row['cow']: row['quantity']},
        {'Maina': 6, 'Meena': 3, 'Ponni': 2.5},
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      // Let the recogniser's own pause timer run out.
      await tester.pump(const Duration(seconds: 15));
      await drainHive(tester);
    },
  );

  Future<FakeSpeech> openVoice(
    WidgetTester tester,
    FakeMicBackend mic, {
    List<String>? spoken,
    List<String> cows = const ['Maina'],
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final cow in cows) {
      await tester.runAsync(
        () => Hive.box('animals').add({
          'type': 'cow',
          'name': cow,
          'status': 'Active',
          'gender': 'Female',
        }),
      );
    }
    final speech = sharedSpeech..listens = 0;
    SpeechToTextPlatform.instance = speech;
    MicPermission.backend = mic;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter_tts'),
      (call) async {
        if (call.method == 'speak') spoken?.add('${call.arguments}');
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
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    return speech;
  }

  Future<void> closeVoice(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 15));
    await drainHive(tester);
  }

  testWidgets(
    'which cow: the name as registered, "first", "ரெண்டாவது" or "1" answers',
    (tester) async {
      final spoken = <String>[];
      // Two cows that sound the same: one written in Tamil, one in English.
      final speech = await openVoice(
        tester,
        FakeMicBackend(statuses: [MicAccess.granted]),
        spoken: spoken,
        cows: ['செவ்வாள', 'Chevala'],
      );
      Future<void> settle() async {
        for (int i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 250));
          expect(tester.takeException(), isNull);
        }
      }

      Future<void> say(String words) async {
        speech.hear(words);
        await settle();
      }

      await say('ஹே விமோ');
      // Names the ear cannot tell apart are asked by place.
      const byPlace =
          'முதல் செவ்வாளவா, ரெண்டாவது செவலாவா? '
          '"முதல்" இல்ல "ரெண்டாவது"னு சொல்லுங்க.';

      // The owner's screenshot: the exact name used to be asked again, forever.
      await say('மொத மொத மாடு செவ்வாளை');
      expect(spoken.last, byPlace);
      expect(find.text('1 · செவ்வாள'), findsOneWidget);
      expect(find.textContaining('2 · '), findsOneWidget);
      await say('செவ்வாள');
      expect(spoken.last, 'செவ்வாளவுக்கு எத்தனை லிட்டர்?');
      await say('5');
      expect(spoken.last, 'செவ்வாளவுக்கு 5 லிட்டர். சேர்க்கவா?');
      await say('ஆமா');
      expect(spoken.last, 'செவ்வாளவுக்கு 5 லிட்டர் சேர்த்தேன்.');

      // "ரெண்டாவது" picks the second cow offered, with its amount.
      await say('சேவலா 3 லிட்டர்');
      expect(spoken.last, byPlace);
      await say('ரெண்டாவது');
      expect(spoken.last, 'செவலாவுக்கு 3 லிட்டர். சேர்க்கவா?');
      await say('ஆமா');
      expect(spoken.last, 'செவலாவுக்கு 3 லிட்டர் சேர்த்தேன்.');

      // Not picked: asked again by place; then "first one" answers.
      await say('சேவலா 4 லிட்டர்');
      expect(spoken.last, byPlace);
      await say('சேவலா');
      expect(spoken.last, byPlace);
      await say('first one');
      expect(spoken.last, contains('இன்னும் 4 லிட்டர் சேர்க்கவா?'));
      expect(spoken.last, startsWith('செவ்வாளவுக்கு'));
      await say('ஆமா');
      expect(spoken.last, 'செவ்வாளவுக்கு 4 லிட்டர் சேர்த்தேன்.');

      // A bare number picks by place; "ரெண்டு லிட்டர்" stays an amount.
      await say('சேவலா');
      expect(spoken.last, byPlace);
      await say('ரெண்டு லிட்டர்');
      expect(spoken.last, byPlace);
      await say('2');
      expect(spoken.last, contains('இன்னும் 2 லிட்டர் சேர்க்கவா?'));
      expect(spoken.last, startsWith('செவலாவுக்கு'));
      await say('ஆமா');
      expect(spoken.last, 'செவலாவுக்கு 2 லிட்டர் சேர்த்தேன்.');

      await say('பால் கறந்து முடிச்சிட்டேன்');
      expect(spoken.last, contains('மொத்தம் 2 மாட்டுக்கு 14 லிட்டர்'));
      expect(find.text('14 L'), findsWidgets);

      // Saved to the right cows, nothing to the cow that was not picked.
      await tester.runAsync(() => tester.tap(find.text('சேமி')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('milk-session-Morning')));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await settle();
      final rows = Hive.box('milk_records').values.map(asMap).toList();
      final totals = <Object?, num>{};
      for (final row in rows) {
        totals[row['cow']] =
            (totals[row['cow']] ?? 0) + (row['quantity'] as num);
      }
      expect(rows, hasLength(4));
      expect(totals, {'செவ்வாள': 9, 'Chevala': 5});

      await closeVoice(tester);
    },
  );

  testWidgets('names that only sound close: asked by name, then by place', (
    tester,
  ) async {
    final spoken = <String>[];
    final speech = await openVoice(
      tester,
      FakeMicBackend(statuses: [MicAccess.granted]),
      spoken: spoken,
      cows: ['Sevvalai', 'Sevvala'],
    );
    Future<void> say(String words) async {
      speech.hear(words);
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.takeException(), isNull);
      }
    }

    await say('ஹே விமோ');
    await say('Sevvalai 3 litre');
    expect(spoken.last, 'செவ்வலையா செவ்வலாவா?');
    await say('sevalay');
    expect(
      spoken.last,
      'முதல் செவ்வலையா, ரெண்டாவது செவ்வலாவா? '
      '"முதல்" இல்ல "ரெண்டாவது"னு சொல்லுங்க.',
    );
    expect(find.text('1 · செவ்வலை'), findsOneWidget);
    await say('1');
    expect(spoken.last, 'செவ்வலைக்கு 3 லிட்டர். சேர்க்கவா?');
    await say('ஆமா');
    expect(spoken.last, 'செவ்வலைக்கு 3 லிட்டர் சேர்த்தேன்.');

    await say('முடிஞ்சது');
    await tester.runAsync(() => tester.tap(find.text('சேமி')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('milk-session-Morning')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await say('');
    final rows = Hive.box('milk_records').values.map(asMap).toList();
    expect(
      [for (final row in rows) (row['cow'], row['quantity'])],
      [('Sevvalai', 3)],
    );

    await closeVoice(tester);
  });

  testWidgets('after a permission error, tapping the mic asks again', (
    tester,
  ) async {
    // Allowed at first; the phone later takes it back ("Only this time").
    final mic = FakeMicBackend(
      statuses: [MicAccess.granted, MicAccess.denied],
      requests: [MicAccess.granted],
    );
    final speech = await openVoice(tester, mic);
    expect(mic.requestCalls, 0);
    final listensBefore = speech.listens;

    speech.fail('error_insufficient_permissions');
    for (int i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(find.text('அனுமதி கொடு'), findsOneWidget);

    await tester.tap(find.byIcon(CupertinoIcons.mic_slash_fill).first);
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    // The pop-up was requested, not only a restart of listening.
    expect(mic.requestCalls, 1);
    expect(find.text('அனுமதி கொடு'), findsNothing);
    expect(speech.listens, greaterThan(listensBefore));
    await closeVoice(tester);
  });

  testWidgets('blocked for good: the card offers Settings', (tester) async {
    final mic = FakeMicBackend(statuses: [MicAccess.permanentlyDenied]);
    await openVoice(tester, mic);
    expect(find.text('Settings திற'), findsOneWidget);
    await tester.tap(find.text('Settings திற'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(mic.settingsCalls, 1);
    expect(mic.requestCalls, 0);
    await closeVoice(tester);
  });

  testWidgets('VIMO allowed but the speech service is not', (tester) async {
    final mic = FakeMicBackend(statuses: [MicAccess.granted]);
    final speech = await openVoice(tester, mic);
    speech.fail('error_insufficient_permissions');
    for (int i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(find.textContaining('குரல் அறிதல் சேவைக்கு'), findsOneWidget);
    expect(find.text('Settings திற'), findsOneWidget);
    await closeVoice(tester);
  });

  testWidgets('a blocked browser shows the site settings steps', (
    tester,
  ) async {
    final mic = FakeMicBackend(
      statuses: [MicAccess.permanentlyDenied],
      platform: 'web',
    );
    await openVoice(tester, mic);
    expect(find.textContaining('Site settings'), findsOneWidget);
    expect(find.text('மீண்டும் முயற்சி'), findsOneWidget);
    await closeVoice(tester);
  });

  testWidgets('offline voice turned on without a pack works as before', (
    tester,
  ) async {
    await tester.runAsync(
      () => Hive.box('settings').put('voiceOfflineBeta', true),
    );
    final mic = FakeMicBackend(statuses: [MicAccess.granted]);
    final speech = await openVoice(tester, mic);
    expect(speech.listens, greaterThan(0));
    speech.hear('ஹே விமோ மைனா 5 லிட்டர்');
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(find.text('5 L'), findsWidgets);
    await closeVoice(tester);
  });
}
