part of 'main.dart';

class LiveTranscriptView extends StatefulWidget {
  const LiveTranscriptView({super.key,required this.words,required this.finalWords,required this.mode});
  final String words, mode;
  final bool finalWords;
  @override
  State<LiveTranscriptView> createState()=>_LiveTranscriptViewState();
}

class _LiveTranscriptViewState extends State<LiveTranscriptView> {
  String stable='';
  String get words=>widget.words.trim().replaceAll(RegExp(r'\s+'),' ');
  @override
  void didUpdateWidget(LiveTranscriptView oldWidget){
    super.didUpdateWidget(oldWidget);
    if(oldWidget.words==widget.words)return;
    final old=oldWidget.words.trim().split(RegExp(r'\s+'));
    final next=words.split(' ');
    var i=0;
    while(i<old.length && i<next.length && old[i]==next[i]){i++;}
    stable=next.take(i).join(' ');
  }
  @override
  Widget build(BuildContext context){
    final height=MediaQuery.textScalerOf(context).scale(17)*1.45*3+2;
    final style=TextStyle(fontFamilyFallback:const ['NotoSansTamil'],
        fontSize:17,height:1.45,fontWeight:widget.finalWords?FontWeight.w600:FontWeight.w400);
    return Semantics(liveRegion:true,label:words,child:Column(children:[
      SizedBox(height:height,child:ClipRect(child:SingleChildScrollView(
        reverse:true,physics:const NeverScrollableScrollPhysics(),
        padding:const EdgeInsets.symmetric(horizontal:16),
        child:TweenAnimationBuilder<double>(
          key:ValueKey(words),tween:Tween(begin:.45,end:1.0),
          duration:Duration(milliseconds:widget.finalWords?160:120),
          builder:(context,t,child){
            final color=widget.finalWords?Color.lerp(Ink.muted,Ink.navy,t)!:Ink.muted;
            return Text.rich(TextSpan(style:style.copyWith(color:color),children:[
              TextSpan(text:stable),
              TextSpan(text:words.substring(stable.length),style:TextStyle(color:color.withValues(alpha:t))),
            ]),textAlign:TextAlign.center);
          })))),
      Text(widget.mode,style:TextStyle(fontSize:11,fontFamilyFallback:const ['NotoSansTamil'],color:Ink.muted)),
    ]));
  }
}
