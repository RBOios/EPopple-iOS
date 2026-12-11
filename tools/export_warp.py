#!/usr/bin/env python3
"""Export the warp-select screen assets (v4.129) from the DOS archives into a Resources tree.

  python3 tools/export_warp.py <pc dir> <out Resources dir>

  pc dir:  folder with Popple.da1/da3/da4 (DOS original; read-only, streamed entry by
           entry -- never load a whole archive, the VM is small)
  out dir: Resources tree to add files to (e.g. a loose tree restored from the packs)

Sources (indices verified against the archive headers):
  WARPMAP1.PCX  da1[73]  (50,845 B)  warp screen background, 640x400 8bpp PCX
  WARP.NFS      da3[110] (3,127 B)   English label frames (53 frames, sprites 49-75)
  WARPK.NFS     da3[111] (1,548 B)   Korean label frames (54 frames, sprites 100-125)
  WARPSPR.PSP   da4[114] (322,153 B) the one sprite set playWarp uses ("sprite 0x72"):
                                 126 sprites -- 6 destination previews (0-11, colour/
                                 grey pairs), tan Latin font (12-48), red Latin font
                                 (49-75), static Korean syllables (76-99), red Korean
                                 font (100-125)

Palette: the PCX carries its own 256-colour 8-bit palette, and every WARPSPR sprite
renders correctly against it (verified visually: starfield background, red "REDBOARD" /
"NAMELESS MOUNTAIN" labels, Korean "붉은지역" / "이름없는산" labels, colour/grey
preview pairs). playWarp switches palettes 0x15-0x1a per warp number 1-6 in the exe;
a single baked PNG cannot carry those, so the base (PCX) palette is used and the
per-number switch stays unported behaviour (see docs/ARENA.md v4.103/v4.105).

Layout (port convention: Data/<set>.json + Sprites/<set>/<set>_NNNN.png, one dir per
frame set because Library.partTexture() derives the dir from the set name; HD/ holds
Scale2x 2x copies, v4.127 precedent):
  Stages/WARPMAP1.png, HD/Stages/WARPMAP1.png
  Data/WARP.json, Data/WARPK.json (spriteCount 126 each)
  Sprites/WARP/WARP_0000..0125.png, Sprites/WARPK/WARPK_0000..0125.png
    (same 126 PSP sprites in both dirs -- WARP.NFS and WARPK.NFS share the single
    WARPSPR.PSP, but each set must be self-contained for partTexture(set, i))
  HD/Sprites/WARP/..., HD/Sprites/WARPK/...
  Data/_sets.json: "WARP", "WARPK" inserted in sorted order (64 -> 66 sets)

No Swift is touched: the warp screen has no in-game entry point yet (the TelephoneCard
path needs the ItemSelectScreen UI, v4.107 on hold; the Megatron pad goes straight to
Boss 4 via A_Warp, v4.106), so the assets are exported + packed only.
"""
import sys, os, json, struct
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, psp
from PIL import Image
from scale2x import scale2x

# --- streaming .da extraction (header only + one entry; cf. tools/dosarc.py) ---
def dec(meta):
    s = ''; i = 0
    while i < len(meta) and meta[i] != 0:
        c = meta[i]
        if c == 0x06: s += '.'
        elif 0x19 <= c <= 0x19 + 25: s += chr(ord('A') + c - 0x19)
        elif 0x08 <= c <= 0x11: s += str(c - 0x08)
        else: s += '<%02x>' % c
        i += 1
    return s

def extract(pc, n, idx):
    with open(os.path.join(pc, f'Popple.da{n}'), 'rb') as f:
        f.seek(2); cnt, = struct.unpack('<I', f.read(4))
        assert idx < cnt, (n, idx, cnt)
        f.seek(6 + 21 * idx); rec = f.read(21)
        off, sz = struct.unpack_from('<II', rec, 0)
        name = dec(rec[8:21])
        f.seek(off); data = f.read(sz)
    assert len(data) == sz, (name, len(data), sz)
    return name, data

# --- NFS frame format (cf. tools/export_back.py nfs()) ---
def nfs(b):
    n1, n2 = struct.unpack_from('<II', b, 22); p = 30
    recs = []
    for i in range(n1):
        recs.append((b[p], struct.unpack_from('<H', b, p + 1)[0], b[p + 3], b[p + 4])); p += 5
    parts = [struct.unpack_from('<hhh', b, p + 6 * i) for i in range(n2)]
    assert p + 6 * n2 == len(b)
    return recs, parts

# --- standard PCX: 128-byte header, RLE scanlines, 0x0C + 768-byte 8-bit palette ---
def decode_pcx(b):
    assert b[0] == 10 and b[2] == 1 and b[3] == 8 and b[65] == 1, 'not 8bpp 1-plane PCX'
    xmin, ymin, xmax, ymax = struct.unpack_from('<HHHH', b, 4)
    w, h = xmax - xmin + 1, ymax - ymin + 1
    bpl, = struct.unpack_from('<H', b, 66)
    assert bpl >= w, (bpl, w)
    assert b[-769] == 0x0C, 'no trailing PCX palette'
    pal = np.frombuffer(b[-768:], np.uint8).reshape(256, 3)
    out = bytearray(); i = 128; end = len(b) - 769
    while len(out) < w * h and i < end:
        c = b[i]; i += 1
        if c >= 0xC0:
            out += bytes([b[i]]) * (c & 0x3F); i += 1
        else:
            out.append(c)
    assert len(out) == w * h, (len(out), w * h)
    idx = np.frombuffer(bytes(out), np.uint8).reshape(h, w)
    rgba = np.zeros((h, w, 4), np.uint8)
    rgba[..., :3] = pal[idx]; rgba[..., 3] = 255
    return Image.fromarray(rgba, 'RGBA'), pal

def sprite_rgba(idx, pal):
    if idx.size == 0: idx = -np.ones((1, 1), np.int16)   # empty sprite -> 1x1 transparent
    rgba = np.zeros(idx.shape + (4,), np.uint8)
    m = idx >= 0
    rgba[m, :3] = pal[idx[m]]; rgba[m, 3] = 255
    return Image.fromarray(rgba, 'RGBA')

def write_hd(im, path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    Image.fromarray(scale2x(np.array(im))).save(path, optimize=True)

def main():
    pc, out = sys.argv[1], sys.argv[2]
    name, pcx = extract(pc, 1, 73); assert name == 'WARPMAP1.PCX', name
    name, warp_nfs = extract(pc, 3, 110); assert name == 'WARP.NFS', name
    name, warpk_nfs = extract(pc, 3, 111); assert name == 'WARPK.NFS', name
    name, psp_b = extract(pc, 4, 114); assert name == 'WARPSPR.PSP', name

    bg, pal = decode_pcx(pcx)
    spr = psp.decode_psp(psp_b)
    assert len(spr) == 126, len(spr)

    os.makedirs(f'{out}/Stages', exist_ok=True)
    os.makedirs(f'{out}/Data', exist_ok=True)
    bg.save(f'{out}/Stages/WARPMAP1.png')
    write_hd(bg, f'{out}/HD/Stages/WARPMAP1.png')
    print(f'WARPMAP1.png {bg.size[0]}x{bg.size[1]} (+HD 2x)')

    for nfs_name, set_name in (('WARP', 'WARP'), ('WARPK', 'WARPK')):
        recs, parts = nfs(warp_nfs if nfs_name == 'WARP' else warpk_nfs)
        frames = []
        for a, st, e0, e1 in recs:
            p = []
            for si, x, y in parts[st:st + a]: p += [si, x, y]
            frames.append({'p': p, 'e': [e0, e1, 0, 0]})
        json.dump({'set': set_name, 'spriteCount': len(spr), 'frames': frames},
                  open(f'{out}/Data/{set_name}.json', 'w'), separators=(',', ':'))
        print(f'{set_name}.json {len(frames)} frames spriteCount={len(spr)}')
        for d in (f'{out}/Sprites/{set_name}', f'{out}/HD/Sprites/{set_name}'):
            os.makedirs(d, exist_ok=True)
        for i, idx in enumerate(spr):
            im = sprite_rgba(idx, pal)
            im.save(f'{out}/Sprites/{set_name}/{set_name}_{i:04d}.png')
            write_hd(im, f'{out}/HD/Sprites/{set_name}/{set_name}_{i:04d}.png')
        print(f'Sprites/{set_name}/ {len(spr)} png (+HD 2x)')

    spath = f'{out}/Data/_sets.json'
    sets = json.load(open(spath))['sets']
    for s in ('WARP', 'WARPK'):
        if s not in sets: sets.append(s)
    sets.sort()
    json.dump({'sets': sets}, open(spath, 'w'), separators=(',', ':'))
    print(f'_sets.json now {len(sets)} sets')

if __name__ == '__main__':
    main()
