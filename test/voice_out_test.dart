import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/main.dart';

void main() {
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
