import re,json,sys,collections,bisect
sys.argv=[sys.argv[0]]
from stateinfo import dis,syms,span
byaddr={}
for p,n,a,h in syms:
    if a<0x200000: byaddr.setdefault(a,n)
def pretty(n):
    n=n.replace('W?','')
    return n
CTRL=re.compile(r'^W\?\$ct:((?:Control|Stage\d+Control|Event\d+control|Snow_|Boss|Ock|Badak|.*Control).*?)\$n\((.*)\)_$')
cls={}
for p,n,a,h in syms:
    m=re.match(r'W\?\$ct:(\w+)\$n\((.*)\)_$',n)
    if m and re.search(r'Control|Event|Boss\d?Event|Badak|Ock',m.group(1)): cls[m.group(1)]=(a,m.group(2))
proc={}
for p,n,a,h in syms:
    m=re.match(r'W\?process\$:(\w+)\$n\(\)a$',n)
    if m: proc[m.group(1)]=a
res={}
for c,(a,sig) in sorted(cls.items(),key=lambda x:x[1][0]):
    if c not in proc: continue
    pa=proc[c]; L=dis(pa); size=span(pa)-pa
    calls=collections.Counter(); 
    for l in L:
        m=re.search(r'call (?:dword )?0x([0-9a-f]+)$',l)
        if m:
            t=int(m.group(1),16)-0x10000
            calls[pretty(byaddr.get(t,hex(t)))]+=1
    spawn=[k for k in calls if '$ct:' in k]
    res[c]={'ctor_sig':sig,'process':hex(pa),'size':size,'calls':dict(calls.most_common(25)),'spawns':spawn}
json.dump(res,open('/home/claude/work/exe/events.json','w'),indent=1)
print(len(res))
for c,v in list(res.items())[:6]: print(c,v['size'],v['spawns'],list(v['calls'])[:8])
