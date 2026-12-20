import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/mascot/lip_sync.dart';
void main(){
  test('Tamil and English closures and open vowels',(){
    for(final c in 'மபmbp'.split('')){expect(shape(c),Viseme.mbp);}
    expect(shape('ா'),Viseme.aa);
    expect(shape('வ'),Viseme.vf);
    expect(shape('ு'),Viseme.u);
  });
  test('200 Tamil prompts, closed onset and immediate rest on cancel',(){
    for(final name in ['மல்லி','பொன்னி','மணி','மீனா','பட்டு']){
      for(int i=1;i<=40;i++){
        final lips=LipSync()..prepare('$name $i லிட்டர் சேர்க்கவா?',null);
        lips.sample(50);expect(lips.jaw,0);
        lips.start();lips.sample(10);expect(lips.current,Viseme.mbp);
        lips.sample(70);expect(lips.jaw,greaterThan(0));
        lips.stop();lips.sample(70);expect(lips.jaw,0);
      }
    }
  });
}
