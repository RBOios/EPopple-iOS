import pickle,struct,re,json,bisect
syms=pickle.load(open('/home/claude/work/exe/syms.pkl','rb'))
obj2=open('/home/claude/work/exe/obj2.bin','rb').read()
cur='(global)'
rows=[]
for p,n,a,h in syms:
    m=re.search(r'\$(?:ct|dt):(\w+)\$',n) or re.search(r'\$:(\w+)\$n',n)
    if m: cur=m.group(1)
    rows.append((p,n,a,h,cur))
allad=sorted(set(a for _,_,a,_,_ in rows if a<len(obj2)))
def nxt(a):
    i=bisect.bisect_right(allad,a)
    return allad[i] if i<len(allad) else len(obj2)
ET={'s':('h',2),'us':('H',2),'i':('i',4),'a':('b',1),'c':('b',1),'uc':('B',1)}
out={}
for p,n,a,h,c in rows:
    if a>=len(obj2) or '[]' not in n or n.startswith('W?$W') or '[][' in n: continue
    t=n.split('$n',1)[1] if '$n' in n else ''
    t=t.replace('x','',1)
    mm=re.match(r'\[\](\w+)',t)
    if not mm: continue
    k=None
    for cand in ('us','uc','s','i','a','c'):
        if mm.group(1).startswith(cand): k=cand;break
    if not k: continue
    f,sz=ET[k]
    ln=(nxt(a)-a)//sz
    if ln<=0 or ln>3000: continue
    vals=list(struct.unpack_from('<%d%s'%(ln,f),obj2,a))
    nm=n[2:].split('$')[0]
    out.setdefault(c,[]).append(dict(name=nm,addr=a,elem=f,count=ln,values=vals,symfilepos=p))
if __name__=='__main__':
    json.dump(out,open('/home/claude/work/exe/tables_by_class.json','w'))
    print(len(out), sum(len(v) for v in out.values()))
    for c,v in out.items(): print(c,len(v),[x['name'] for x in v][:6])
