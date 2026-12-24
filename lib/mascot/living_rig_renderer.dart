import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../voice_session.dart';
import 'rig_model.dart';
import 'lip_sync.dart';
import 'rig_evaluator.dart';
import 'mascot_director.dart';
import 'motion_layers.dart';
import 'rig_painter.dart';
import 'still_renderer.dart';
import 'mascot_renderer.dart';

class LivingRigRenderer extends StatefulWidget implements MascotRenderer {
  const LivingRigRenderer({super.key,required this.state,required this.tier,
    this.onTap,this.lips,this.meter,this.events,this.measure,this.tilt=0,this.height=184});
  final VoiceState state;
  final LipSync? lips;
  final RenderTier tier;
  final VoidCallback? onTap;
  final ValueNotifier<double>? meter;
  final ValueNotifier<VoiceEventKind?>? events;
  final void Function(double)? measure;
  final double tilt,height;
  @override
  Widget render()=>this;
  @override
  State<LivingRigRenderer> createState()=>_LivingRigState();
}

class _LivingRigState extends State<LivingRigRenderer> with SingleTickerProviderStateMixin,WidgetsBindingObserver {
  late final Ticker ticker=createTicker(_frame);
  final director=MascotDirector();
  final pose=MotionLayers();
  final repaint=ValueNotifier(0);
  ui.Image? image;
  RigPainter? painter;
  int epoch=0,last=0;
  RenderTier? fallback;
  RenderTier get tier=>fallback??widget.tier;
  final intervals=<int>[];
  bool measured=false;
  bool visible=true,foreground=true,reduced=false;
  // Audio completion can arrive between tick callbacks, including on a
  // throttled device. Invalidate the painted mouth immediately.
  void _restMouth() {
    pose.jaw = pose.rounded = 0;
    repaint.value++;
  }
  void _event(){
    final event=widget.events?.value;
    if(event!=null)director.onEvent(event);
  }
  @override
  void initState(){
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.lips?.addListener(_restMouth);
    director.update(widget.state);
    widget.events?.addListener(_event);
    WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)_load();});
  }
  Future<void> _load() async {
    final token=++epoch;
    final tier=this.tier;
    try{
      final model=RigModel.parse(await rootBundle.loadString('assets/mascot/rig/vimo_pair.rig.json'),tier);
      final bytes=await rootBundle.load('assets/mascot/atlas/${tier.name}/vimo_pair_0.webp');
      final codec=await ui.instantiateImageCodec(Uint8List.sublistView(bytes));
      final frame=await codec.getNextFrame();
      codec.dispose();
      if(!mounted||token!=epoch){frame.image.dispose();return;}
      final old=image;
      image=frame.image;
      final next=RigPainter(pose,RigEvaluator(model),director,frame.image,repaint);
      final recorder=ui.PictureRecorder();
      next.paint(Canvas(recorder),const Size.square(32));
      recorder.endRecording().dispose();
      setState(()=>painter=next);
      WidgetsBinding.instance.addPostFrameCallback((_){old?.dispose();});
      _refresh();
    }catch(_){ /* Keep the still and leave microphone controls usable. */ }
  }
  @override
  void didUpdateWidget(LivingRigRenderer oldWidget){
    super.didUpdateWidget(oldWidget);
    director.update(widget.state);
    if (widget.lips != oldWidget.lips) {
      oldWidget.lips?.removeListener(_restMouth);
      widget.lips?.addListener(_restMouth);
      _restMouth();
    } else if (oldWidget.state == VoiceState.speaking &&
        widget.state != VoiceState.speaking) {
      _restMouth();
    }
    if(widget.tier!=oldWidget.tier){
      fallback=null;
      intervals.clear();
      measured=false;
      _load();
    }
    if(oldWidget.events!=widget.events){
      oldWidget.events?.removeListener(_event);
      widget.events?.addListener(_event);
    }
  }
  @override
  void didChangeDependencies(){
    super.didChangeDependencies();
    visible=TickerMode.valuesOf(context).enabled;
    reduced=MediaQuery.maybeDisableAnimationsOf(context)??false;
    _refresh();
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    foreground=state==AppLifecycleState.resumed;
    _refresh();
  }
  void _refresh(){
    if(visible && foreground && painter!=null){
      if(!ticker.isActive){last=0;ticker.start();}
    }else if(ticker.isActive){ticker.stop();}
  }
  void _frame(Duration elapsed){
    final delta=elapsed.inMicroseconds-last;
    if(delta<=0)return;
    if(!measured && widget.measure==null && tier!=RenderTier.low){
      intervals.add(delta);
      if(elapsed.inSeconds>=5 && intervals.length>60){
        measured=true;
        intervals.sort();
        final p95=intervals[(intervals.length*.95).floor()];
        intervals.clear();
        if(p95>24000){
          fallback=p95>34000 || tier==RenderTier.mid?RenderTier.low:RenderTier.mid;
          _load();
        }
      }
    }
    if(tier==RenderTier.low && priority(director.state)>2 &&
        director.gesture==null && delta<32000){return;}
    last=elapsed.inMicroseconds;
    widget.measure?.call(delta/1000);
    final lips=widget.lips;
    if(lips!=null && lips.playing && widget.state==VoiceState.speaking){
      lips.sample(lips.clock.elapsedMilliseconds);
      pose.jaw=lips.jaw;
      pose.rounded=lips.round;
    }else{
      pose.jaw=pose.rounded=0;
    }
    pose.tiltAdjust=widget.tilt;
    pose.advance(director,tier,(delta/1000000).clamp(0,.05),
        (widget.meter?.value??0)/10,reduced);
    repaint.value++;
  }
  @override
  void dispose(){
    WidgetsBinding.instance.removeObserver(this);
    widget.lips?.removeListener(_restMouth);
    widget.events?.removeListener(_event);
    ticker.dispose();
    image?.dispose();
    repaint.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context)=>Semantics(
    label:'VIMO • சோதனை ஓவியம் • ${widget.state.name}',button:widget.onTap!=null,
    child:GestureDetector(behavior:HitTestBehavior.opaque,onTap:widget.onTap,
      child:RepaintBoundary(child:SizedBox(height:widget.height,width:double.infinity,
        child:painter==null?StillRenderer().render():CustomPaint(painter:painter)))));
}
