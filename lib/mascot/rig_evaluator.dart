import 'dart:math' as math;
import 'dart:typed_data';
import 'rig_model.dart';
import 'motion_layers.dart';

class RigEvaluator {
  final RigModel model;
  double mouthX=0,mouthY=0;
  final eyeCenters = Float64List(8);
  final RigBuffers mesh;
  RigEvaluator(this.model):mesh=RigBuffers(model);
  void evaluate(MotionLayers p){
    var index=0;
    final count=(mesh.columns+1)*(mesh.columns+1);
    for(final item in model.parts){
      final id=item.id;
      final girl=id==Part.body || id==Part.head || item.parent==Part.head || item.parent==Part.body;
      final face=id==Part.head || item.parent==Part.head;
      final calf=id==Part.calfHead || item.parent==Part.calfHead;
      final eye=id==Part.eyeL||id==Part.eyeR||id==Part.calfEye||id==Part.calfEyeL;
      final rot=switch(id){
        Part.arm=>p.arm,
        Part.pony=>p.pony,
        Part.tail=>p.tail,
        Part.ear=> -p.ear,
        Part.earR=>p.ear,
        Part.bell=>p.bell,
        _=>0.0
      };
      final a=math.cos(rot),b=math.sin(rot);
      final angle=face?p.head:calf?p.calf:0.0;
      final c=math.cos(angle),s=math.sin(angle);
      final ox=girl?395.0:825.0,oy=girl?442.0:676.0;
      for(int i=0;i<count;i++){
        final k=index; index+=2;
        var x=mesh.rest[k],y=mesh.rest[k+1];
        if(eye){
          final open=girl?p.eyes:p.calfEyes;
          y=item.pivot[1]+(y-item.pivot[1])*open;
          x+=p.gaze*(girl?2:-2);
        }
        if(id==Part.mouth){
          x=item.pivot[0]+(x-item.pivot[0])*(1-p.rounded*.24);
          y+=(y-item.rect[1])/item.rect[3]*p.jaw*9;
        }
        if(rot!=0){
          final dx=x-item.pivot[0],dy=y-item.pivot[1];
          x=item.pivot[0]+a*dx-b*dy;
          y=item.pivot[1]+b*dx+a*dy;
        }
        if(face||calf){
          final dx=x-ox,dy=y-oy;
          x=ox+c*dx-s*dy;
          y=oy+s*dx+c*dy;
        }
        final weight=keyform((1230-y)/630,0,1);
        final lift=girl?p.hop:p.kick;
        final squash=lift<0?(-lift/430).clamp(0,.06):0;
        x+=(x-ox)*weight*(squash+.005*p.breath);
        y+=weight*(squash*420-p.breath*(girl?5:3));
        if(girl){
          x+=95*p.nuzzle*weight;
          y+=230*p.nuzzle*weight;
        }else{x-=103*p.nuzzle*weight;}
        mesh.xy[k]=x;
        mesh.xy[k+1]=y-math.max(0,lift);
        if (eye && i == count ~/ 2) {
          final offset = switch (id) {
            Part.eyeL => 0, Part.eyeR => 2, Part.calfEye => 4, _ => 6,
          };
          eyeCenters[offset] = x;
          eyeCenters[offset + 1] = mesh.xy[k + 1];
        }
        if(id==Part.mouth && i==count~/2){
          mouthX=x;
          mouthY=mesh.xy[k+1];
        }
      }
    }
  }
}
