import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/mascot/mascot_fx.dart';
import 'package:ranch_management/mascot/rig_model.dart';

void main(){
  test('particle budgets and protected face zones',(){
    for(final tier in RenderTier.values){
      expect(MascotFx.capacity(tier,true),0);
      expect(MascotFx.capacity(tier,false),[60,24,8][tier.index]);
    }
    expect(MascotFx.safe(404,332),isFalse);
    expect(MascotFx.safe(865,562),isFalse);
    expect(MascotFx.safe(722,1400),isFalse);
    expect(MascotFx.safe(397,639),isTrue);
  });
}
