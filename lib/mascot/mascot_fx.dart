import 'dart:math' as math;
import 'dart:ui';
import 'rig_model.dart';
import 'motion_layers.dart';
import 'mascot_director.dart';
import '../voice_session.dart';

class MascotFx {
  final ink=Paint();
  static int capacity(RenderTier tier,bool reduced)=>reduced?0:const [60,24,8][tier.index];
  static bool safe(double x,double y)=>x>=-44 && x<=1298 && y>0 && y<1260 &&
    !(x>100 && x<685 && y<575) && !(x>555 && x<1110 && y>160 && y<775);
  void draw(Canvas c,MotionLayers p,MascotDirector d,RenderTier tier){
    final state=d.pose;
    final t=d.gesture==null?d.age:d.sinceGesture;
    if(state==VoiceState.listening){
      ink..style=PaintingStyle.stroke..strokeWidth=7
        ..color=const Color(0xff9659de).withValues(alpha:.24+.5*p.level);
      c.drawOval(Rect.fromCenter(center:const Offset(620,1240),
        width:1100+(p.reduced?0:140*p.level),height:70),ink);
    }
    ink.style=PaintingStyle.fill;
    if((state==VoiceState.processing||state==VoiceState.thinking||state==VoiceState.saving)&&t>.25){
      ink.color=const Color(0xff9351c2);
      for(var i=0;i<3;i++){c.drawCircle(Offset(760+i*62,72+(p.reduced?0:14*math.sin(t*7-i))),15,ink);}
    }
    final full=state==VoiceState.saved;
    if(!full && state!=VoiceState.drafted)return;
    final count=math.min(capacity(tier,p.reduced),full?60:8);
    if(t>1.5 || count==0)return;
    for(var i=0;i<count;i++){
      final f=(t-.12-(i%5)*.037)/(full?1.05:.7);
      if(f<=0||f>=1)continue;
      final a=2.39996*i;
      final x=(full?635:432)+(full?700:230)*math.cos(a)*(.35+.65*f);
      final y=(full?1090:693)-(full?1000:140)*math.sin(f*math.pi)*(.55+.45*math.sin(a));
      if(!safe(x,y))continue;
      final r=(full?13:17)*math.sin(math.pi*f);
      ink.color=const [Color(0xffffb433),Color(0xffc987ff),Color(0xfff091b3)][i%3];
      c.drawOval(Rect.fromCenter(center:Offset(x,y),width:r*.74,height:r*2.5),ink);
      c.drawOval(Rect.fromCenter(center:Offset(x,y),width:r*2.2,height:r*.72),ink);
    }
    if(full && t>.56 && t<1){
      ink..style=PaintingStyle.stroke..strokeWidth=6..color=const Color(0xffffc858).withValues(alpha:1-t);
      c.drawOval(Rect.fromCenter(center:const Offset(610,1230),width:1050*t,height:100*t),ink);
    }
  }
}
