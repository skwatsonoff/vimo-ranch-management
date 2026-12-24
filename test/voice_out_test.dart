import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/main.dart';

import 'package:ranch_management/voice_diagnostics.dart' show VoiceEvent;
import 'package:ranch_management/voice_speaker.dart' show SpeakOutcome;

void main() {
  test('diagnostic export excludes text, arbitrary metadata and unrelated events',(){
    final result=companionMetrics([
      VoiceEvent(DateTime.utc(2026),'capture_diag',{'firstPartialMs':462,'text':'மணி','tier':'மணி'}),
      VoiceEvent(DateTime.utc(2026),'heard',{'ms':9988}),
    ]);
    expect(result,contains('462'));
    expect(result,isNot(contains('மணி')));
    expect(result,isNot(contains('9988')));
  });
  test('audio cancellation signals the painted mouth before another tick', () async {
    final out = VoiceOut();
    final done = Completer<SpeakOutcome>();
    final states = <double>[];
    out.lips.addListener(() => states.add(out.lips.jaw));
    final result = out.say('ஆமா', (start) {
      start(0);
      return done.future;
    }, stop: () {});
    out.lips.sample(70);
    expect(out.lips.jaw, greaterThan(0));
    out.cancel();
    expect(states, [0]);
    expect(out.lips.playing, isFalse);
    done.complete(SpeakOutcome.done);
    expect(await result, SpeakOutcome.stopped);
    expect(states, [0]);
    out.lips.dispose();
    out.status.dispose();
  });

  test('no start means not heard, even if the phone says it is done', () async {
    final out = VoiceOut();
    expect(
      await out.say('தமிழ்', (_) async => SpeakOutcome.done, stop: () {}),
      SpeakOutcome.failed,
    );
    expect(out.status.value, SpeechStatus.failed);
  });

  test('cancel is synchronous, stops the sound once, and late callbacks stay cancelled', () async {
    final out = VoiceOut();
    final done = Completer<SpeakOutcome>();
    late void Function(int) start;
    var stops = 0, starts = 0;
    final result = out.say(
      'வாங்க',
      (f) {
        start = f;
        return done.future;
      },
      stop: () => stops++,
      onStart: () => starts++,
    );
    expect(out.status.value, SpeechStatus.preparing);
    start(100);
    expect(out.status.value, SpeechStatus.playing);
    out.cancel();
    out.cancel();
    start(100);
    done.complete(SpeakOutcome.done);
    expect(await result, SpeakOutcome.stopped);
    expect((stops, starts), (1, 1));
    expect(out.status.value, SpeechStatus.idle);
    expect(out.clock.isRunning, isFalse);
  });

  test('playback failure always closes the mouth and stops the sound', () async {
    final out = VoiceOut();
    var stops = 0;
    expect(
      await out.say('அம்மா', (start) async {
        start(0);
        throw StateError('failure');
      }, stop: () => stops++),
      SpeakOutcome.failed,
    );
    expect(stops, 1);
    expect(out.lips.playing, isFalse);
    expect(out.status.value, SpeechStatus.failed);
  });

  test('a new reply takes over: the old one reports stopped, never failed', () async {
    final out = VoiceOut();
    final first = Completer<SpeakOutcome>();
    final a = out.say('ஒன்று', (start) {
      start(0);
      return first.future;
    }, stop: () {});
    final b = out.say('இரண்டு', (start) async {
      start(0);
      return SpeakOutcome.done;
    }, stop: () {});
    first.complete(SpeakOutcome.stopped);
    expect(await b, SpeakOutcome.done);
    expect(await a, SpeakOutcome.stopped);
    expect(out.status.value, SpeechStatus.idle);
  });

  test('the mouth goes on when the phone speaks longer than expected', () async {
    final out = VoiceOut();
    out.lips.prepare('அம்மா', null);
    out.lips.start();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(out.lips.position, greaterThanOrEqualTo(0));
    out.lips.stop();
  });
}
