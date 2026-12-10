import struct,sys
D=open('/home/claude/work/exe/obj2.bin','rb').read()
B1=D[0x1410:0x1450]; B2=D[0x1450:0x1490]
class Floor:
    def __init__(s,path):
        b=open(path,'rb').read()
        s.W,s.H,s.k=struct.unpack('<III',b[:12]); s.d=b[12:]
    def z(s,x,y):
        if x<0 or x>=s.W*8: return 1
        if y<0 or y>=s.H*8: return 0x270f
        o=((y>>3)*s.W+(x>>3))*7
        v=s.d[o]|s.d[o+1]<<8
        if v&0x8000: return v&~0x80 & 0xffff if False else (v&0x7fff)
        hi=v>>8
        if hi&0x40:
            i=B1[(y%8)*8+x%8]; w=s.d[o+i*2]|s.d[o+i*2+1]<<8; return w&0x3fff
        i=B2[(y%8)*8+x%8]; w=s.d[o+i*2]|s.d[o+i*2+1]<<8; return w&0x1fff
if __name__=='__main__':
    import glob
    for p in sorted(glob.glob('/home/claude/work/out/dos_pkg/maps/FLOOR*.DAT')):
        f=Floor(p); vals={}
        for y in range(0,f.H*8,4):
            for x in range(0,f.W*8,4):
                z=f.z(x,y); vals[z]=vals.get(z,0)+1
        top=sorted(vals.items(),key=lambda t:-t[1])[:8]
        print(p.split('/')[-1],f.W,f.H,len(f.d)-f.W*f.H*7,top)
