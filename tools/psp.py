import struct,numpy as np
def decode_psp(b):
    pass  # signature is 'Compiled SPR', zeros, or other junk
    n=struct.unpack_from('<I',b,12)[0]
    dims=[struct.unpack_from('<II',b,16+8*i) for i in range(n)]
    p=16+8*n
    out=[]
    for i,(w,h) in enumerate(dims):
        sz=struct.unpack_from('<I',b,p)[0];q=p+4
        idx=-np.ones((h,w),np.int16)
        for y in range(h):
            x=b[q];q+=1
            while x<w:
                N=b[q];q+=1
                idx[y,x:x+N]=list(b[q:q+N]);q+=N;x+=N
                G=b[q];q+=1;x+=G
            assert x==w and b[q]==0xff,(i,y,x,w)
            q+=1
        assert q-p-4==sz,(i,q-p-4,sz)
        out.append(idx);p+=4+sz
    assert p==len(b),(p,len(b))
    return out
