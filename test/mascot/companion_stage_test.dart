// VIMO shows one fitting move for each activity, never a parade of them.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/mascot/companion_moves.dart';
import 'package:ranch_management/mascot/companion_stage.dart';
import 'package:ranch_management/mascot/lip_sync.dart';
import 'package:ranch_management/voice_session.dart';

void main() {
  group('one activity, one pose', () {
    const expected = {
      VoiceState.micConnecting: CompanionPose.calm,
      VoiceState.needsTap: CompanionPose.calm,
      VoiceState.listening: CompanionPose.calm,
      VoiceState.hearing: CompanionPose.hear,
      VoiceState.transcribing: CompanionPose.hear,
      VoiceState.processing: CompanionPose.think,
      VoiceState.thinking: CompanionPose.think,
      VoiceState.speaking: CompanionPose.talk,
      VoiceState.asking: CompanionPose.ask,
      VoiceState.confirming: CompanionPose.ask,
      VoiceState.softIdle: CompanionPose.rest,
      VoiceState.error: CompanionPose.calm,
      VoiceState.offline: CompanionPose.calm,
      VoiceState.quotaExhausted: CompanionPose.calm,
      VoiceState.interrupted: CompanionPose.calm,
    };
    for (final MapEntry(:key, :value) in expected.entries) {
      test('${key.name} → ${value.name}', () => expect(companionPose(key), value));
    }

    test('only a new entry and a saved report are celebrated', () {
      for (final event in VoiceEventKind.values) {
        expect(companionPlay(event), switch (event) {
          VoiceEventKind.entryDrafted => CompanionPlay.joy,
          VoiceEventKind.reportSaved => CompanionPlay.hug,
          _ => null,
        }, reason: event.name);
      }
    });

    test('mouth shapes follow the sounds', () {
      expect(companionMouth(Viseme.aa, .9), 'open');
      expect(companionMouth(Viseme.u, .3), 'round');
      expect(companionMouth(Viseme.o, .6), 'round');
      expect(companionMouth(Viseme.ei, .4), 'wide');
      expect(companionMouth(Viseme.mbp, .9), isNull, reason: 'ம, ப close the lips');
      expect(companionMouth(Viseme.aa, 0), isNull, reason: 'silence');
    });
  });

  group('on the screen', () {
    late ValueNotifier<VoiceEventKind?> events;
    late LipSync lips;

    setUp(() {
      events = ValueNotifier(null);
      lips = LipSync();
    });
    tearDown(() {
      events.dispose();
      lips.dispose();
    });

    CompanionStageState stage(WidgetTester tester) =>
        tester.state<CompanionStageState>(find.byType(CompanionStage));

    Future<void> show(
      WidgetTester tester,
      VoiceState state, {
      CompanionPlay? first,
      bool live = true,
      bool reduced = false,
      bool light = false,
    }) async {
      await tester.runAsync(CompanionArt.load);
      await tester.pumpWidget(
        Center(
          child: SizedBox(
            width: 204,
            height: 184,
            child: CompanionStage(
              state: state,
              events: events,
              lips: lips,
              first: first,
              live: live,
              reduced: reduced,
              light: light,
              fallback: const SizedBox.shrink(),
            ),
          ),
        ),
      );
    }

    /// Lets the display and the picture decoder run side by side.
    Future<List<String>> run(WidgetTester tester, int ms) async {
      final seen = <String>[];
      for (var t = 0; t < ms; t += 20) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
        await tester.pump(const Duration(milliseconds: 20));
        final now = stage(tester).playing?.name ?? stage(tester).picture;
        if (seen.isEmpty || seen.last != now) seen.add(now);
      }
      return seen;
    }

    testWidgets('opening: one wave, then calm; no jump, no hug, no dance', (tester) async {
      await show(tester, VoiceState.micConnecting, first: CompanionPlay.wave);
      final seen = await run(tester, 4000);
      expect(seen.first, 'wave');
      expect(seen.where((s) => s == 'wave').length, 1);
      expect(seen.skip(1).toSet().difference({'calm', 'calm_smile'}), isEmpty, reason: '$seen');
    });

    testWidgets('the owner speaks: hand to the ear, at once, even during the wave', (tester) async {
      await show(tester, VoiceState.listening, first: CompanionPlay.wave);
      await run(tester, 400);
      expect(stage(tester).playing, CompanionPlay.wave);
      await show(tester, VoiceState.hearing);
      final seen = await run(tester, 600);
      expect(stage(tester).playing, isNull);
      expect(stage(tester).pose, CompanionPose.hear);
      expect(seen.last, startsWith('hear'));
    });

    testWidgets('a slow phone: the jump is cut short, not stretched', (tester) async {
      await show(tester, VoiceState.listening);
      await run(tester, 100);
      events.value = VoiceEventKind.entryDrafted;
      await tester.pump();
      var ms = 0;
      // A picture only every 100 ms instead of every 25: 5.2 s for them all.
      for (; ms < 5000 && stage(tester).playing != null; ms += 20) {
        if (ms % 100 == 0) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 12)));
        }
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(ms, inInclusiveRange(1300, 1600 + 1300 + 400 + 100));
    });

    testWidgets('an entry: one jump, then the mouth follows the reply', (tester) async {
      await show(tester, VoiceState.listening);
      await run(tester, 100);
      events.value = VoiceEventKind.entryDrafted;
      await tester.pump();
      expect(stage(tester).playing, CompanionPlay.joy);
      lips
        ..prepare('மணிக்கு ஆறு லிட்டர் சேர்த்தேன்', null)
        ..start();
      await show(tester, VoiceState.speaking);
      // The latest start, the jump itself and the longest it may lag behind.
      await run(tester, 1600 + 1300 + 400 + 100);
      expect(stage(tester).playing, isNull, reason: 'one jump is enough');
      expect(stage(tester).pose, CompanionPose.talk);
      final shapes = <String?>{};
      for (var i = 0; i < 60; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 14)));
        await tester.pump(const Duration(milliseconds: 20));
        shapes.add(stage(tester).mouth);
      }
      expect(shapes.length, greaterThan(2), reason: '$shapes');
      lips.stop();
      await run(tester, 120);
      expect(stage(tester).mouth, isNull, reason: 'silent voice, closed mouth');
    });

    testWidgets('undo, correction and offline are not celebrated', (tester) async {
      await show(tester, VoiceState.listening);
      await run(tester, 60);
      for (final event in [
        VoiceEventKind.entryUndone,
        VoiceEventKind.entryCorrected,
        VoiceEventKind.networkLost,
      ]) {
        events.value = event;
        await tester.pump();
        expect(stage(tester).playing, isNull, reason: event.name);
      }
    });

    testWidgets('not understood: VIMO leans in for a moment, then is calm again', (tester) async {
      await show(tester, VoiceState.listening);
      await run(tester, 60);
      events.value = VoiceEventKind.offTopic;
      expect(await run(tester, 600), contains('ask'));
      await run(tester, 3400);
      expect(stage(tester).picture, startsWith('calm'));
    });

    testWidgets('Reduce Motion and slow phones: a still picture instead of the clip', (tester) async {
      for (final reduced in [true, false]) {
        await show(tester, VoiceState.listening, reduced: reduced, light: !reduced);
        await run(tester, 60);
        events.value = null;
        events.value = VoiceEventKind.entryDrafted;
        await run(tester, 300);
        expect(stage(tester).picture, 'joy');
        await run(tester, 1400);
        expect(stage(tester).picture, startsWith('calm'));
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('hidden: the right picture and no clock at all', (tester) async {
      await show(tester, VoiceState.hearing, live: false, first: CompanionPlay.wave);
      await tester.pumpAndSettle();
      expect(stage(tester).picture, 'hear');
      expect(stage(tester).playing, isNull);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('Reduce Motion asks for no frame while nothing changes', (tester) async {
      await show(tester, VoiceState.listening, reduced: true);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
      await show(tester, VoiceState.asking, reduced: true);
      await tester.pumpAndSettle();
      expect(stage(tester).picture, 'ask');
    });
  });
}
