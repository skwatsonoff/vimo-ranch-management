import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';
import 'motion_layers.dart';
import 'mascot_fx.dart';
import 'rig_evaluator.dart';
import 'mascot_director.dart';

class RigPainter extends CustomPainter {
  final MotionLayers pose;
  final RigEvaluator evaluator;
  final MascotDirector director;
  final Paint ink=Paint();
  final effects=MascotFx();
  final _lid = Path();
  final _lash = Paint()
    ..strokeCap = StrokeCap.round
    ..style = PaintingStyle.stroke;

  void _closedLids(Canvas canvas) {
    final centers = evaluator.eyeCenters;
    for (var i = 0; i < 4; i++) {
      final girl = i < 2;
      final openness = girl ? pose.eyes : pose.calfEyes;
      if (openness >= .48) continue;
      final joy = girl ? pose.smile : pose.calfSmile;
      final alpha = keyform((.48 - openness) / .36, 0, 1);
      final width = const [36.0, 27.0, 34.0, 14.0][i];
      final bend = width * (.54 - 1.48 * joy);
      _lash
        ..color = const Color(0xff351a38).withValues(alpha: alpha)
        ..strokeWidth = i == 3 ? 7 : 10;
      _lid
        ..reset()
        ..moveTo(-width, 0)
        ..quadraticBezierTo(0, bend, width, 0);
      if (i != 3) {
        final side = i == 0 ? -1.0 : 1.0;
        _lid
          ..moveTo(side * width * .92, 0)
          ..relativeQuadraticBezierTo(side * 8, 1, side * 13, -6);
      }
      canvas.save();
      canvas.translate(centers[i * 2], centers[i * 2 + 1] + joy * 7);
      canvas.rotate(girl ? pose.head - .21 : pose.calf + .22);
      canvas.drawPath(_lid, _lash);
      canvas.restore();
    }
  }
  final Paint texture;
  RigPainter(this.pose,this.evaluator,this.director,ui.Image image,Listenable repaint):
    texture=Paint()..shader=ui.ImageShader(image,TileMode.clamp,TileMode.clamp,
        Matrix4.identity().storage,filterQuality:FilterQuality.medium),
    super(repaint:repaint);
  @override
  void paint(Canvas canvas,Size size){
    final scale=size.shortestSide/1490;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(size.width/2-627*scale,size.height-1310*scale);
    canvas.scale(scale);
    ink.color=const Color(0x197642AC);
    canvas.drawOval(Rect.fromCenter(center:const Offset(361,1241),width:520-pose.hop,height:53),ink);
    canvas.drawOval(Rect.fromCenter(center:const Offset(933,1235),width:530-pose.kick,height:48),ink);
    evaluator.evaluate(pose);
    final mesh=evaluator.mesh;
    final geometry=ui.Vertices.raw(ui.VertexMode.triangles,mesh.xy,
        textureCoordinates:mesh.uv,indices:mesh.triangles);
    canvas.drawVertices(geometry,BlendMode.srcOver,texture);
    geometry.dispose();
    _closedLids(canvas);
    if(pose.jaw>.05){
      canvas.save();
      canvas.translate(evaluator.mouthX,evaluator.mouthY);
      canvas.rotate(pose.head-.17);
      final w=65*(1-.46*pose.rounded),h=pose.jaw*37;
      ink.color=const Color(0xff762738);
      canvas.drawOval(Rect.fromCenter(center:Offset.zero,width:w,height:h),ink);
      if(h>10){
        ink.color=const Color(0xfff98991);
        canvas.drawOval(Rect.fromCenter(center:Offset(0,h*.23),width:w*.57,height:h*.4),ink);
        ink.color=const Color(0xfffff7e9);
        canvas.drawOval(Rect.fromCenter(center:Offset(0,-h*.28),width:w*.6,height:h*.22),ink);
      }
      canvas.restore();
    }
    effects.draw(canvas,pose,director,evaluator.model.tier);
    canvas.restore();
  }
  @override
  bool shouldRepaint(RigPainter old)=>old.evaluator!=evaluator || old.pose!=pose;
}
