#!/usr/bin/env python3
"""Export the special-room background event set (SPECIAL.MFM frames + BACKSP.PSP sprites, palette SPECIAL.PAL)
to Resources/Data/SPECIAL.json + Resources/Sprites/SPECIAL/SPECIAL_0000.png (same layout as the other sets).
The exe's ControlSpecialRoomEvent::show draws showEventFrame(0x9f,0xb4, frame=[+0x15]) every tick; the 1P
sequence runs frames 150..298 (state 8 sub 1, 1 frame per 2 ticks). The other 150-frame runs are the 2P
variants (0..149 both players, 300..449 P2 only, 450..599 2P second phase) and are exported too.
usage: export_special.py <out Resources dir> [da dir]"""
import sys, os, json, struct
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, dosarc, psp
from PIL import Image

def mfm(b):
    assert b[:22] == b'Frames of Sprite V1.2 '
    n1, n2 = struct.unpack_from('<II', b, 22); p = 30
    recs = []
    for i in range(n1):
        recs.append((b[p], struct.unpack_from('<H', b, p + 1)[0], b[p + 3], b[p + 4])); p += 7
    parts = [struct.unpack_from('<hhh', b, p + 6 * i) for i in range(n2)]
    assert p + 6 * n2 == len(b)
    return recs, parts

def load_entry(n, name):
    """Read one archive entry without loading the whole .da file (dosarc.load keeps every entry in memory)."""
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
pal = load_entry(1, 'SPECIAL.PAL')
recs, parts = mfm(load_entry(3, 'SPECIAL.MFM'))
spr = psp.decode_psp(load_entry(4, 'BACKSP.PSP'))
P = np.frombuffer(pal, np.uint8).reshape(256, 3).astype(int)
P = ((P << 2) | (P >> 4)).astype(np.uint8)
frames = []
for a, st, e0, e1 in recs:
    p = []
    for si, x, y in parts[st:st + a]: p += [si, x, y]
    frames.append({'p': p, 'e': [e0, e1, 0, 0]})
os.makedirs(f'{out}/Data', exist_ok=True); os.makedirs(f'{out}/Sprites/SPECIAL', exist_ok=True)
json.dump({'set': 'SPECIAL', 'spriteCount': len(spr), 'frames': frames}, open(f'{out}/Data/SPECIAL.json', 'w'), separators=(',', ':'))
for i, idx in enumerate(spr):
    if idx.size == 0: idx = -np.ones((1, 1), np.int16)
    rgba = np.zeros(idx.shape + (4,), np.uint8)
    m = idx >= 0
    rgba[m, :3] = P[idx[m]]; rgba[m, 3] = 255
    Image.fromarray(rgba, 'RGBA').save(f'{out}/Sprites/SPECIAL/SPECIAL_{i:04d}.png')
print('SPECIAL', len(frames), 'frames', len(spr), 'sprites')
