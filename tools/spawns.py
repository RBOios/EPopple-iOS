import sys,re,json
sys.path.insert(0,'/home/claude/tools')
import stateinfo as S
ctor={}
for p,n,a,h in S.syms:
    m=re.match(r'W\?\$ct:(\w+)\$n\((.*?)\)_',n)
    if m and a<0x200000: ctor[0x10000+a]=(m.group(1),m.group(2))
def num(s):
    s=s.replace('byte ','').replace('dword ','').replace('+','')
    try: return int(s,16) if s.startswith(('0x','-0x')) else int(s)
    except: return s
def spawns(a):
    L=S.dis(a);out=[];regs={};pushes=[]
    for l in L:
        t=l.split(None,2)
        if len(t)<3: continue
        ins=t[2]
        m=re.match(r'mov (eax|edx|ebx|ecx),(0x[0-9a-f]+|-?\d+)$',ins)
        if m: regs[m.group(1)]=num(m.group(2));continue
        m=re.match(r'mov (eax|edx|ebx|ecx),(\w+)$',ins)
        if m: regs[m.group(1)]=m.group(2);continue
        if re.match(r'xor (e..),\1$',ins): regs[ins.split()[1].split(',')[0]]=0;continue
        m=re.match(r'push (.+)$',ins)
        if m: pushes.append(num(m.group(1)));continue
        m=re.match(r'call 0x([0-9a-f]+)$',ins)
        if m:
            tgt=int(m.group(1),16)
            if tgt in ctor:
                out.append(dict(cls=ctor[tgt][0],sig=ctor[tgt][1],edx=regs.get('edx'),ebx=regs.get('ebx'),ecx=regs.get('ecx'),stack=pushes[::-1]))
            if tgt in ctor or tgt==0x121248: regs={k:v for k,v in regs.items() if k=='eax' and False};pushes=[]
            elif tgt!=0x121248: pushes=[]
            continue
        if ins.startswith('j') and not ins.startswith('jmp'): pass
    return out
if __name__=='__main__':
    for n in sys.argv[1:]:
        a=int(n,16);sp=spawns(a);print(hex(a),len(sp))
        for s in sp[:25]: print(' ',s)
