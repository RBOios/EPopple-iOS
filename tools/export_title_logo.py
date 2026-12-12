#!/usr/bin/env python3
"""Export the big 3D title logo (v4.219) from TITLE.PSP + TITLE.NFS.

The logo is NOT in the TT PCX: it is assembled from TITLE.PSP letter
sprites by TITLE.NFS frames -- frame 14 = blue "Electronic" letters
0..14, frame 15 = red "Popple" letters 30..35 (offsets are the NFS
(sprite, dx, dy) triples, same layout as the CPULV frame data).
Palette TITLE.PAL (da1[27]). Output: Resources/Title/title_logo.png
(transparent, logo-local coordinates; the anchor is (0,0) in NFS space).
"""
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, '/home/hatch/workspace/epopple/title_flow_samples')
import numpy as np
from PIL import Image
from export_warp import extract, nfs, sprite_rgba
from psp_decode import decode_psp3

def pal6(b):
    p = np.frombuffer(b, np.uint8).reshape(256, 3).astype(int)
    return (p * 4).astype(np.uint8)

def main():
    pc, out = sys.argv[1], sys.argv[2]
    _, paldata = extract(pc, 1, 27)
    pal = pal6(paldata)
    _, psp_b = extract(pc, 4, 109)
    sprites = decode_psp3(psp_b)
    _, nfs_b = extract(pc, 3, 107)
    recs, parts = nfs(nfs_b)
    # Frame 14 (Electronic) and frame 15 (Popple) are separate title
    # objects in playTitle, placed at different screen anchors. The
    # (120, +45) shift for frame 15 is measured from the DOS title
    # screenshot: "Popple" sits below-right of "Electronic", overlapping
    # it diagonally (Electronic x ~140..510, Popple x ~260..480 in
    # 640x480), not at the shared NFS anchor.
    chosen = []
    for fi, (ox, oy) in ((14, (0, 0)), (15, (120, 45))):
        cnt, start, _, _ = recs[fi]
        for s, dx, dy in parts[start:start + cnt]:
            chosen.append((s, dx + ox, dy + oy))
    imgs = []
    for spr, dx, dy in chosen:
        imgs.append((sprite_rgba(sprites[spr], pal), dx, dy))
    minx = min(dx for _, dx, _ in imgs)
    miny = min(dy for _, _, dy in imgs)
    maxx = max(dx + im.width for im, dx, _ in imgs)
    maxy = max(dy + im.height for im, _, dy in imgs)
    canvas = Image.new('RGBA', (maxx - minx, maxy - miny), (0, 0, 0, 0))
    for im, dx, dy in imgs:
        canvas.alpha_composite(im, (dx - minx, dy - miny))
    os.makedirs(os.path.dirname(out), exist_ok=True)
    canvas.save(out, optimize=True)
    print(f'{out}: {canvas.size} from {len(chosen)} letter sprites, '
          f'NFS anchor at ({-minx},{-miny}) in image coords')

if __name__ == '__main__':
    main()
