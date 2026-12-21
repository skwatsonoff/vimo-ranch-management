import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/main.dart' show LiveTranscriptView;
import 'package:ranch_management/mascot/rig_model.dart';
import 'package:ranch_management/mascot/rig_evaluator.dart';
import 'package:ranch_management/mascot/rig_painter.dart';
import 'package:ranch_management/mascot/mascot_director.dart';
import 'package:ranch_management/mascot/motion_layers.dart';
import 'package:ranch_management/voice_session.dart';

const poses = [
  VoiceState.greeting, VoiceState.listening, VoiceState.hearing, VoiceState.thinking,
  VoiceState.speaking, VoiceState.drafted, VoiceState.saved, VoiceState.softIdle,
  VoiceState.error, VoiceState.asking, VoiceState.warning, VoiceState.confused,
];

Future<void> review(String name, ui.Image image) async {
  final pixels = (await image.toByteData())!.buffer.asUint8List();
  expect(pixels.isNotEmpty, isTrue);
  // Compare decoded pixels so changes to the PNG encoder are harmless.
  final bytes = File('test/mascot/goldens/$name.png').readAsBytesSync();
  final codec = await ui.instantiateImageCodec(bytes);
  final expected = (await codec.getNextFrame()).image;
  try {
    expect(image.width,expected.width,reason:name);
    expect(image.height,expected.height,reason:name);
    final target = (await expected.toByteData())!.buffer.asUint8List();
    var differences = 0;
    for (var i = 0; i < target.length; i += 4) {
      if (pixels[i] != target[i] || pixels[i+1] != target[i+1] ||
          pixels[i+2] != target[i+2] || pixels[i+3] != target[i+3]) {
        differences++;
      }
    }
    expect(differences,0,reason:'Review $name against the Flutter reference before updating it.');
  } finally {
    expected.dispose();
    codec.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final tier in RenderTier.values) {
    test('paint a 4 by 3 review sheet for ${tier.name}', () async {
      final data = File('assets/mascot/atlas/${tier.name}/vimo_pair_0.webp').readAsBytesSync();
      final codec = await ui.instantiateImageCodec(data);
      final image = (await codec.getNextFrame()).image;
      final model = RigModel.parse(File('assets/mascot/rig/vimo_pair.rig.json').readAsStringSync(), tier);
      final evaluator = RigEvaluator(model);
      final signal = ValueNotifier(0);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawColor(const Color(0xfff9f5ff), BlendMode.src);
      for (var i=0; i<poses.length; i++) {
        final director = MascotDirector()..update(poses[i]);
        final motion = MotionLayers();
        for (var frame=0; frame<18; frame++) {
          motion.advance(director, tier, 1/60, .54, false);
        }
        canvas.save();
        canvas.translate((i%4)*184.0, (i~/4)*184.0);
        RigPainter(motion,evaluator,director,image,signal).paint(canvas,const Size.square(184));
        canvas.restore();
      }
      final picture = recorder.endRecording();
      final result = await picture.toImage(736,552);
      await review('pair_${tier.name}', result);
      result.dispose();
      picture.dispose();
      image.dispose();
      codec.dispose();
      signal.dispose();
    });
  }

  testWidgets('Tamil partial and final review at three constrained widths', (tester) async {
    await tester.runAsync(() async {
      final loader = FontLoader('NotoSansTamil');
      for (final weight in ['Regular','Bold']) {
        loader.addFont(rootBundle.load('assets/fonts/NotoSansTamil-$weight.ttf'));
      }
      await loader.load();
    });
    for (final width in [320,390,430]) {
      for (final done in [false,true]) {
        const key = ValueKey('transcript-golden');
        await tester.pumpWidget(Directionality(
          textDirection:TextDirection.ltr,
          child:MediaQuery(data:const MediaQueryData(),
            child:Center(child:RepaintBoundary(key:key,
              child:ColoredBox(color:const Color(0xffffffff),child:SizedBox(
                width:width.toDouble(),
                child:DefaultTextStyle(
                  style:const TextStyle(fontFamily:'NotoSansTamil'),
                  child:LiveTranscriptView(key:ValueKey((width,done)),
                    words:'கண்மணி ஐந்து லிட்டர் லட்சுமி நான்கு லிட்டர் மணி மூன்று லிட்டர் '
                      'மல்லி ஐந்து லிட்டர் பொன்னி மூன்று லிட்டர் செவ்வாளுக்கு ஆறரை லிட்டர்',
                    finalWords:done,mode:'நேரலை எழுத்து'),
                ),
              )),
            )),
          ),
        ));
        await tester.pumpAndSettle();
        final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
        expect(boundary.size.width, width);
        final saved = await tester.runAsync(() async {
          final result = await boundary.toImage();
          await review('ta_${width}_${done?"final":"interim"}', result);
          result.dispose();
          return true;
        });
        expect(saved,isTrue);
      }
    }
  });
}
