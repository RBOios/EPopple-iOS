# FLOOR*.DAT (stage height field)

Header: W, H (cells), 300 (u32 each). Then W*H cells of 7 bytes, each cell 8x8 px.
Sizes match exactly (FLOOR1 = 400x150 cells = MAP001 3200x1200).

`getZHeight(x,y)` (VA 0x16d10):
- x outside [0, W*8) -> 1; y outside [0, H*8) -> 0x270f
- u16 v at cell; v&0x8000 -> height = v&0x7fff (flat cell)
- else bit 0x4000: u16 at cell+2*B1[y%8][x%8], mask 0x3fff (B1 = 1 where x+y<7)
- else: u16 at cell+2*B2[y%8][x%8], mask 0x1fff (B2 = 1 where x>y)
  (B1/B2 are the diagonal split masks at ds 0x1410/0x1450 -> slopes.)

Values: 0 = empty, 1 = wall/blocked (also out of range), 300 = base ground,
other values = platform heights, 999/1999/3333/9999 = special markers (edges/hazards, meaning unverified).
Overlay check: docs/analysis/floor1_overlay.png. Tool: tools/floor.py; Swift: Floor.swift (FloorMap).

## Engine use of the height field (Enemy helpers)
- `Enemy::getHeight` (0x17e40): samples getZHeight at (x - r, y), (x, y), (x + r, y) with r = [+0x7b] and stores them as u16 in +0x68 / +0x6a / +0x6c.
- `Enemy::setCurHeight` (0x18040): z (+0x2d, and +0x31) = **median of the three samples**.
- `Enemy::canFall` (0x17f00): true when z-6 is above all three samples (nothing to stand on).
- `Enemy::canStandGround` (0x17f40): when z has reached/passed the ground (z ≤ sample), snaps z to the median and returns true (landing).
So these helpers are floor-height probes, not movement helpers: the actor's elevation z follows the floor, y (+0x4) is the depth coordinate. Check on MAP001: ground-enemy spawn points drawn at raw (x, y) lie on the platforms of the map picture, while (x, y−z) lands in the air, so the Arena's use of (x, y) as the screen position is right.
