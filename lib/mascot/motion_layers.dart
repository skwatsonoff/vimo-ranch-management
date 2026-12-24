import 'dart:math' as math;
import '../voice_session.dart';
import 'mascot_director.dart';
import 'rig_physics.dart';
import 'rig_model.dart';

double keyform(double t,double lo,double hi){
  t=t.clamp(0,1);
  return lo+(hi-lo)*t*t*(3-2*t);
}
double jump(double t,double h){
  if(t<0||t>.69)return 0;
  if(t<.08)return keyform(t/.08,0,-h*.1);
  if(t>.53)return -h*.08*math.sin(math.pi*(t-.53)/.16);
  final x=(t-.08)/.45;
  return h*(4*x*(1-x)-.1*(1-x));
}
double _blink(double time,double period){
  final phase=time%period;
  return keyform(((phase-.095).abs()/.095),.01,1);
}

class MotionLayers {
  final secondary=SecondaryMotion();
  double time=0,head=0,calf=0,arm=0,breath=0,eyes=1,calfEyes=1,
    hop=0,kick=0,ear=0,tail=0,pony=0,bell=0,nuzzle=0,gaze=0,jaw=0,
    rounded=0,level=0,tiltAdjust=0;
  double smile = 0, calfSmile = 0, sleepy = 0;
  bool reduced=false;

  static double _smilingEyes(double t) {
    return keyform((t - .085) / .10, 0, 1) *
        keyform((.60 - t) / .15, 0, 1);
  }

  void advance(MascotDirector director,RenderTier tier,double dt,double input,bool reduce){
    reduced=reduce;
    time+=dt;
    director.step(dt);
    final s=director.pose,t=director.gesture==null?director.age:director.sinceGesture;
    final listen=s==VoiceState.listening||s==VoiceState.hearing||s==VoiceState.transcribing;
    final worry=priority(s)==0||s==VoiceState.warning;
    final ask=s==VoiceState.asking||s==VoiceState.confirming||s==VoiceState.confused;
    final thinking=s==VoiceState.thinking||s==VoiceState.processing;
    final happy=s==VoiceState.saved||s==VoiceState.drafted;
    final asleep=s==VoiceState.softIdle;
    final low=tier==RenderTier.low;
    final a=1-math.exp(-dt*26);
    final nod=s==VoiceState.hearing||s==VoiceState.understood||s==VoiceState.transcribing;
    final wave=s==VoiceState.greeting||s==VoiceState.leaving;
    breath=math.sin(time*2.35)*(reduce ? 0.25:1);
    level+=(input.clamp(0,1)-level)*(1-math.exp(-dt/(input>level ? 0.03:.18)));
    final look=thinking&&t>.25?-1.0:s==VoiceState.looking?math.sin(t*2.5):s==VoiceState.transcribing ? 0.5:0.0;
    gaze+=(look-gaze)*(1-math.exp(-dt/.06));
    final tilt=asleep ? 0.12:ask?-.105:worry ? 0.07:listen?-.047:thinking&&t>.25?-.085:look*.06;
    final target=tilt+(nod ? 0.05*math.sin(t*5):0)+.016*breath+tiltAdjust;
    head+=((reduce?0:target)-head)*(1-math.exp(-dt*16));
    calf+=((reduce?0:-tilt*.65-.032*math.sin(time*2.7))-calf)*(1-math.exp(-dt*7));
    // Curve closed lids upward on a reward, downward in sleep. The calf
    // follows the girl's response, keeping the two faces independent.
    sleepy += ((asleep ? 1 : 0) - sleepy) * (1 - math.exp(-dt * 16));
    final cuddle = s == VoiceState.saved
        ? keyform((t - 1.1) / .18, 0, 1) * keyform((2.65 - t) / .22, 0, 1)
        : 0.0;
    final joy = happy ? _smilingEyes(t) : 0.0;
    final response = happy ? _smilingEyes(t - .12) : 0.0;
    smile += (math.max(joy, cuddle) - smile) * (1 - math.exp(-dt * 48));
    calfSmile += (math.max(response, cuddle) - calfSmile) * (1 - math.exp(-dt * 48));
    final attention = s == VoiceState.hearing || s == VoiceState.attention;
    final open = attention ? 1 + .08 * keyform((.3 - t) / .20, 0, 1) : 1.0;
    eyes = math.max(.012, (1 - math.max(sleepy, smile)) * open *
        _blink(time + 1.6, 3.92) * _blink(time + 1.33, 31.36));
    calfEyes = math.max(.012, (1 - math.max(sleepy, calfSmile)) *
        _blink(time + .54, 4.63));
    final stretch=wave?1.5+.22*math.sin(13*t):listen ? 0.70:ask ? 0.41:happy ? 0.95:0.0;
    arm+=((reduce?0:stretch)-arm)*a;
    final peak=s==VoiceState.saved?147.0:62.0;
    hop+=((!reduce&&happy?jump(t,peak):0)-hop)*a;
    kick+=((!reduce&&happy?jump(t-.13,peak*.8):0)-kick)*a;
    nuzzle+=((!reduce&&s==VoiceState.saved?keyform((t-.8)*2,0,1)*keyform((2.8-t)*2,0,1):0)-nuzzle)*a;
    if(!low && !reduce)secondary.step(dt,head,(hop-kick)*.0015,tier==RenderTier.high);
    pony=low||reduce?0:secondary.x[2];
    bell=low||reduce?0:secondary.x[5];
    ear=reduce?0:(listen?-.09:0)+.22*math.pow(math.max(0,math.sin(time*1.18)),26)+(low?0:secondary.x[3]);
    tail=reduce?0:.17*math.sin(time*3)+(low?0:secondary.x[4]);
  }
}
