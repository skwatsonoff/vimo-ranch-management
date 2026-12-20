import 'package:flutter/material.dart';
import 'mascot_renderer.dart';
class StillRenderer implements MascotRenderer {
  @override
  Widget render()=>Image.asset('assets/images/vimo_stand.webp',fit:BoxFit.contain,
      errorBuilder:(_,_,_)=>const Icon(Icons.pets));
}
