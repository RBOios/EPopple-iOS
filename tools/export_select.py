#!/usr/bin/env python3
"""Export the DOS character-select screen (v4.237) as two composed 640x480 PNGs.

  python3 tools/export_select.py <pc dir> <out Resources dir>

Sources (loadSelectScreen, exe file 0x6CD00):
  SEL.PAL    da1[18]   palette (index 0 = black; the PCX's own palette has
                       index 0 = red, which is why SELPIC alone looks red)
  SELPIC.PCX da1[58]   640x480 backdrop: both 3D renders in circles,
                       "SELECT CHARACTER", stat blocks baked in
                       (MIN/CPU: SPEED 3 POWER 2 STAMINA 5;
                        MAX/FAN: SPEED 2 POWER 3 STAMINA 4)
  SELECT.PSP da4[107]  6 sprites: 0/1 pink/blue side burst, 2/3 pink/blue
                       bottom burst arc, 4/5 "I Player"/"II Player" labels

processSelectScreen1 (exe file 0xDB8C0) builds two palettes from SEL.PAL:
palA = grayscale ((50G+39R+11B)/110, first 120 entries /180 = darker),
palB = colour. Selecting CPU fades indices 0..119 to palA and 120..255 to
palB; selecting FAN does the opposite. The FAN half of SELPIC (render,
circle, stat dots) uses indices <120 and the CPU half >=120, so the
unselected character greys out by palette alone. The burst/label sprites
use indices 240..247, so they stay pink when CPU is selected and grey
out when FAN is selected (DOS behaviour, kept as-is).

Sprite placement (processSelectScreen1 putSprite calls, file 0xDB9E1..):
  CPU selected: label 4 at (73,84), arc 2 at (86,239), burst 0 at (252,74)
  FAN selected: label 4 at (359,231), arc 2 at (372,386), burst 0 at (538,221)

Output: Title/select/select_cpu.png, Title/select/select_fan.png
(loose files; TitleArt.view loads them, no pack rebuild).
"""
import sys, os, struct
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
from PIL import Image
from export_warp import extract
import psp


def pcx_indices(b):
    assert b[0] == 10 and b[2] == 1 and b[3] == 8 and b[65] == 1
    xmin, ymin, xmax, ymax = struct.unpack_from('<HHHH', b, 4)
    w, h = xmax - xmin + 1, ymax - ymin + 1
    out = bytearray(); i = 128; end = len(b) - 769
    while len(out) < w * h and i < end:
        c = b[i]; i += 1
        if c >= 0xC0:
            out += bytes([b[i]]) * (c & 0x3F); i += 1
        else:
            out.append(c)
    assert len(out) == w * h
    return np.frombuffer(bytes(out), np.uint8).reshape(h, w)


def main():
    pc, out = sys.argv[1], sys.argv[2]
    name, sel = extract(pc, 1, 18); assert name == 'SEL.PAL', name
    name, pcx = extract(pc, 1, 58); assert name == 'SELPIC.PCX', name
    name, psp_b = extract(pc, 4, 107); assert name == 'SELECT.PSP', name

    idx = pcx_indices(pcx)
    assert idx.shape == (480, 640), idx.shape
    pal = np.frombuffer(sel, np.uint8).reshape(256, 3).astype(int)  # 6-bit

    def gray(div):
        g = (50 * pal[:, 1] + 39 * pal[:, 0] + 11 * pal[:, 2]) // div
        return np.stack([g, g, g], 1)

    pal_a = gray(110); pal_a[:120] = gray(180)[:120]   # grayscale (exe palA)
    pal_b = pal.copy()                                  # colour (exe palB)
    spr = psp.decode_psp(psp_b)
    assert len(spr) == 6

    jobs = [
        ('select_cpu', True,  [(4, 73, 84), (2, 86, 239), (0, 252, 74)]),
        ('select_fan', False, [(4, 359, 231), (2, 372, 386), (0, 538, 221)]),
    ]
    os.makedirs(f'{out}/Title/select', exist_ok=True)
    for stem, cpu, places in jobs:
        p = np.zeros_like(pal)
        if cpu:
            p[:120], p[120:] = pal_a[:120], pal_b[120:]
        else:
            p[:120], p[120:] = pal_b[:120], pal_a[120:]
        rgb = ((p << 2) | (p >> 4)).astype(np.uint8)
        rgba = np.zeros((480, 640, 4), np.uint8)
        rgba[..., :3] = rgb[idx]; rgba[..., 3] = 255
        im = Image.fromarray(rgba, 'RGBA')
        for si, x, y in places:
            s = spr[si]
            srgba = np.zeros(s.shape + (4,), np.uint8)
            m = s >= 0
            srgba[m, :3] = rgb[s[m]]; srgba[m, 3] = 255
            im.alpha_composite(Image.fromarray(srgba, 'RGBA'), (x, y))
        im.save(f'{out}/Title/select/{stem}.png', optimize=True)
        print(f'select/{stem}.png 640x480')


if __name__ == '__main__':
    main()
