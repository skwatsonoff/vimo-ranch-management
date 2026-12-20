import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/mascot/rig_model.dart';
import 'package:ranch_management/mascot/rig_evaluator.dart';
import 'package:ranch_management/mascot/rig_painter.dart';
import 'package:ranch_management/mascot/mascot_director.dart';
import 'package:ranch_management/mascot/living_rig_renderer.dart';
import 'package:ranch_management/mascot/motion_layers.dart';
import 'package:ranch_management/voice_session.dart';

void main(){
  testWidgets('every state can be tapped with no platform video view',(tester) async {
    var taps=0;
    for(final s in VoiceState.values){
      await tester.pumpWidget(Directionality(textDirection:TextDirection.ltr,
        child:MediaQuery(data:const MediaQueryData(),child:LivingRigRenderer(
          state:s,tier:RenderTier.low,onTap:()=>taps++))));
      await tester.tap(find.byType(LivingRigRenderer));
      expect(find.byType(HtmlElementView),findsNothing);
    }
    expect(taps,VoiceState.values.length);
    await tester.pumpWidget(const SizedBox());
  });
  for(final tier in RenderTier.values){
    test('12 poses draw from actual decoded ${tier.name} atlas',() async {
      final data=File('assets/mascot/atlas/${tier.name}/vimo_pair_0.webp').readAsBytesSync();
      final codec=await ui.instantiateImageCodec(data);
      final image=(await codec.getNextFrame()).image;
      final asset=File('assets/mascot/rig/vimo_pair.rig.json').readAsStringSync();
      final model=RigModel.parse(asset,tier);
      final ev=RigEvaluator(model);
      final signal=ValueNotifier(0);
      final hashes=<int>{};
      for(final s in [VoiceState.greeting,VoiceState.listening,VoiceState.hearing,
          VoiceState.thinking,VoiceState.speaking,VoiceState.drafted,VoiceState.saved,
          VoiceState.softIdle,VoiceState.error,VoiceState.asking,VoiceState.warning,VoiceState.confused]){
        final d=MascotDirector()..update(s);
        final pose=MotionLayers();
        for(int i=0;i<18;i++){pose.advance(d,tier,1/60,.4,false);}
        final painter=RigPainter(pose,ev,d,image,signal);
        final recorder=ui.PictureRecorder();
        painter.paint(Canvas(recorder),const Size.square(184));
        final pic=recorder.endRecording();
        final result=await pic.toImage(184,184);
        final pixels=(await result.toByteData())!.buffer.asUint8List();
        expect(pixels.any((x)=>x>180),isTrue);
        hashes.add(Object.hashAll(pixels));
        result.dispose();pic.dispose();
      }
      expect(hashes.length,greaterThanOrEqualTo(5));
      image.dispose();codec.dispose();signal.dispose();
    });
  }
}
