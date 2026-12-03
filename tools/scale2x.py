import sys, os, numpy as np
from PIL import Image
from multiprocessing import Pool

def scale2x(a):
    h, w = a.shape[:2]
    a = a.copy()
    a[a[..., 3] == 0] = 0  # transparent pixels compare equal
    p = np.pad(a, ((1, 1), (1, 1), (0, 0)), mode='edge')
    P = p[1:-1, 1:-1]
    A = p[:-2, 1:-1]   # up
    D = p[2:, 1:-1]    # down
    C = p[1:-1, :-2]   # left
    B = p[1:-1, 2:]    # right
    eq = lambda x, y: (x == y).all(axis=2)
    AB, AC, BD, CD = eq(A, B), eq(A, C), eq(B, D), eq(C, D)
    e0 = AC & ~CD & ~AB
    e1 = AB & ~AC & ~BD
    e2 = CD & ~BD & ~AC
    e3 = BD & ~AB & ~CD
    out = np.empty((h * 2, w * 2, 4), np.uint8)
    out[0::2, 0::2] = np.where(e0[..., None], A, P)
    out[0::2, 1::2] = np.where(e1[..., None], B, P)
    out[1::2, 0::2] = np.where(e2[..., None], C, P)
    out[1::2, 1::2] = np.where(e3[..., None], D, P)
    return out

def job(args):
    src, dst = args
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    im = Image.open(src).convert('RGBA')
    Image.fromarray(scale2x(np.array(im))).save(dst, optimize=True)
    return dst

if __name__ == '__main__':
    root, outroot = sys.argv[1], sys.argv[2]
    jobs = []
    for sub in ('Sprites', 'Stages', 'Effects'):
        for dp, _, fs in os.walk(os.path.join(root, sub)):
            for f in fs:
                if f.endswith('.png'):
                    s = os.path.join(dp, f)
                    jobs.append((s, os.path.join(outroot, os.path.relpath(s, root))))
    print(len(jobs), 'files')
    with Pool(os.cpu_count()) as p:
        for i, _ in enumerate(p.imap_unordered(job, jobs, chunksize=64)):
            if i % 2000 == 0: print(i, flush=True)
