import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/main.dart';

import 'package:ranch_management/voice_diagnostics.dart' show VoiceEvent;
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
    final done = Completer<String>();
    final states = <double>[];
    out.lips.addListener(() => states.add(out.lips.jaw));
    final result = out.say('ஆமா', (start) {
      start(0);
      return done.future;
    }, () {});
    out.lips.sample(70);
    expect(out.lips.jaw, greaterThan(0));
    out.cancel();
    expect(states, [0]);
    expect(out.lips.playing, isFalse);
    done.complete('ended');
    expect(await result, isFalse);
    expect(states, [0]);
    out.lips.dispose();
    out.status.dispose();
  });

  test('no start means no playing even if API returns ended', () async {
    final out=VoiceOut();
    expect(await out.say('தமிழ்', (_) async=>'ended', (){}),isFalse);
    expect(out.status.value,SpeechStatus.failed);
  });
  test('cancel is synchronous and late callbacks stay cancelled', () async {
    final out=VoiceOut();
    final done=Completer<String>();
    late void Function(int) start;
    final result=out.say('வாங்க',(f){start=f;return done.future;},(){});
    expect(out.status.value,SpeechStatus.preparing);
    start(100);
    expect(out.status.value,SpeechStatus.playing);
    out.cancel();
    start(100);
    done.complete('ended');
    expect(await result,isFalse);
    expect(out.status.value,SpeechStatus.idle);
    expect(out.clock.isRunning,isFalse);
  });
  test('playback failure always closes mouth',() async {
    final out=VoiceOut();
    expect(await out.say('அம்மா',(start) async {start(0);throw StateError('failure');},(){}),isFalse);
    expect(out.status.value,SpeechStatus.failed);
  });
}
