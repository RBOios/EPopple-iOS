#!/usr/bin/env python3
"""Export the DOS FLI movies as H.264 mp4 (v4.267).

  python3 tools/export_movie.py <pc dir> <out Resources dir>

  pc dir: folder with Byte.pop / Scene.pop / Popple.da6 (DOS original; read-only)
  out:    Resources tree (e.g. EPopple_project/ios/Resources)

Why not ffmpeg's flic decoder: it skips the FLI_COPY chunks in Scene.pop /
Popple.da6 ("source data (63998 bytes) has incorrect size" -- the chunk is
2 bytes short of 320*200) and desyncs the palette, so whole sections decode
with wrong colours (verified against the v4.131 sample PNGs: Scene frame 486
mean abs diff 99). This script decodes the FLI itself (chunk types 4/11
palette, 13 black, 15 BRUN, 12 LC delta, 16 copy -- the only types present)
and pipes raw RGB frames to ffmpeg for the H.264 encode.

Palette: FLI-internal only. The exe swaps in external SCENE1~6.PAL at intro
frames 159/247/397/486/677 (ending: 210), but the FLI carries its own
palette chunks at 160/248/398/486/677 (ending: 209) and frames 159/247 are
black cut frames, so the internal palette already gives the intended colours
at every visible frame (the v4.131 samples were decoded the same way).

Timing: FLI header speed is in 1/70 s units -- Byte.pop speed 4 = 17.5 fps
(90 frames, ~5.1 s), Scene.pop / Popple.da6 speed 5 = 14 fps (855 frames
~61 s, 519 frames ~37 s). The extra walked frame (91/856/520) is the FLI
ring frame (== first frame, for looping) and is dropped.

Encode: nearest-neighbour x2 to 640x400,
H.264 High profile, yuv420p, CRF 20 (x3/CRF 18 measured 51 MB for the
scene -- over GitHubs 25 MB web-upload limit; x2/CRF 20 is ~15 MB), no audio track (LOGO1/LOGO2 WAVs, CD
track 2/17 and the ending FIRE loop are played by the app), faststart.
Output: Title/intro_logo.mp4, Title/intro_scene.mp4, Title/ending.mp4
(loose files under Resources/Title/, like the other title art).
"""
import os, struct, subprocess, sys

JOBS = [  # (source, output, fps)
    ("Byte.pop", "Title/intro_logo.mp4", "35/2"),
    ("Scene.pop", "Title/intro_scene.mp4", "14"),
    ("Popple.da6", "Title/ending.mp4", "14"),
]


def index_frames(d):
    _, _, frames, w, h, _, _, _ = struct.unpack_from("<IHHHHHHI", d, 0)
    off, idx = 128, []
    while off + 16 <= len(d):
        fsz, fmagic = struct.unpack_from("<IH", d, off)
        if fsz <= 0 or off + fsz > len(d) or fmagic != 0xF1FA:
            break
        idx.append(off)
        off += fsz
    return frames, w, h, idx


def decode(d, frames, w, h, idx):
    """Yield RGB24 bytes per frame (header frame count; ring frame dropped)."""
    buf = bytearray(w * h)
    pal = bytearray(256 * 3)
    for fi in range(frames):
        off = idx[fi]
        fsz, _ = struct.unpack_from("<IH", d, off)
        nch, = struct.unpack_from("<H", d, off + 6)
        p = off + 16
        for _ in range(nch):
            if p + 6 > off + fsz:
                break
            csz, ctyp = struct.unpack_from("<IH", d, p)
            if csz <= 0 or p + csz > off + fsz:
                break
            data = d[p + 6:p + csz]
            if ctyp in (4, 11):  # palette (4 = 8-bit, 11 = 6-bit VGA)
                npk, = struct.unpack_from("<H", data, 0)
                q, ix = 2, 0
                for _ in range(npk):
                    skip, cnt = data[q], data[q + 1]
                    q += 2
                    if cnt == 0:
                        cnt = 256
                    ix += skip
                    for _ in range(cnt):
                        r, g, b = data[q], data[q + 1], data[q + 2]
                        q += 3
                        if ctyp == 11:
                            r, g, b = (r * 255) // 63, (g * 255) // 63, (b * 255) // 63
                        pal[ix * 3:ix * 3 + 3] = bytes((r, g, b))
                        ix += 1
            elif ctyp == 13:  # black frame
                buf = bytearray(w * h)
            elif ctyp == 16:  # copy (may be 2 bytes short in these files)
                n = min(len(data), w * h)
                buf[0:n] = data[:n]
            elif ctyp == 15:  # BRUN (first frame)
                q = 0
                for y in range(h):
                    if q >= len(data):
                        break
                    npack = data[q]
                    q += 1
                    x = 0
                    while npack > 0 and q < len(data):
                        cnt = data[q]
                        q += 1
                        if cnt > 127:
                            cnt = 256 - cnt
                            v = data[q]
                            q += 1
                            n2 = min(cnt, w - x)
                            if n2 > 0:
                                buf[y * w + x:y * w + x + n2] = bytes([v]) * n2
                            x += cnt
                        else:
                            n2 = min(cnt, w - x)
                            if n2 > 0:
                                buf[y * w + x:y * w + x + n2] = data[q:q + n2]
                            q += cnt
                            x += cnt
                        npack -= 1
            elif ctyp == 12:  # LC delta
                firstline, nlines = struct.unpack_from("<HH", data, 0)
                q, y = 4, firstline
                for _ in range(nlines):
                    if q >= len(data):
                        break
                    npack = data[q]
                    q += 1
                    x = 0
                    while npack > 0 and q < len(data):
                        x += data[q]
                        q += 1
                        cnt = struct.unpack_from("<b", data, q)[0]
                        q += 1
                        if cnt < 0:
                            cnt = -cnt
                            v = data[q]
                            q += 1
                            n2 = min(cnt, w - x)
                            if n2 > 0:
                                buf[y * w + x:y * w + x + n2] = bytes([v]) * n2
                            x += cnt
                        else:
                            n2 = min(cnt, w - x)
                            if n2 > 0:
                                buf[y * w + x:y * w + x + n2] = data[q:q + n2]
                            q += cnt
                            x += cnt
                        npack -= 1
                    y += 1
            p += csz
        # indexed -> RGB via palette lookup table
        lut = [bytes(pal[i * 3:i * 3 + 3]) for i in range(256)]
        yield b"".join(lut[v] for v in buf)


def main(pc, out):
    for src, rel, fps in JOBS:
        d = open(os.path.join(pc, src), "rb").read()
        frames, w, h, idx = index_frames(d)
        dst = os.path.join(out, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        cmd = ["ffmpeg", "-v", "error", "-y",
               "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{w}x{h}",
               "-r", fps, "-i", "-",
               "-vf", "scale=640:400:flags=neighbor",
               "-c:v", "libx264", "-profile:v", "high", "-level", "4.0",
               "-pix_fmt", "yuv420p", "-crf", "20", "-preset", "slow",
               "-g", "70", "-an", "-movflags", "+faststart", dst]
        proc = subprocess.Popen(cmd, stdin=subprocess.PIPE)
        n = 0
        for rgb in decode(d, frames, w, h, idx):
            proc.stdin.write(rgb)
            n += 1
        proc.stdin.close()
        assert proc.wait() == 0, (src, "ffmpeg failed")
        print(f"{rel}: {n} frames @ {fps} fps, {os.path.getsize(dst)} bytes")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
