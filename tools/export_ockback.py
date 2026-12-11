#!/usr/bin/env python3
"""Export the MAPOCK parallax back layer (OCKBACK.PCX, da1[48], palette
MAPOCK.PAL da1[5]) to Resources/Stages/OCKBACK.png (656x400).

loadBossOckStage (file 0x138770) loads it with loadPCX(48) (call file
0x1387D7) into the back-scroll buffer DS:0x5d8e; the tile renderer
(setView, file 0x140BB0) copies tile-0 / masked-tile transparent pixels
from that buffer at (BackX, BackY) = DS:0x5d7a/0x5d7e, which
BadakControl (process file 0x13C9A0) drifts. The port's Stages/MAPOCK.png
is only the tile border frame (interior transparent), so this layer is
drawn behind it as a separate node (v4.200).
Palette scaling is <<2 only, matching the existing MAPOCK.png border
colour (palette index 14 -> (252,68,100)).
usage: export_ockback.py <out Resources dir> [da dir]"""
import sys, os, struct
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, dosarc
from PIL import Image

if len(sys.argv) > 2:
    dosarc.D = sys.argv[2] if sys.argv[2].endswith('/') else sys.argv[2] + '/'
out = sys.argv[1]

def load_entry(n, name):
    """Read one archive entry without loading the whole .da file."""
    with open(os.path.join(dosarc.D, f'Popple.da{n}'), 'rb') as f:
        cnt, = struct.unpack_from('<I', f.read(6), 2)
        for i in range(cnt):
            off, sz = struct.unpack_from('<II', f.read(8))
            meta = f.read(13)
            if dosarc.dec(meta) == name:
                f.seek(off); return f.read(sz)
    raise KeyError(name)

def pcx(b):
    xmin, ymin, xmax, ymax = struct.unpack_from('<HHHH', b, 4)
    w, h = xmax - xmin + 1, ymax - ymin + 1
    assert b[65] == 1  # one plane, 8bpp indexed
    px = bytearray(); i = 128
    while len(px) < w * h:
        c = b[i]; i += 1
        if c >= 0xC0:
            px.extend([b[i]] * (c & 0x3F)); i += 1
        else:
            px.append(c)
    return w, h, np.frombuffer(bytes(px[:w * h]), np.uint8).reshape(h, w)

pal = load_entry(1, 'MAPOCK.PAL')
P = (np.frombuffer(pal, np.uint8).reshape(256, 3).astype(int) << 2).astype(np.uint8)
w, h, idx = pcx(load_entry(1, 'OCKBACK.PCX'))
assert (w, h) == (656, 400), (w, h)
os.makedirs(f'{out}/Stages', exist_ok=True)
Image.fromarray(P[idx]).save(f'{out}/Stages/OCKBACK.png')
print('OCKBACK', w, h, 'unique indices', len(np.unique(idx)))
