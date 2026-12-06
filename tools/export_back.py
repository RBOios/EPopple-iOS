#!/usr/bin/env python3
"""Export a stage 'Back' frame set (BACKSTn.NFS + BACKSTn.PSP from the DOS archives) to
Resources/Data/BACKSTn.json + Resources/Sprites/BACKSTn/BACKSTn_0000.png (same layout as the other sets).
usage: export_back.py <out Resources dir> BACKST4:STAGE4.PAL BACKST6:STAGE6.PAL"""
import sys, os, json, struct
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, dosarc, psp
from PIL import Image

def nfs(b):
    n1, n2 = struct.unpack_from('<II', b, 22); p = 30
    recs = []
    for i in range(n1):
        recs.append((b[p], struct.unpack_from('<H', b, p + 1)[0], b[p + 3], b[p + 4])); p += 5
    parts = [struct.unpack_from('<hhh', b, p + 6 * i) for i in range(n2)]
    assert p + 6 * n2 == len(b)
    return recs, parts

out = sys.argv[1]
files = {x[1]: x[5] for n in (1, 3, 4) for x in dosarc.load(n)}
for arg in sys.argv[2:]:
    name, palname = arg.split(':')
    recs, parts = nfs(files[name + '.NFS'])
    spr = psp.decode_psp(files[name + '.PSP'])
    P = np.frombuffer(files[palname], np.uint8).reshape(256, 3).astype(int)
    P = ((P << 2) | (P >> 4)).astype(np.uint8)
    frames = []
    for a, st, e0, e1 in recs:
        p = []
        for si, x, y in parts[st:st + a]: p += [si, x, y]
        frames.append({'p': p, 'e': [e0, e1, 0, 0]})
    os.makedirs(f'{out}/Data', exist_ok=True); os.makedirs(f'{out}/Sprites/{name}', exist_ok=True)
    json.dump({'set': name, 'spriteCount': len(spr), 'frames': frames}, open(f'{out}/Data/{name}.json', 'w'), separators=(',', ':'))
    for i, idx in enumerate(spr):
        if idx.size == 0: idx = -np.ones((1, 1), np.int16)   # empty sprite -> 1x1 transparent
        rgba = np.zeros(idx.shape + (4,), np.uint8)
        m = idx >= 0
        rgba[m, :3] = P[idx[m]]; rgba[m, 3] = 255
        Image.fromarray(rgba, 'RGBA').save(f'{out}/Sprites/{name}/{name}_{i:04d}.png')
    print(name, len(frames), 'frames', len(spr), 'sprites')
