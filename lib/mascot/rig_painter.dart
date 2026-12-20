import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'motion_layers.dart';
import 'rig_evaluator.dart';
import 'mascot_director.dart';

class RigPainter extends CustomPainter {
  final MotionLayers pose;
  final RigEvaluator evaluator;
  final MascotDirector director;
  final Paint ink=Paint();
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
    canvas.restore();
  }
  @override
  bool shouldRepaint(RigPainter old)=>old.evaluator!=evaluator || old.pose!=pose;
}
