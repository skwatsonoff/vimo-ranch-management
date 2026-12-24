import 'dart:convert';
import 'dart:typed_data';

enum RenderTier { high, mid, low }
enum Part { pony,tail,cow,arm,body,ear,head,calfHead,earR,bell,eyeL,calfEye,mouth,eyeR,calfEyeL }

class RigPart {
  final Part id;
  final Part? parent;
  final List<double> rect,uv,pivot;
  final int z;
  RigPart(Map<String,dynamic> row):
    id=Part.values.byName(row['name']),
    parent=row['parent']==''?null:Part.values.byName(row['parent']),
    z=row['z'],rect=_read(row['rect'],4),uv=_read(row['uv'],4),pivot=_read(row['pivot'],2);
  static List<double> _read(List values,int count){
    if(values.length!=count || !values.every((x)=>x is num && x.isFinite)){
      throw const FormatException('Bad coordinates');
    }
    return values.cast<num>().map((n)=>n.toDouble()).toList();
  }
}

class RigModel {
  final List<RigPart> parts;
  final RenderTier tier;
  final bool placeholder;
  RigModel._(this.parts,this.tier,this.placeholder);
  factory RigModel.parse(String raw,RenderTier tier){
    final root=jsonDecode(raw);
    if(root['version']!=1)throw const FormatException('Unknown rig schema');
    final parts=[for(final p in root['tiers'][tier.name]) RigPart(p)];
    final edge=const [2048,1536,1024][tier.index];
    final seen=<Part>{};
    var last=-1;
    for(final p in parts){
      if(!seen.add(p.id)||p.z<last||p.rect[2]<=0||p.rect[3]<=0||
          p.uv.any((x)=>x<0)||p.uv[0]+p.uv[2]>edge||p.uv[1]+p.uv[3]>edge){
        throw const FormatException('Invalid part');
      }
      last=p.z;
    }
    if(seen.length!=Part.values.length)throw const FormatException('Missing part');
    return RigModel._(parts,tier,root['placeholder']==true);
  }
}

class RigBuffers {
  final int columns;
  final Float32List xy,uv,rest;
  final Uint16List triangles;
  RigBuffers(RigModel model):this._(model,const [8,6,4][model.tier.index]);
  RigBuffers._(RigModel model,this.columns):
    xy=Float32List(2*model.parts.length*(columns+1)*(columns+1)),
    uv=Float32List(2*model.parts.length*(columns+1)*(columns+1)),
    rest=Float32List(2*model.parts.length*(columns+1)*(columns+1)),
    triangles=Uint16List(model.parts.length*columns*columns*6){
    int v=0,t=0;
    for(final part in model.parts){
      for(int y=0;y<=columns;y++){
        for(int x=0;x<=columns;x++){
          final i=v*2;
          rest[i]=part.rect[0]+part.rect[2]*x/columns;
          rest[i+1]=part.rect[1]+part.rect[3]*y/columns;
          uv[i]=part.uv[0]+part.uv[2]*x/columns;
          uv[i+1]=part.uv[1]+part.uv[3]*y/columns;
          if(x<columns&&y<columns){
            final b=v+columns+1;
            triangles[t++]=v;triangles[t++]=v+1;triangles[t++]=b;
            triangles[t++]=b;triangles[t++]=v+1;triangles[t++]=b+1;
          }
          v++;
        }
      }
    }
  }
}
