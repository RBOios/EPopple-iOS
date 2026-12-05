#!/usr/bin/env python3
"""Bundle EPopple_project/ios/Resources into two single-file archives.

  python3 tools/make_pack.py EPopple_project/ios/Resources [--out DIR] [--verify]

  game.pack = everything except HD/      hd.pack = HD/ only
Format (little endian): "EPPK", u32 count, count * (u16 pathLen, path utf8, u32 offset, u32 size), then the blobs.
Paths are relative to Resources (e.g. "Sprites/CPULV1X/CPULV1X_0062.png"). The app reads packs first, loose files second.
"""
import os, struct, sys

def collect(root, hd):
    out = []
    for d, _, fs in os.walk(root):
        for f in fs:
            p = os.path.join(d, f)
            rel = os.path.relpath(p, root).replace(os.sep, '/')
            if rel.endswith('.pack') or f == '.DS_Store':
                continue
            if rel.startswith('HD/') == hd:
                out.append(rel)
    return sorted(out)

def build(root, rels, path):
    names = [r.encode() for r in rels]
    head = 8 + sum(2 + len(n) + 8 for n in names)
    off, ents = head, []
    for r in rels:
        sz = os.path.getsize(os.path.join(root, r)); ents.append((off, sz)); off += sz
    assert off < 2**32, 'pack too large for u32 offsets'
    with open(path, 'wb') as o:
        o.write(b'EPPK' + struct.pack('<I', len(rels)))
        for n, (a, s) in zip(names, ents):
            o.write(struct.pack('<H', len(n)) + n + struct.pack('<II', a, s))
        for r in rels:
            with open(os.path.join(root, r), 'rb') as f: o.write(f.read())

def verify(root, path):
    b = open(path, 'rb').read(); assert b[:4] == b'EPPK'
    n = struct.unpack_from('<I', b, 4)[0]; p = 8
    for _ in range(n):
        l = struct.unpack_from('<H', b, p)[0]; p += 2
        name = b[p:p+l].decode(); p += l
        a, s = struct.unpack_from('<II', b, p); p += 8
        assert b[a:a+s] == open(os.path.join(root, name), 'rb').read(), name
    return n

if __name__ == '__main__':
    root = sys.argv[1]; out = root
    if '--out' in sys.argv: out = sys.argv[sys.argv.index('--out') + 1]
    os.makedirs(out, exist_ok=True)
    for name, hd in (('game.pack', False), ('hd.pack', True)):
        rels = collect(root, hd); path = os.path.join(out, name)
        build(root, rels, path)
        msg = f'{name}: {len(rels)} files, {os.path.getsize(path)/1e6:.1f} MB'
        if '--verify' in sys.argv: msg += f', verified {verify(root, path)}'
        print(msg)
