import struct, sys
def parse(path):
    d = open(path,'rb').read()
    base = struct.unpack_from('<I', d, 0x3c)[0]
    h = struct.unpack_from('<2sBBIHHIIIIIIIIIIIIIIIIIIIIIIIIIIII', d, base)
    return d, base
def load(path):
    d = open(path,'rb').read()
    base = struct.unpack_from('<I', d, 0x3c)[0]
    assert d[base:base+2]==b'LE'
    u = lambda o: struct.unpack_from('<I', d, base+o)[0]
    H = dict(flags=u(0x10), npages=u(0x14), eip_obj=u(0x18), eip=u(0x1c), esp_obj=u(0x20), esp=u(0x24),
             pgsize=u(0x28), lastpg=u(0x2c), fixsz=u(0x30), ldrsz=u(0x38), objtab=u(0x40), nobj=u(0x44), pgmap=u(0x48),
             fixpgtab=u(0x68), fixrec=u(0x6c), impmod=u(0x70), nimpmod=u(0x74), impproc=u(0x78), datapg=u(0x80))
    objs=[]
    for i in range(H['nobj']):
        vs, bs, fl, pi, np_, _ = struct.unpack_from('<IIIIII', d, base+H['objtab']+i*24)
        objs.append(dict(vsize=vs, base=bs, flags=fl, pageidx=pi, npages=np_))
    return d, base, H, objs
if __name__=='__main__':
    d,base,H,objs=load(sys.argv[1])
    print('LE base',base); print({k:hex(v) for k,v in H.items()})
    for i,o in enumerate(objs): print(i+1,{k:hex(v) for k,v in o.items()})
