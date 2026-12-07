"""Disassemble a class (ct/process/show/others) using the corrected symbol table.
usage: python3 dumpcls.py Class [obj1.bin] > Class.asm"""
import sys,json,subprocess,os
here=os.path.dirname(os.path.abspath(__file__))
r=json.load(open(os.path.join(here,'real_syms.json')))
b=open(sys.argv[2] if len(sys.argv)>2 else '/home/claude/work/exe/obj1.bin','rb').read()
allv=sorted(set(r.values()))
def d(va,n):
    off=va-0x10000
    open('/tmp/_d.bin','wb').write(b[off:off+n])
    return subprocess.run(['ndisasm','-b32','-o',hex(va),'/tmp/_d.bin'],capture_output=True,text=True).stdout
cls=sys.argv[1]
fs=sorted((a,n) for n,a in r.items() if (':'+cls+'$') in n and '$dt' not in n and a<0x200000 and '$W' not in n)
for a,n in fs:
    nxt=min([x for x in allv if x>a]+[a+0x600])
    print('##',hex(a),n); print(d(a,min(nxt-a,0x900)))
