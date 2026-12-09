import struct,json,sys
from collections import deque
R='EPopple_project/ios/Resources/'
gates=json.load(open(R+'Data/_gates.json'))
el=json.load(open(R+'Data/_elevators.json')); sk=json.load(open(R+'Data/_sunk.json'))
def load(n):
    b=open(R+'Floor/%s.DAT'%n,'rb').read(); w,h=struct.unpack_from('<II',b,0); d=b[12:]
    def z(x,y):
        if x<0 or x>=w*8: return 1
        if y<0 or y>=h*8: return 0x270f
        o=((y>>3)*w+(x>>3))*7; v=d[o]|d[o+1]<<8
        if v&0x8000: return v&0x7fff
        k=(y&7)*8+(x&7)
        i=(1 if (k%8)+(k//8)<7 else 0) if (v>>8)&0x40 else (1 if (k%8)>(k//8) else 0)
        wv=d[o+i*2]|d[o+i*2+1]<<8
        return wv&(0x3fff if (v>>8)&0x40 else 0x1fff)
    return w,h,z
TARGETS=[('MAP006',303,1550)]   # Stage 6 key door trigger (v4.100)
real=lambda v: v not in(0,1,999,1999,3333,9999,0x270f)
def run(st,fl,up,gap):
    w,h,z0=load(fl)
    boxes=[(e['x'],e['y'],e['hi'],False,e['lo']) for e in el.get(st,[])]+[(e['x'],e['y'],e['hi'],True,e['lo']) for e in sk.get(st,[])]
    def zz(x,y,lowest):
        for bx,by,bh,m,bl in boxes:
            if bx<=x<bx+56 and by<=y<by+24:
                if m:
                    cx,cy=(x-bx)>>3,(y-by)>>3
                    if (cx>6) if cy==1 else (cx<1 or cx>5): continue
                return bl if lowest else bh
        return z0(x,y)
    z=lambda x,y: zz(x,y,False)   # height once on the block (max)
    zl=lambda x,y: zz(x,y,True)   # height needed to step onto it (block at its lowest)
    gs=gates[st]; s=gs[0]
    sx,sy=s['x']+(-40 if s['face']==1 else 40),s['y']
    # start cell: nearest real
    start=None
    for r in range(0,60,4):
        for dx in range(-r,r+1,4):
            for dy in(-r,r):
                if real(z(sx+dx,sy+dy)): start=(sx+dx,sy+dy);break
            if start:break
        if start:break
    if not start: return None
    # cell flood with jump: from a cell can move to neighbour if real and height<=cur+up; also hop over pits (value1) up to gap px along axis to real cell with h<=cur+up
    seen={(start[0]//4,start[1]//4)};q=deque(seen)
    while q:
        cx,cy=q.popleft();cz=z(cx*4,cy*4)
        for dx,dy in((1,0),(-1,0),(0,1),(0,-1)):
            n=(cx+dx,cy+dy)
            if n in seen: continue
            nz=z(n[0]*4,n[1]*4); nl=zl(n[0]*4,n[1]*4)
            if real(nz) and nl<=cz+up: seen.add(n);q.append(n)
            elif nz==1 and gap:
                for s2 in range(2,gap//4+1):
                    m=(cx+dx*s2,cy+dy*s2); mz=z(m[0]*4,m[1]*4)
                    if real(mz):
                        if zl(m[0]*4,m[1]*4)<=cz+up and m not in seen: seen.add(m);q.append(m)
                        break
                    if mz!=1: break
    tot=sum(1 for y in range(0,h*8,4) for x in range(0,w*8,4) if real(z(x,y)))
    gr=[(g['x'],g['y'],g['codes'],((g['x']+40)//4,g['y']//4) in seen or any(((g['x']+dx)//4,(g['y']+dy)//4) in seen for dx in range(0,56,8) for dy in(-8,0,8,16)) ) for g in gs]
    tg=[(tx,ty,any(((tx+dx)//4,(ty+dy)//4) in seen for dx in range(-24,25,8) for dy in range(-16,17,8))) for (st2,tx,ty) in TARGETS if st2==st]
    return len(seen),tot,gr,tg
for st,fl in [('MAP000','FLOOR0'),('MAP001','FLOOR1'),('MAP002','FLOOR2'),('MAP003','FLOOR3'),('MAP004','FLOOR4'),('MAP005','FLOOR5'),('MAP006','FLOOR6'),('MAP007','FLOOR7')]:
    try:
        for up,gap in((6,0),(54,104)):
            r=run(st,fl,up,gap); print(st,up,gap,r and r[:2], r and [(a,b,c) for a,b,c,d in r[2] if not d], r and r[3])
    except Exception as e: print(st,'err',e)
