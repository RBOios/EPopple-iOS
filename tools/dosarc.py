import struct,os
D='/home/claude/work/pc/x/EPopple_221120/'
def dec(meta):
    s='';i=0
    while i<len(meta) and meta[i]!=0:
        c=meta[i]
        if c==0x06: s+='.'
        elif 0x19<=c<=0x19+25: s+=chr(ord('A')+c-0x19)
        elif 0x08<=c<=0x11: s+=str(c-0x08)
        else: s+='<%02x>'%c
        i+=1
    return s
def load(n):
    b=open(D+f'Popple.da{n}','rb').read(); cnt,=struct.unpack_from('<I',b,2); p=6; out=[]
    for i in range(cnt):
        off,sz=struct.unpack_from('<II',b,p); meta=b[p+8:p+21]; p+=21
        out.append((i,dec(meta),off,sz,meta,b[off:off+sz]))
    return out
if __name__=='__main__':
    for n in range(1,6):
        L=load(n); print('da%d'%n,len(L)); print('  ',' '.join(x[1] for x in L))
