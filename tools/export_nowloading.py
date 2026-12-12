#!/usr/bin/env python3
"""Export the DOS NOW LOADING screens (v4.222).

  python3 tools/export_nowloading.py <pc dir> <out Resources dir>

Exe evidence (file = symbols.json addr + 0x36600): showNowLoading
(file 0x627A0) picks (time % 4), loads palette 6..9 and shows
da1[44..47] = NOW1/NOW2/NOW3/NOW5.PCX (320x200) via
showLoadingScreenPCX (file 0x3A030). Every stage loader
(loadStage0..7, boss stages, special event) calls it first, so the
screen is up for the whole stage load. The PCX embedded palette is
used here (decode_pcx), matching the exported title art.
Output: Title/nowloading/now1.png, now2.png, now3.png, now5.png
(loose files; Library.data falls back to them, no pack rebuild).
"""
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from export_warp import extract, decode_pcx

def main():
    pc, out = sys.argv[1], sys.argv[2]
    os.makedirs(f'{out}/Title/nowloading', exist_ok=True)
    for idx in (44, 45, 46, 47):
        name, pcx = extract(pc, 1, idx)
        assert name in ('NOW1.PCX', 'NOW2.PCX', 'NOW3.PCX', 'NOW5.PCX'), name
        im, _ = decode_pcx(pcx)
        p = f'{out}/Title/nowloading/{name[:-4].lower()}.png'
        im.save(p, optimize=True)
        print(f'{p} {im.size[0]}x{im.size[1]} (da1[{idx}] {name})')

if __name__ == '__main__':
    main()
