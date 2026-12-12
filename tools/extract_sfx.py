#!/usr/bin/env python3
"""Extract the remaining SFX WAVs from Popple.da2 and convert to FLAC (v4.134).

  python3 tools/extract_sfx.py [--da2 PATH] [--out DIR]

da2 is a custom archive: u32 entry count at offset 2, then count * 21-byte
directory records (u32 offset, u32 size, 13-byte encoded name). Names use the
dosarc encoding (0x06='.', 0x19..0x32='A'..'Z', 0x08..0x11='0'..'9').
0x37 is decoded as '_' — inferred, not in dosarc.py: entry 62 is the only
PIANO?DO entry and the exe loads it into WavSlot 75, which Sfx.swift names
PIANO_DO (v4.129 confirmed every WavSlot store, so the id names the exact
da2 entry). Reads the directory header-only and seeks to each entry (no
whole-file load). Each entry is verified as RIFF/WAVE, then converted with
ffmpeg to FLAC (22050 Hz mono s16, matching the v4.129 extracts).
"""
import argparse, os, struct, subprocess, sys

TARGETS = [
    "BANANA", "BOSSDASH", "BOSSLAGH", "BUTTON", "DISKDOWN", "DRUMBOUN",
    "DRUMROLL", "ELECSAW", "ELEFENCE", "FALL1", "FALL2", "FLOOR", "GHOST",
    "GROWBOMB", "ITEMSCUP", "KEYBOARD", "KEYOLD", "KEYOPEN", "MINEBEEP",
    "MINEDROP", "MOTOR1", "MSBLOW", "MSSHOOT", "OPENMOUS", "PIANO_DO",
    "POPSHOOT", "PROP", "PWBEEP", "PWFAN1", "PWFAN2", "PWFAN3", "PWLGATH",
    "PWLSHOOT", "RAIN2", "RAIN3", "ROADANCE", "ROAHIT", "ROCKHIT",
    "SNOWMAN", "SNOWSTEP", "TELEEND", "TELEST", "THUNDER1", "THUNDER2",
    "TOUCHBOM", "WATERDRO", "WHIP",
    # v4.230: intro/title/ending WAVs (da2[52]/[53] LOGO, TITLE1/2,
    # SELECT1, B1BREAK da2[0], FIRE da2[104])
    "LOGO1", "LOGO2", "TITLE1", "TITLE2", "SELECT1", "B1BREAK", "FIRE",
]

def dec(meta):
    s = ''
    for c in meta:
        if c == 0:
            break
        if c == 0x06:
            s += '.'
        elif c == 0x37:
            s += '_'  # inferred (see module docstring)
        elif 0x19 <= c <= 0x19 + 25:
            s += chr(ord('A') + c - 0x19)
        elif 0x08 <= c <= 0x11:
            s += str(c - 0x08)
        else:
            s += '<%02x>' % c
    return s

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--da2', default='/home/hatch/workspace/epopple/pc/EPopple_221120/Popple.da2')
    ap.add_argument('--out', default='/tmp/v4134_flac')
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)
    want = set(TARGETS)
    found = {}
    with open(args.da2, 'rb') as f:
        f.seek(2)
        cnt, = struct.unpack('<I', f.read(4))
        for _ in range(cnt):
            rec = f.read(21)
            off, sz = struct.unpack_from('<II', rec, 0)
            name = dec(rec[8:21])
            base = name[:-4] if name.endswith('.WAV') else name
            if base in want:
                found[base] = (off, sz)
    missing = sorted(want - set(found))
    if missing:
        print('NOT FOUND in da2:', missing, file=sys.stderr)
        return 1
    total_wav = 0
    total_flac = 0
    for base in sorted(found):
        off, sz = found[base]
        with open(args.da2, 'rb') as f:
            f.seek(off)
            data = f.read(sz)
        assert data[:4] == b'RIFF' and data[8:12] == b'WAVE', base
        wav = os.path.join(args.out, base + '.wav')
        flac = os.path.join(args.out, base + '.flac')
        with open(wav, 'wb') as o:
            o.write(data)
        r = subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', wav,
                            '-c:a', 'flac', flac],
                           capture_output=True, text=True)
        assert r.returncode == 0, (base, r.stderr)
        os.remove(wav)
        total_wav += sz
        total_flac += os.path.getsize(flac)
        print(f'{base}: wav {sz} -> flac {os.path.getsize(flac)}')
    print(f'{len(found)} files, wav {total_wav} bytes -> flac {total_flac} bytes')
    return 0

if __name__ == '__main__':
    sys.exit(main())
