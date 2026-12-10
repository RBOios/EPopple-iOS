import struct, glob, re, os, sys
from PIL import Image
T='/home/claude/work/out/tex/'
def load_mfm(path):
    b=open(path,'rb').read()
    assert b[:22]==b'Frames of Sprite V1.2 '
    n1,n2=struct.unpack_from('<II',b,22); p=30
    recs=[]
    for i in range(n1):
        recs.append((b[p],struct.unpack_from('<H',b,p+1)[0],b[p+3:p+7])); p+=7
    parts=[struct.unpack_from('<hhh',b,p+6*i) for i in range(n2)]
    assert p+6*n2==len(b)
    return recs,parts
_cache={}
def sprites_for(prefix):
    if prefix in _cache: return _cache[prefix]
    d={}
    for f in glob.glob(T+'*/'+prefix+'_PSP_*.png'):
        m=re.search(re.escape(prefix)+r'_PSP_(\d+)_\d+\.png$',f)
        if m: d[int(m.group(1))]=f
    _cache[prefix]=d; return d
def compose(prefix,recs,parts,i,flipy=False):
    sp=sprites_for(prefix); a,st,ex=recs[i]
    items=[]
    for si,x,y in parts[st:st+a]:
        if si not in sp: continue
        im=Image.open(sp[si]).convert('RGBA'); items.append((im,x,y))
    return items
def render(items,pad=4):
    if not items: return Image.new('RGBA',(1,1))
    x0=min(x for im,x,y in items); y0=min(y for im,x,y in items)
    x1=max(x+im.width for im,x,y in items); y1=max(y+im.height for im,x,y in items)
    c=Image.new('RGBA',(x1-x0,y1-y0),(0,0,0,0))
    for im,x,y in items: c.alpha_composite(im,(x-x0,y-y0))
    return c
