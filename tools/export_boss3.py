#!/usr/bin/env python3
"""Export the Boss3 background/cooler/laser set (B3BACK.NFS da3[85] + B3BACK.PSP da4[2],
palette POWBOSS.PAL da1[10]) to Resources/Data/B3BACK.json + Resources/Sprites/B3BACK/*.png.

loadBoss3Stage (file 0xDE290) loads loadPal(10), loadSprite(2, slot 14) and
loadNFSFrames(85, ...): slot 14 is B3BACK. CoolerShow/RedAlert/Laser/LaserPortClient
all draw PSP sprite indices from slot 14 via putSprite (cooler 71/74/77-79, death
80-95, RedAlert 45-47, laser port 25, laser bolts 53-70), so the port draws those
sprites directly with Library.partTexture; the NFS frames (88, background objects)
are exported too for completeness.
usage: export_boss3.py <out Resources dir> [da dir]"""
import sys, os, json, struct
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, dosarc, psp
from PIL import Image

def nfs(b):
    assert b[:22] == b'Frames of Sprite V1.2 '
    n1, n2 = struct.unpack_from('<II', b, 22); p = 30
    recs = []
    for i in range(n1):
        recs.append((b[p], struct.unpack_from('<H', b, p + 1)[0], b[p + 3], b[p + 4])); p += 5
    parts = [struct.unpack_from('<hhh', b, p + 6 * i) for i in range(n2)]
    assert p + 6 * n2 == len(b)
    return recs, parts

def load_entry(n, name):
    """Read one archive entry without loading the whole .da file."""
    with open(os.path.join(D, f'Popple.da{n}'), 'rb') as f:
        cnt, = struct.unpack_from('<I', f.read(6), 2)
        for i in range(cnt):
            off, sz = struct.unpack_from('<II', f.read(8))
            meta = f.read(13)
            if dosarc.dec(meta) == name:
                f.seek(off); return f.read(sz)
    raise KeyError(name)

D = sys.argv[2] if len(sys.argv) > 2 else dosarc.D
out = sys.argv[1]
pal = load_entry(1, 'POWBOSS.PAL')
recs, parts = nfs(load_entry(3, 'B3BACK.NFS'))
spr = psp.decode_psp(load_entry(4, 'B3BACK.PSP'))
P = np.frombuffer(pal, np.uint8).reshape(256, 3).astype(int)
P = ((P << 2) | (P >> 4)).astype(np.uint8)
frames = []
for a, st, e0, e1 in recs:
    p = []
    for si, x, y in parts[st:st + a]: p += [si, x, y]
    frames.append({'p': p, 'e': [e0, e1, 0, 0]})
os.makedirs(f'{out}/Data', exist_ok=True); os.makedirs(f'{out}/Sprites/B3BACK', exist_ok=True)
json.dump({'set': 'B3BACK', 'spriteCount': len(spr), 'frames': frames}, open(f'{out}/Data/B3BACK.json', 'w'), separators=(',', ':'))
for i, idx in enumerate(spr):
    if idx.size == 0: idx = -np.ones((1, 1), np.int16)
    rgba = np.zeros(idx.shape + (4,), np.uint8)
    m = idx >= 0
    rgba[m, :3] = P[idx[m]]; rgba[m, 3] = 255
    Image.fromarray(rgba, 'RGBA').save(f'{out}/Sprites/B3BACK/B3BACK_{i:04d}.png')
print('B3BACK', len(frames), 'frames', len(spr), 'sprites')
