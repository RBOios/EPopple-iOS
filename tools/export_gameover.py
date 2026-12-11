#!/usr/bin/env python3
"""Export GAMEOVE2.PSP (da4[86], loaded by gameOver file 0x6D880 into sprite slot 17)
to Resources/Title/gameover/gameover_00.png .. _19.png (loose, like the title art).
Palette: STAGE1.PAL — gameOver runs over the current stage palette, and the stage
palettes share the low indices this set uses (1..12, 25..34, 88..90, 104..135...).
usage: export_gameover.py <out Resources dir> [da dir]"""
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, dosarc, psp
from PIL import Image

def load_entry(n, name):
    with open(os.path.join(D, f'Popple.da{n}'), 'rb') as f:
        import struct
        cnt, = struct.unpack_from('<I', f.read(6), 2)
        for i in range(cnt):
            off, sz = struct.unpack_from('<II', f.read(8))
            meta = f.read(13)
            if dosarc.dec(meta) == name:
                f.seek(off); return f.read(sz)
    raise KeyError(name)

D = sys.argv[2] if len(sys.argv) > 2 else dosarc.D
out = sys.argv[1]
pal = load_entry(1, 'STAGE1.PAL')
spr = psp.decode_psp(load_entry(4, 'GAMEOVE2.PSP'))
P = np.frombuffer(pal, np.uint8).reshape(256, 3).astype(int)
P = ((P << 2) | (P >> 4)).astype(np.uint8)
os.makedirs(f'{out}/Title/gameover', exist_ok=True)
for i, idx in enumerate(spr):
    rgba = np.zeros(idx.shape + (4,), np.uint8)
    m = idx >= 0
    rgba[m, :3] = P[idx[m]]; rgba[m, 3] = 255
    Image.fromarray(rgba, 'RGBA').save(f'{out}/Title/gameover/gameover_{i:02d}.png')
print('GAMEOVE2', len(spr), 'sprites')
