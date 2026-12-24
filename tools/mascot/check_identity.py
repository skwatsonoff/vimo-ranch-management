"""Review metrics only. Pose difference makes edge SSIM a weak proxy."""
from PIL import Image,ImageFilter
from pathlib import Path
import numpy as np,json
base=Path('design/mascot')
ref=Image.open(base/'reference/vimo_reference_master.png').convert('RGB')
model=json.load(open('assets/mascot/rig/vimo_pair.rig.json'))
def edge(im,rect):
    f=im.crop(rect).resize((96,96)).convert('L').filter(ImageFilter.FIND_EDGES)
    return np.asarray(f,dtype=float)[1:-1,1:-1]
def hist(im):
    a=np.asarray(im.resize((96,96))).reshape(-1,3)
    return np.histogramdd(a,bins=8,range=[(0,256)]*3)[0]/len(a)
for tier,parts in model['tiers'].items():
    atlas=Image.open('assets/mascot/atlas/'+tier+'/vimo_pair_0.webp')
    out=Image.new('RGBA',ref.size,ref.getpixel((5,5)))
    for p in parts:
        x,y,w,h=p['rect']
        a,b,c,d=p['uv']
        out.alpha_composite(atlas.crop((a,b,a+c,b+d)).resize((w,h)),(x,y))
    out=out.convert('RGB')
    a=edge(ref,(340,180,660,540))
    b=edge(out,(246,179,541,448))
    ssim=(2*a.mean()*b.mean()+6.5)*(2*np.mean((a-a.mean())*(b-b.mean()))+58.5)/((a.mean()**2+b.mean()**2+6.5)*(a.var()+b.var()+58.5))
    print(tier,'RGB histogram TV',round(abs(hist(ref)-hist(out)).sum()/2,4),'global face edge SSIM',round(ssim,4))
    if tier=='high':out.resize((650,650)).save('/tmp/vimo-check.png')
