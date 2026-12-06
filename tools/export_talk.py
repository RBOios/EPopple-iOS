#!/usr/bin/env python3
"""Export the dialog-bubble sets (TALKnX.MFM frames + FNTnX.PSP glyph sprites, 'X' = Korean text; EX = English, JX = Japanese)
to Resources/Data/TALKnX.json + Resources/Sprites/TALKnX/TALKnX_0000.png (same layout as the other sets).
Each TALK frame is one typewriter step of a speech bubble (bubble outline + the glyphs revealed so far).
usage: export_talk.py <out Resources dir> TALK1X TALK2X ...   (FNT name = 'FNT' + name[4:], palette STAGE1.PAL)"""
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

out = sys.argv[1]
files = {x[1]: x[5] for n in (1, 2, 3, 4, 5) for x in dosarc.load(n)}
P = np.frombuffer(files['STAGE1.PAL'], np.uint8).reshape(256, 3).astype(int)
P = ((P << 2) | (P >> 4)).astype(np.uint8)
for name in sys.argv[2:]:
    recs, parts = mfm(files[name + '.MFM'])
    spr = psp.decode_psp(files['FNT' + name[4:] + '.PSP'])
    frames = []
    for a, st, e0, e1 in recs:
        p = []
        for si, x, y in parts[st:st + a]: p += [si, x, y]
        frames.append({'p': p, 'e': [e0, e1, 0, 0]})
    os.makedirs(f'{out}/Data', exist_ok=True); os.makedirs(f'{out}/Sprites/{name}', exist_ok=True)
    json.dump({'set': name, 'spriteCount': len(spr), 'frames': frames}, open(f'{out}/Data/{name}.json', 'w'), separators=(',', ':'))
    for i, idx in enumerate(spr):
        if idx.size == 0: idx = -np.ones((1, 1), np.int16)
        rgba = np.zeros(idx.shape + (4,), np.uint8)
        m = idx >= 0
        rgba[m, :3] = P[idx[m]]; rgba[m, 3] = 255
        Image.fromarray(rgba, 'RGBA').save(f'{out}/Sprites/{name}/{name}_{i:04d}.png')
    print(name, len(frames), 'frames', len(spr), 'sprites')
