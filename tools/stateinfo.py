import pickle,re,subprocess,bisect,json,sys
syms=pickle.load(open('/home/claude/work/exe/syms.pkl','rb'))
obj1=open('/home/claude/work/exe/obj1.bin','rb').read()
fn=sorted(set(a for p,n,a,h in syms if re.search(r'\$n\(.*\)',n) and a<0x200000))
def span(a):
    i=bisect.bisect_right(fn,a); return fn[i] if i<len(fn) else len(obj1)
def dis(a):
    e=span(a)
    open('/tmp/f.bin','wb').write(obj1[a:e])
    out=subprocess.run(['ndisasm','-b','32','-o',hex(0x10000+a),'/tmp/f.bin'],capture_output=True,text=True).stdout
    return [l for l in out.splitlines() if not l.startswith('         -')]
def hexint(s): return int(s,16) if s.startswith('0x') else int(s)
FRAME_RE=re.compile(r'mov (?:dword |word )?\[(e..)\+0x15\],(\w+)$')
def analyze(a):
    L=dis(a)
    res={'frame':[], 'tables':[]}
    for i,l in enumerate(L):
        parts=l.split(None,2)
        if len(parts)<3: continue
        ins=parts[2]
        m=FRAME_RE.match(ins)
        if m:
            src=m.group(2)
            if re.match(r'(0x[0-9a-f]+|\d+)$',src):
                res['frame'].append(dict(kind='const',value=hexint(src)))
                continue
            base=None;mod=None;tbl=None
            for j in range(i-1,max(-1,i-14),-1):
                p2=L[j].split(None,2)
                if len(p2)<3: continue
                t=p2[2]
                mm=re.match(r'add %s,(?:byte |dword )?\+?(0x[0-9a-f]+|-?\d+)$'%src,t)
                if mm and base is None: base=hexint(mm.group(1).replace('+',''))
                mm=re.match(r'mov (e[a-d]x),(0x[0-9a-f]+)$',t)
                if mm and mod is None and any('idiv' in x for x in L[j:i]): mod=hexint(mm.group(2))
                mm=re.match(r'mov \w+,\[[^\]]*\+0x([0-9a-f]{4})\]$',t)
                if mm and tbl is None and 0x100<=int(mm.group(1),16)<0x7000: tbl=int(mm.group(1),16)
            res['frame'].append(dict(kind='expr',base=base,mod=mod,table=tbl))
    for l in L:
        ins=l.split(None,2)[2] if len(l.split(None,2))>2 else ''
        if ins.startswith(('call','jmp','j')): continue
        for m in re.finditer(r'\[[^\]]*?\+0x([0-9a-f]{3,5})\]',ins):
            v=int(m.group(1),16)
            if 0x100<=v<0x7000: res['tables'].append(v)
    res['tables']=sorted(set(res['tables']))
    return res
if __name__=='__main__':
    a=int(sys.argv[1]);r=analyze(a);print(json.dumps(r,indent=1)[:3000])
