"""Build the review-only painted puppet. Pillow and NumPy, run at repo root."""
from PIL import Image,ImageDraw,ImageFilter,ImageChops
import json, numpy as np
from pathlib import Path
design=Path('design/mascot')
out=Path('assets/mascot')
source=Image.open(design/'standing-candidate.png').convert('RGBA')
ref=Image.open(design/'reference/vimo_reference_master.png').convert('RGB')
def palette():
    a=np.array(ref.resize((112,112)),dtype=float).reshape(-1,3)
    c=a[np.random.default_rng(31).choice(len(a),16,replace=False)]
    for _ in range(40):
        ix=((a[:,None]-c)**2).sum(2).argmin(1)
        c=np.array([a[ix==i].mean(0) if (ix==i).any() else v for i,v in enumerate(c)])
    return ['#%02x%02x%02x'%tuple(v) for v in c.round().astype(int)]
(design/'palette.json').write_text(json.dumps(palette(),indent=2)+'\n')
def mask(points):
    m=Image.new('L',source.size)
    ImageDraw.Draw(m).polygon(points,fill=255)
    return m
def take(im,m):
    part=im.copy()
    part.putalpha(ImageChops.multiply(im.getchannel('A'),m))
    im.putalpha(ImageChops.subtract(im.getchannel('A'),part.getchannel('A')))
    return part
def clean(im):
    im.putalpha(im.getchannel('A').point(lambda x: x if x>25 else 0))
    return im
girl=take(source,mask([(0,0),(598,0),(598,685),(688,775),(688,1254),(0,1254)]))
cow=source
layers={}
def part(name,im,pivot,z,parent=''):
    clean(im)
    x,y,r,b=im.getbbox()
    layers[name]=(im.crop((x,y,r,b)),dict(name=name,rect=[x,y,r-x,b-y],pivot=pivot,z=z,parent=parent))
def fill(im,box,color):
    base=Image.new('RGBA',im.size)
    ImageDraw.Draw(base).ellipse(box,color)
    return Image.alpha_composite(base,im)
# Occluded surfaces are small backing patches only. Review every extreme.
head=take(girl,mask([(0,0),(600,0),(600,455),(449,455),(421,451),(371,449),(349,442),(272,442),(227,530),(0,530)]))
pony=take(head,mask([(0,0),(364,0),(331,89),(298,101),(260,110),(220,141),(180,208),(170,301),(202,368),(242,411),(282,534),(0,534)]))
part('pony',pony,[260,125],0,'head')
head=fill(head,(177,146,307,336),(62,24,65,255))
arm=take(girl,mask([(0,501),(220,501),(243,581),(270,594),(301,620),(290,648),(219,797),(212,875),(0,875)]))
part('arm',fill(arm,(236,573,292,635),(240,158,106,255)),[264,600],2,'body')
part('body',fill(girl,(358,410,441,483),(190,98,65,255)),[390,710],3)
ear=take(cow,mask([(600,430),(732,449),(704,501),(708,536),(676,587),(600,622)]))
part('ear',ear,[706,532],4,'calfHead')
ear2=take(cow,mask([(884,456),(923,438),(1100,510),(1071,690),(949,684),(914,592),(911,562),(899,533)]))
part('earR',ear2,[919,560],7,'calfHead')
calf=take(cow,mask([(578,315),(939,315),(954,652),(888,671),(846,687),(755,686),(600,689)]))
tail=take(cow,mask([(1070,501),(1254,499),(1254,796),(1143,795),(1111,732),(1078,677)]))
part('tail',tail,[1136,748],0,'cow')
bell=take(cow,mask([(708,773),(745,751),(780,750),(779,724),(797,727),(796,755),(815,806),(813,854),(703,854)]))
part('bell',bell,[781,731],8,'cow')
cow=fill(cow,(743,694,839,888),(244,212,208,255))
part('cow',fill(cow,(757,636,870,732),(240,209,205,255)),[955,908],1)
def feature(im,name,box,bg,parent):
    x,y,r,b=box
    m=Image.new('L',im.size)
    ImageDraw.Draw(m).ellipse(box,255)
    piece=take(im,m)
    im.paste(bg,(0,0,1254,1254),m)
    part(name,piece,[(x+r)//2,(y+b)//2],10,parent)
feature(head,'eyeL',(292,302,404,369),(255,183,139,255),'head')
feature(head,'eyeR',(437,268,513,340),(255,185,143,255),'head')
feature(head,'mouth',(384,371,481,412),(254,171,132,255),'head')
feature(calf,'calfEye',(791,529,892,602),(255,239,240,255),'calfHead')
feature(calf,'calfEyeL',(706,505,746,563),(252,231,234,255),'calfHead')
part('head',head,[395,442],5,'body')
part('calfHead',calf,[825,676],6,'cow')
def pack(size,factor):
    free=[(0,0,size,size)]
    atlas=Image.new('RGBA',(size,size))
    parts=[]
    for name,(im,spec) in sorted(layers.items(),key=lambda t:-max(t[1][0].size)):
        w,h=[max(2,round(a*factor)) for a in im.size]
        W,H=w+8,h+8
        slots=[(min(a-W,b-H),max(a-W,b-H),x,y) for x,y,a,b in free if a>=W and b>=H]
        if not slots:return None
        _,_,x,y=min(slots)
        nxt=[]
        for i,j,a,b in free:
            if i>=x+W or j>=y+H or i+a<=x or j+b<=y:nxt.append((i,j,a,b));continue
            if i<x:nxt.append((i,j,x-i,b))
            if j<y:nxt.append((i,j,a,y-j))
            if i+a>x+W:nxt.append((x+W,j,i+a-x-W,b))
            if j+b>y+H:nxt.append((i,y+H,a,j+b-y-H))
        free=[r for r in set(nxt) if not any(q!=r and q[0]<=r[0] and q[1]<=r[1] and q[0]+q[2]>=r[0]+r[2] and q[1]+q[3]>=r[1]+r[3] for q in nxt)]
        tile=im.convert('RGBa').resize((w,h),Image.Resampling.LANCZOS).convert('RGBA')
        atlas.paste(Image.fromarray(np.pad(np.array(tile),((4,4),(4,4),(0,0)),mode='edge')),(x,y))
        parts.append(dict(spec,uv=[x+4,y+4,w,h]))
    return atlas,sorted(parts,key=lambda p:p['z'])
model={'version':1,'placeholder':True,'tiers':{}}
for tier,size,scale,maxbytes in [('high',2048,1,900000),('mid',1536,.82,550000),('low',1024,.57,300000)]:
    while not (result:=pack(size,scale)):scale*=.94
    image,parts=result
    path=out/'atlas'/tier/'vimo_pair_0.webp'
    path.parent.mkdir(parents=True,exist_ok=True)
    image.save(path,quality=91,method=6)
    print(tier,path.stat().st_size,scale)
    assert path.stat().st_size<=maxbytes
    model['tiers'][tier]=parts
(out/'rig').mkdir(parents=True, exist_ok=True)
(out/'rig'/'vimo_pair.rig.json').write_text(json.dumps(model,indent=1)+'\n')
