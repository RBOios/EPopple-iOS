# Boss 3 stage (MAPBOSS3 / FLOORBS3)
A 218×38-cell (1744×304 px) side corridor that rises to the right. Spawns: 9 Roach (x 279..1184) and 10 TalkBox (y=1000, off-map, dialog triggers — not ported).
`Boss3` (0xABCD0, 1120 B) is not a fight AI; it drives three linked parts ([+0x14],[+0x18],[+0x1c]) while `Control1Boss3` (0xA6680) only spawns effects, `Control2Boss3` (0xA69F0, 2.1 KB) and `ControlEndBoss3` (0xA72C0, 2.5 KB) handle the event/ending sequence. Not decoded yet.
Arena v4.26: playable as a plain Roach corridor ("Boss 3 (Roach run)"), start at (45, 260); no boss fight / ending yet.

## Decoded structure (v4.27)
Boss 3 is not a single enemy: it is a "server room" with three **Coolers** at the right end of the corridor plus laser hazards.
- `Boss3` ctor (0xABBA0, iii) creates `LaserPortServer(1)`, `RedAlert`, and three `Cooler(x, y-8, index, ...)` at (1652,189), (1692,235), (1678,214) with index 1/2/3. Cooler ctor: frame 0x47 (71), HP in +0x30, `+0x4d`=50, state +0x1d (0 idle, 1 active, 3 hurt, 4 dead). `setAttacked` subtracts the hit damage from +0x30; HP <= 0 → state 4 (and later +0x5b = 1 "destroyed").
- `scanBlow`: each Cooler blows players leftward: x speed -= 0x200 (2 px/tick) within 100 px, 0x100 within 200 px, 0x80 within 350 px (players on the ground only).
- `Boss3::process` (0xABCD0): +0x2f = event started, +0x2c/2d/2e = cooler 1/2/3 destroyed. When all three are destroyed it spawns `ControlEndBoss3` (ending: fade, EffectQuake, EffectPang, music stop). +0x20 is a 0..600 timer driving `LaserPortServer::SetStyle` (style 6 at t=200) — periodic laser pattern; +0x28 = 0x564 (1380) is the player x where the trigger fires.
- `Control2Boss3` (0xA69F0) = TalkBox dialogues + music; `Control1Boss3` only spawns effects. `RedAlert` = alarm flash.
- Stage objects from `initBoss3Stage`: BigRock (type 0x1b) ×3 at x 224/568/864, LaserPortClient ×(not decoded, 3 KB process), Backobj layers.
Not ported: Cooler art/set (which sprite set holds frame 71 is unverified), HP values are now resolved (ctor stack args: first pushed = HP -> 240, 240, 125), LaserPort lasers (damage/pattern in LaserPortClient::process 0xA9950), TalkBox dialogs, ending.

## Arena implementation (v4.28)
MAPBOSS3 spawns three hidden "Cooler" targets on the painted fans at (1652,181), (1692,227), (1678,206) with HP 240/240/125 (the player attacks them like any enemy). While a Cooler lives, the player is pushed left (2/1/0.5 px per tick within 100/200/350 px). All three destroyed -> STAGE CLEAR (240 ticks) -> reset. Laser hazards, dialogues and the ending are not implemented; Cooler hit boxes use the default enemy body box.

## Lasers (partial, v4.29)
- `Laser` (ctor 0xA8F40 (x, y, z-offset, style, flag); process 0xA9000, 1.3 KB; scanAttack 0xA95A0): a bolt with velocity (+0x21, +0x25) in 24.8 fixed point; style 0 = (-1152, 1280) (left, facing 1), style 1 = (0, 1280) (straight), style 2 = (+1152, 1280) (right). scanAttack hits a grounded player whose box overlaps |dx| < 6 + halfW, |dy| < 12 + halfH and |z| < +0x3a: **10 damage** (type from the bolt's facing).
- `LaserPortClient` (0xA9950, 3.1 KB) are emitters; they are "caught" by the player (`IsPlayerCatched`: player box within -0x3a..+0x50 of the port x and above y+0xF, a 1/2 result for which player; second player only when `random(5) < 3`) and drive states 0..3/0xD; `LaserPortServer::process` (0xAA840) triggers them via `ForceLaserPorts/AimedLaserPorts/FreeLaserPorts`, style set by `Boss3` at timer 200 (of 600).
- `EnergyGain` (0xA8E70) = pickup effect created by the clients.
The emitter pattern (positions, timing, aiming) is not decoded, so lasers are NOT in Arena yet.
