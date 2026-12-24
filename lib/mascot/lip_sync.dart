import 'dart:math' as math;
import 'package:flutter/foundation.dart';

enum Viseme { rest, mbp, aa, ei, ai, u, o, tl, sy, kg, vf }
Viseme shape(String s){
  const groups=['','மபmbp','அஆாa','இஈிீஎஏெேei','ஐை','உஊுூu','ஒஓொோஔௌo',
    'தடநனணலளழறரtdnlr','சஜஸஷயஞsjy','கஙஹkgh','வvf'];
  for(int i=1;i<groups.length;i++){if(groups[i].contains(s))return Viseme.values[i];}
  return Viseme.rest;
}

class LipSync extends ChangeNotifier {
  final clock=Stopwatch();
  final _frames=<Viseme>[];
  Float64List _energy=Float64List(0);
  bool playing=false,approximate=true;
  double jaw=0,round=0,energy=0;
  Viseme current=Viseme.rest;
  static const _opening=[0.0,0.0,1.0,.41,.76,.31,.69,.35,.18,.53,.15];
  static const _round=[0.0,0.0,0.0,0.0,.1,1.0,.9,0.0,0.0,0.0,0.0];

  void stop(){
    final wasPlaying = playing;
    clock.stop();playing=false;
    current=Viseme.rest;
    jaw=round=energy=0;
    if (wasPlaying) notifyListeners();
  }
  static Float64List envelope(Uint8List wav){
    if(wav.length<44)return Float64List(0);
    final b=ByteData.sublistView(wav);
    var i=12;
    while(i+8<=wav.length && b.getUint32(i)!=0x64617461){
      final size=b.getUint32(i+4,Endian.little);
      i+=8+size+(size%2);
    }
    if(i+8>wav.length)return Float64List(0);
    final n=math.min(wav.length-i-8,b.getUint32(i+4,Endian.little))~/480;
    final levels=Float64List(n);
    var peak=.0001;
    for(int f=0;f<n;f++){
      double sum=0;
      for(int j=0;j<240;j++){
        final x=b.getInt16(i+8+480*f+j*2,Endian.little)/32768;
        sum+=x*x;
      }
      levels[f]=math.sqrt(sum/240);peak=math.max(peak,levels[f]);
    }
    for(int f=0;f<n;f++){levels[f]/=peak;}
    return levels;
  }
  void prepare(String text,Uint8List? wav){
    stop();
    _energy=wav==null?Float64List(0):envelope(wav);
    approximate=_energy.isEmpty;
    final units=<(Viseme,double)>[];
    final chars=text.toLowerCase().split('');
    for(int i=0;i<chars.length;i++){
      final ch=chars[i],v=shape(ch);
      final next=i+1<chars.length?chars[i+1]:' ';
      if('கஙசஞடணதநபமயரலவழளறனஜஷஸஹ'.contains(ch)){
        if(next=='்'){
          units.add((v,i+2<chars.length&&chars[i+2]==ch?1.3:.6));i++;continue;
        }
        units.add((v,.36));
        if('ாிீுூெேைொோௌ'.contains(next)){
          i++;
          units.add((shape(next),'ாீூேோ'.contains(next)?1.02:.64));
        }else{units.add((Viseme.aa,.64));}
      }else if(v!=Viseme.rest || ' .,?!'.contains(ch)){
        units.add((v,'ஆஈஊஏஓ'.contains(ch)?1.6:.8));
      }
    }
    _frames.clear();
    final total=units.fold<double>(0,(n,u)=>n+u.$2);
    final count=approximate?(total*15).round():_energy.length;
    if(total<=0||count==0)return;
    final active=[for(int i=0;i<count;i++)if(approximate||_energy[i]>.055)i];
    if(active.isEmpty)return;
    _frames.addAll(List.filled(count,Viseme.rest));
    var at=active.first;
    double cumulative=0;
    for(final (v,w) in units){
      cumulative+=w;
      final target=active[((active.length-1)*cumulative/total).round()];
      var end=target;
      if(!approximate){
        var flux=.04;
        for(int f=math.max(at+1,target-4);f<=math.min(count-1,target+4);f++){
          final delta=_energy[f]-_energy[f-1];
          if(delta>flux){flux=delta;end=f;}
        }
      }
      if(v==Viseme.mbp)end=math.max(end,at+2);
      while(at<end && at<count){
        _frames[at]=v;at++;
      }
    }
  }
  void start(){playing=true;clock..reset()..start();}

  /// Where the voice is now. The phone's own voice gives no length: if it
  /// speaks longer than expected, the mouth simply goes on.
  int get position {
    final ms = clock.elapsedMilliseconds, length = _frames.length * 10;
    return approximate && length > 0 ? ms % length : ms;
  }
  void sample(int ms){
    if(!playing)return;
    final f=ms~/10;
    if(f<0 || f>=_frames.length){current=Viseme.rest;jaw=energy=round=0;return;}
    current=_frames[f];
    energy=approximate?0:_energy[f];
    if(current==Viseme.mbp||current==Viseme.rest||(!approximate&&energy<.04)){
      jaw=round=0;return;
    }
    double blend=0,r=0;
    for(int i=-2;i<=2;i++){
      final k=_frames[(f+i).clamp(0,_frames.length-1)].index;
      blend+=_opening[k]*.2;r+=_round[k]*.2;
    }
    jaw=math.max(blend,energy*.85);round=r;
  }
}
