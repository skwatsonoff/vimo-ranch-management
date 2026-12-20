import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../voice_session.dart';
import 'living_rig_renderer.dart';
import 'rig_model.dart';

class MascotLabScreen extends StatefulWidget {
  const MascotLabScreen({super.key});
  @override
  State<MascotLabScreen> createState()=>_LabState();
}
class _LabState extends State<MascotLabScreen>{
  VoiceState pose=VoiceState.idle;
  RenderTier tier=RenderTier.high;
  Timer? timer;
  final samples=<double>[];
  String report='';
  double tilt=0,h=184;
  bool compare=false;
  @override
  void dispose(){timer?.cancel();super.dispose();}
  void tour(){
    timer?.cancel();
    samples.clear();
    setState((){pose=VoiceState.entering;report='20 விநாடி சோதனை…';});
    timer=Timer.periodic(const Duration(milliseconds:500),(t){
      if(t.tick<40){
        setState(()=>pose=VoiceState.values[t.tick%VoiceState.values.length]);
        return;
      }
      t.cancel();
      samples.sort();
      if(samples.isEmpty){setState(()=>report='Frames கிடைக்கவில்லை');return;}
      double q(double p)=>samples[((samples.length-1)*p).round()];
      final budget=q(.5)<12?8.33:16.67;
      final missed=samples.where((x)=>x>budget*1.5).length*100/samples.length;
      setState(()=>report='${tier.name} · n=${samples.length} · p50 / p95 / p99 ms '
        '${q(.5).toStringAsFixed(1)} / ${q(.95).toStringAsFixed(1)} / ${q(.99).toStringAsFixed(1)} '
        '· late ${missed.toStringAsFixed(1)}%');
    });
  }
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('VIMO • சோதனை ஓவியம்')),
    body:ListView(padding:const EdgeInsets.all(16),children:[
      const Text('Placeholder • இன்னும் ஒப்புதல் பெறாத ஓவியம். குரல் சோதனை தனியாக உள்ளது.'),
      Row(children:[
        if(compare)Expanded(child:Image.asset('assets/images/vimo_cuddle.webp',height:h)),
        Expanded(child:LivingRigRenderer(state:pose,tier:tier,height:h,tilt:tilt,
          measure:(ms){if(timer?.isActive==true)samples.add(ms);})),
      ]),
      SwitchListTile(value:compare,title:const Text('அசல் படத்துடன் ஒப்பிடு'),onChanged:(b)=>setState(()=>compare=b)),
      Wrap(spacing:8,children:[
        for(final height in [132.0,184.0,MediaQuery.sizeOf(context).width-32])
          ChoiceChip(label:Text('${height.round()} px'),selected:h==height,onSelected:(_)=>setState(()=>h=height)),
      ]),
      DropdownButton(value:pose,items:[for(final v in VoiceState.values)
        DropdownMenuItem(value:v,child:Text(v.name))],onChanged:(v)=>setState(()=>pose=v!)),
      DropdownButton(value:tier,items:[for(final v in RenderTier.values)
        DropdownMenuItem(value:v,child:Text(v.name))],onChanged:(v)=>setState(()=>tier=v!)),
      const Text('தலை சாய்வு'),
      Slider(value:tilt,min:-.2,max:.2,onChanged:(v)=>setState(()=>tilt=v)),
      FilledButton(onPressed:tour,child:const Text('எல்லா நிலைகளையும் சோதிக்கவும் • 20 s')),
      SelectableText(report),
      if(report.isNotEmpty) TextButton(onPressed:()=>Clipboard.setData(ClipboardData(text:report)),
        child:const Text('முடிவை நகலெடு')),
    ]));
}
