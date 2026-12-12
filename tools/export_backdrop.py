#!/usr/bin/env python3
"""Export DOS stage backdrop PCXs (v4.223).

The port stage images are only the tile/foreground layer; DOS draws a
back-scroll PCX behind masked/transparent tiles (loadPCX into the
back buffer, makeBackScroll1/2/3/6/7 files 0x6DEC0/0x6E150/0x6E3F0/
0x6E540/0x6E670). Without it the transparent upper map area showed
the black scene background instead of the red sky / city silhouette.
Mapping (stage loaders, loadPCX arg): MAP000/001/003EV/BOSS2/BOSS3/SPCL ST1BACK,
MAP002 ST2BACK, MAP003 ST3BACK, MAP004 ST4BACK, MAP006 ST6BACK,
MAP007 ST7BACK, MAPBOSS1 BSWBACK1 (BOSS1.PAL), MAPBOSS4 STB4BACK. Palette <<2 like export_ockback.py.
usage: export_backdrop.py <out Resources dir> [da dir]"""
import sys, os, struct
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, dosarc
from PIL import Image
if len(sys.argv) > 2:
    dosarc.D = sys.argv[2] if sys.argv[2].endswith('/') else sys.argv[2] + '/'
out = sys.argv[1]
def load_entry(n, name):
    with open(os.path.join(dosarc.D, f'Popple.da{n}'), 'rb') as f:
        cnt, = struct.unpack_from('<I', f.read(6), 2)
        for i in range(cnt):
            off, sz = struct.unpack_from('<II', f.read(8)); meta = f.read(13)
            if dosarc.dec(meta) == name:
                f.seek(off); return f.read(sz)
    raise KeyError(name)
def pcx(b):
    xmin, ymin, xmax, ymax = struct.unpack_from('<HHHH', b, 4)
    w, h = xmax - xmin + 1, ymax - ymin + 1
    px = bytearray(); i = 128
    while len(px) < w * h:
        c = b[i]; i += 1
        if c >= 0xC0: px.extend([b[i]] * (c & 0x3F)); i += 1
        else: px.append(c)
    return w, h, np.frombuffer(bytes(px[:w * h]), np.uint8).reshape(h, w)
jobs = [('ST1BACK','STAGE1'),('ST2BACK','STAGE2'),('ST3BACK','STAGE3'),
        ('ST4BACK','STAGE4'),('ST6BACK','STAGE6'),('ST7BACK','STAGE7'),
        ('STB4BACK','MAPBOSS4'),('BSWBACK1','BOSS1')]   # v4.230: Boss1 loadPCX(28); Boss2/3/Special reuse ST1BACK
os.makedirs(f'{out}/Stages/backdrop', exist_ok=True)
for name, palname in jobs:
    pal = load_entry(1, palname + '.PAL')
    P = (np.frombuffer(pal, np.uint8).reshape(256, 3).astype(int) << 2).astype(np.uint8)
    w, h, idx = pcx(load_entry(1, name + '.PCX'))
    Image.fromarray(P[idx]).save(f'{out}/Stages/backdrop/{name}.png', optimize=True)
    print(name, w, h)
