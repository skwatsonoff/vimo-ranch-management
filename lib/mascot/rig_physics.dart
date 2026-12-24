import 'dart:typed_data';

class SecondaryMotion {
  final x=Float64List(6),v=Float64List(6);
  double carry=0;
  void step(double dt,double tilt,double impulse,bool full) {
    const h=1/120;
    carry=(carry+dt).clamp(0,4*h);
    while(carry>=h){
      carry-=h;
      for(var i=0;i<6;i++){
        final goal=i==0 ? -tilt+impulse : i<3 ? x[full?i-1:0] :
          i==3 ? impulse+tilt : i==4 ? -impulse*.75 : impulse-tilt;
        final w=i==5?13.0:18.0;
        v[i]=(v[i]+((goal-x[i])*w*w-1.35*w*v[i])*h).clamp(-4,4);
        x[i]=(x[i]+v[i]*h).clamp(-.28,.28);
      }
    }
  }
}
