import re, struct
def load_syms(tail='/home/claude/work/exe/tail.bin'):
    b=open(tail,'rb').read()
    out=[]
    for m in re.finditer(rb'W\?',b):
        p=m.start()
        if p==0: continue
        L=b[p-1]
        if L<4 or p+L+4>len(b): continue
        name=b[p:p+L]
        if not all(0x20<=c<0x7f for c in name): continue
        addr=struct.unpack_from('<I',b,p+L)[0]
        out.append((name.decode(),addr,p))
    return out
if __name__=='__main__':
    s=load_syms();print(len(s))
    d=[x for x in s if '[]' in x[0] and not x[0].startswith('W?$W')]
    for n,a,p in sorted(d,key=lambda x:x[1])[:60]: print(hex(a),n)
