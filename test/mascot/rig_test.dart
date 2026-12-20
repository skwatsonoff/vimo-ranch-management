import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/mascot/rig_model.dart';
import 'package:ranch_management/mascot/rig_evaluator.dart';
import 'package:ranch_management/mascot/motion_layers.dart';
import 'package:ranch_management/mascot/mascot_director.dart';
import 'package:ranch_management/voice_session.dart';

void main(){
  final json=File('assets/mascot/rig/vimo_pair.rig.json').readAsStringSync();
  test('schema and easing',(){
    expect(()=>RigModel.parse('{"version":99}',RenderTier.high),throwsFormatException);
    expect(keyform(.5,0,10),5);
    expect(keyform(-1,0,10),0);
  });
  for(final tier in RenderTier.values){
    test('all states stable for ${tier.name}',(){
      final model=RigModel.parse(json,tier);
      final ev=RigEvaluator(model);
      final buffers=ev.mesh.xy;
      final p=MotionLayers(),d=MascotDirector();
      expect(buffers.length~/2,lessThanOrEqualTo([1800,1000,450][tier.index]));
      expect(File('assets/mascot/atlas/${tier.name}/vimo_pair_0.webp').lengthSync(),
        lessThanOrEqualTo([900000,550000,300000][tier.index]));
      var blink=false;
      for(var i=0;i<1800*30;i++){
        if(i%60==0)d.update(VoiceState.values[(i~/60)%VoiceState.values.length]);
        p.advance(d,tier,1/30,.4,false);
        if(p.eyes<.4 && d.state!=VoiceState.softIdle)blink=true;
        if(i%30==0){
          ev.evaluate(p);
          expect(ev.mesh.xy,same(buffers));
          expect(buffers.every((x)=>x.isFinite && x.abs()<3000),isTrue);
        }
      }
      expect(blink,isTrue);
      expect(p.secondary.x.every((x)=>x.abs()<=.28),isTrue);
      final snapshot=buffers.toList();
      ev.evaluate(p);
      final second=ev.mesh.xy.toList();
      ev.evaluate(p);
      expect(ev.mesh.xy,orderedEquals(second));
      expect(snapshot.length,second.length);
    });
  }
}
