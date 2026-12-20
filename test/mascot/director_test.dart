import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/voice_session.dart';
import 'package:ranch_management/mascot/mascot_director.dart';
import 'package:ranch_management/mascot/motion_layers.dart';
import 'package:ranch_management/mascot/rig_model.dart';

void main(){
  test('mic and playback status outrank ambient poses',(){
    expect(VoiceSession.project(running:true).state,VoiceState.preparing);
    expect(VoiceSession.project(running:true,ready:true).state,VoiceState.listening);
    expect(VoiceSession.project(playing:true,ready:true).state,VoiceState.speaking);
    expect(VoiceSession.project(error:true,playing:true).state,VoiceState.error);
    expect(VoiceSession.project(hidden:true,playing:true).state,VoiceState.closed);
    expect(VoiceSession.project(saving:true,report:true).state,VoiceState.saving);
  });
  test('draft yields to speech and interrupted save never shows reward',(){
    final d=MascotDirector()..update(VoiceState.processing)..onEvent(VoiceEventKind.entryDrafted);
    expect(d.pose,VoiceState.drafted);
    d.update(VoiceState.speaking);
    expect(d.pose,VoiceState.speaking);
    d.update(VoiceState.saveFailed);
    d.onEvent(VoiceEventKind.reportSaved);
    expect(d.pose,VoiceState.saveFailed);
  });
  for(final state in VoiceState.values){
    test('reduced motion • ${state.name}',(){
      final d=MascotDirector()..update(state);
      final p=MotionLayers();
      for(int i=0;i<120;i++){p.advance(d,RenderTier.low,1/60,.6,true);}
      expect([p.hop,p.kick,p.arm,p.tail,p.nuzzle],[0,0,0,0,0]);
      expect(p.breath,isNot(0));
    });
  }
}
