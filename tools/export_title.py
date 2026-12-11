#!/usr/bin/env python3
"""Export title / intro / ending screen assets (v4.131) from the DOS archives + the
FLI sample frames decoded during the v4.131 analysis into a loose Resources tree.

  python3 tools/export_title.py <pc dir> <out Resources dir> [<samples dir>]

  pc dir:      folder with Popple.da1/da4 (DOS original; read-only)
  out dir:     Resources tree (e.g. EPopple_project/ios/Resources)
  samples dir: ~/workspace/epopple/title_flow_samples (FLI PNG samples; default)

Sources (indices verified against the archive headers; see TITLE_FLOW_ANALYSIS.md):
  POP?TB.PCX  da1[54]   title background, lower (?) half (placement unconfirmed, #15)
  POP?TT.PCX  da1[55]   title background, the image playTitle reveals (Titlexy.dat)
  ENF1~4.PCX  da1[74-77] ending stills (640x480, ~250KB each)
  ED1~8.PCX   da1[79-86] ending stills (640x480, ~20KB each)
  SELECT.PSP  da4[107]  character-select sprites, palette SEL.PAL da1[18]:
                0 = 1P portrait (pink), 1 = 2P portrait (blue),
                4 = "I Player", 5 = "II Player"
  Scene.pop / Byte.pop / Popple.da6 sample PNGs from the analysis (fli_export.py,
  FLI-internal palette -- the exe swaps in SCENE*/END* external PALs at frames
  159/247/397/486/677 (intro) and 210 (ending); whether they match is unconfirmed
  #11, so the samples are used as decoded).

ENF5 (da1[78]) is deliberately NOT exported: the exe never writes 1 to DS:0x7bb3
on a fresh boot->ending path, so the original never shows it (analysis SS2.7).

PSP decoding uses decode_psp3 (the 0xFF "fill rest of row" rule from the analysis):
the shipped tools/psp.py fails on these sprites. SELECT.PSP decodes cleanly with it.

Layout (loose files under Resources/Title/ -- no pack rebuild; Library.data()
falls back to loose files and project.yml bundles the GameData folder as resources):
  Title/title_tb.png, Title/title_tt.png
  Title/intro_logo/byte_*.png      (10, Byte.pop logo FLI samples)
  Title/intro_scene/scene_*.png    (36, Scene.pop intro FLI samples)
  Title/ending_fli/da6_*.png       (20, Popple.da6 ending FLI samples)
  Title/ending_stills/still_ENF1..4.png, still_ED1..8.png  (12)
  Title/select/portrait_cpu.png, portrait_fan.png, label_1p.png, label_2p.png
  Title/credit/credit1..3.png      (v4.152, CREDIT1~3.PCX da1[29-31], Korean)
  Title/readme/m1..m9.png          (v4.152, M1~8.PCX da1[36-43] + M9.PCX da1[99])
  Title/option_k.png               (v4.152, OPTIONK.PCX da1[53], Korean)

v4.152 sources (exe file offsets = symbols.json addr + 0x36600): creditScreen
(file 0x64840) loads da1[29/30/31] when Language (DS:0x6ba4) == 0, else
ECRED1~3 da1[109-111]; showReadMe (file 0x63B00) loads M1~M8 da1[36-43] +
M9 da1[99] for Korean (EM1~8 da1[91-98] + M9 for English, JM1~9 da1[100-108]
for Japanese); optionScreen (file 0x64BD0) loads OPTIONK da1[53] for Korean,
OPTION da1[51] otherwise. Only the Korean pages are exported (port default).

No Swift is touched by this script.
"""
import sys, os, shutil, struct
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
from PIL import Image
from export_warp import extract, decode_pcx
sys.path.insert(0, '/home/hatch/workspace/epopple/title_flow_samples')
from psp_decode import decode_psp3

def pal6(b):
    p = np.frombuffer(b, np.uint8).reshape(256, 3).astype(int)
    return ((p << 2) | (p >> 4)).astype(np.uint8)

def sprite_rgba(idx, pal):
    if idx.size == 0:
        idx = -np.ones((1, 1), np.int16)
    rgba = np.zeros(idx.shape + (4,), np.uint8)
    m = idx >= 0
    rgba[m, :3] = pal[idx[m]]; rgba[m, 3] = 255
    return Image.fromarray(rgba, 'RGBA')

def export_extras(pc, out):
    """v4.152: CREDIT / README / OPTION pages (Korean, Language == 0)."""
    jobs = [(29, 'credit/credit1'), (30, 'credit/credit2'), (31, 'credit/credit3'),
            (53, 'option_k')]
    jobs += [(35 + i, f'readme/m{i}') for i in range(1, 9)]  # M1~M8 = da1[36-43]
    jobs += [(99, 'readme/m9')]                               # M9 = da1[99]
    for idx, name in jobs:
        aname, pcx = extract(pc, 1, idx)
        assert aname.endswith('.PCX'), aname
        im, _ = decode_pcx(pcx)
        p = f'{out}/Title/{name}.png'
        os.makedirs(os.path.dirname(p), exist_ok=True)
        im.save(p, optimize=True)
        print(f'{name}.png {im.size[0]}x{im.size[1]} (da1[{idx}] {aname})')

def main():
    pc, out = sys.argv[1], sys.argv[2]
    samples = sys.argv[3] if len(sys.argv) > 3 else '/home/hatch/workspace/epopple/title_flow_samples'

    # --- title background PCX (da1[54/55]) ---
    for idx, name in ((54, 'title_tb'), (55, 'title_tt')):
        aname, pcx = extract(pc, 1, idx)
        assert aname.endswith('.PCX'), aname
        im, _ = decode_pcx(pcx)
        p = f'{out}/Title/{name}.png'
        os.makedirs(os.path.dirname(p), exist_ok=True)
        im.save(p, optimize=True)
        print(f'{name}.png {im.size[0]}x{im.size[1]} (da1[{idx}] {aname})')

    # --- ending stills (da1[74-77] ENF1-4, da1[79-86] ED1-8) ---
    os.makedirs(f'{out}/Title/ending_stills', exist_ok=True)
    for idx in list(range(74, 78)) + list(range(79, 87)):
        aname, pcx = extract(pc, 1, idx)
        assert aname.endswith('.PCX'), aname
        im, _ = decode_pcx(pcx)
        stem = aname[:-4]
        im.save(f'{out}/Title/ending_stills/still_{stem}.png', optimize=True)
        print(f'still_{stem}.png {im.size[0]}x{im.size[1]} (da1[{idx}])')

    # --- SELECT.PSP portraits + labels (da4[107], SEL.PAL da1[18]) ---
    _, sel_pal = extract(pc, 1, 18)
    _, psp_b = extract(pc, 4, 107)
    spr = decode_psp3(psp_b)
    assert len(spr) == 6, len(spr)
    pal = pal6(sel_pal)
    os.makedirs(f'{out}/Title/select', exist_ok=True)
    for i, name in ((0, 'portrait_cpu'), (1, 'portrait_fan'), (4, 'label_1p'), (5, 'label_2p')):
        sprite_rgba(spr[i], pal).save(f'{out}/Title/select/{name}.png', optimize=True)
        print(f'select/{name}.png {spr[i].shape[1]}x{spr[i].shape[0]} (SELECT.PSP sprite {i})')

    export_extras(pc, out)

    # --- FLI sample frames (already decoded by the analysis) ---
    for sub, dest in (('byte', 'intro_logo'), ('scene', 'intro_scene'), ('da6', 'ending_fli')):
        src = os.path.join(samples, sub)
        dst = f'{out}/Title/{dest}'
        os.makedirs(dst, exist_ok=True)
        n = 0
        for f in sorted(os.listdir(src)):
            if f.endswith('.png'):
                shutil.copy(os.path.join(src, f), os.path.join(dst, f)); n += 1
        print(f'Title/{dest}/ {n} png from {sub}/')

if __name__ == '__main__':
    main()
