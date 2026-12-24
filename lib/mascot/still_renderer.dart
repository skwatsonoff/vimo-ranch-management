import 'package:flutter/widgets.dart';
import 'mascot_renderer.dart';
class StillRenderer implements MascotRenderer {
  @override
  Widget render()=>Image.asset('assets/images/vimo_stand.webp',fit:BoxFit.contain,
      errorBuilder:(_,_,_)=>const SizedBox.shrink());
}
