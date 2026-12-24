import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/voice_capture.dart';
import 'voice_live_words_test.dart' show FakeLive, FakeAsr, ticket;

void main(){
  test('the link opens with the microphone; ten links, ten finals, nothing twice',() async {
    final mic=FakeCaptureBackend(), live=FakeLive(), asr=FakeAsr();
    final voice=VoiceCaptureController(backend:mic, speechToText:asr,locale:'ta-IN',live:live,onDemand:true);
    addTearDown(voice.dispose);
    final heard=<String>[];
    voice.transcripts.listen(heard.add);
    final gen=voice.startFromTap();
    mic.ready();
    await pumpEventQueue();
    expect(live.asks.length,1,reason:'asked for in the same tap');
    for(var i=1;i<=10;i++){
      if(i>1) mic.liveWords(gen,'ticket');
      await pumpEventQueue();
      live.asks.last.complete(ticket);
      await pumpEventQueue();
      mic.liveWords(gen,'state',state:'open');
      mic.liveWords(gen,'partial',utt:i,text:'கண்மணி');
      await pumpEventQueue();
      expect(heard.length,i-1);
      mic.speakLive(gen,i);
      for(var j=0;j<2;j++){mic.liveWords(gen,'final',utt:i,text:'கண்மணி $i');}
      mic.liveWords(gen,'state',state:'closed');
      await pumpEventQueue();
    }
    expect(live.asks.length,10);
    expect(heard,List.generate(10,(i)=>'கண்மணி ${i+1}'));
    expect(asr.calls,isEmpty);
  });
  test('lost socket uses the held WAV once and discards late or repeated events',() async {
    final mic=FakeCaptureBackend(), asr=FakeAsr();
    final voice=VoiceCaptureController(backend:mic,speechToText:asr,locale:'ta-IN',
      live:FakeLive(),onDemand:true);
    addTearDown(voice.dispose);
    final heard=<String>[];
    voice.transcripts.listen(heard.add);
    final gen=voice.startFromTap();
    mic.ready();
    await pumpEventQueue();
    mic.liveWords(gen,'partial',utt:1,text:'மணி');
    mic.speakLive(gen,1);
    mic.liveWords(gen,'lost',utt:1);
    mic.liveWords(gen,'lost',utt:1);
    mic.liveWords(gen,'final',utt:1,text:'மணி ஏழு');
    await pumpEventQueue();
    expect(heard,isEmpty);
    expect(asr.calls.length,1);
    asr.calls.single.complete('மணி ஐந்து');
    await pumpEventQueue();
    expect(heard,['மணி ஐந்து']);
    expect(voice.phase,CapturePhase.listening);
  });
  test('split PCM has 250 ms overlap, parser receives a single join',(){
    final chunks=splitMilkWav(Uint8List(44+32000*30)).toList();
    expect(chunks.every((c)=>c.length<=44+32000*14),isTrue);
    expect(chunks.fold<int>(0,(s,c)=>s+c.length-44),32000*30+8000*(chunks.length-1));
    expect(joinMilkWords('கண்மணி அஞ்சு','அஞ்சு லிட்டர்'),'கண்மணி அஞ்சு லிட்டர்');
  });
}
