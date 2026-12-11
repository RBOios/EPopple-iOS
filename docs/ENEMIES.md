# Enemy behaviour read from the exe

## Speeds (chase state)
vx = ±(+0x60)·4/256, vy = ±(+0x64)·2/256 px/tick (+0x60/+0x64 from ctor args or immediates). See ARENA.md v4.9.

## Monitor (process$:Monitor @0xDFB90, compare-chain dispatch on +0x42)
Dispatch targets: 1→0xDFC37, 3→0xDFD4C, 4→0xE02B0, 6→0xE0420, 7→0xE0394, 8→0xE04D0, 9→0xE05FC, 0x1E→0xE0009, 0x1F→0xDFDDB, 0x21→0xE03CF, 0x32→0xE0C95 (0x34 = death), others 0x33–0x4B tail branches.
**State 9 = attack** (frame 403 + t, +0x35 = 0x11, t = +0x43, ends after t > 89 → state 2):
- x velocity per tick = (signed byte at table(ds 0x7980)[frame*7+5]) << 8, sign flipped when facing left (a lunge); each step tests the floor via 0x17d40/0x18090/0x18120 and zeroes the velocity when blocked.
- hit scan A while 19 < t < 33: **8 damage**, hit type 0x0d, box from the frame's hit data (table ds 0x79c8);
- hit scan B while 55 < t < 59: **12 damage**.
Both call the target's setAttacked (vtable +0x0c) with edx = damage and set target[+0x57] = 1.
Other states (2 = chase/idle, 3/4/6/7/8 = turns/short moves, 0x1E/0x1F/0x21 = variants, 0x32 = hurt/guard) not decoded. The Arena implements only the attack (stationary, no lunge) after a guessed trigger distance (reach+70) and a 60-tick rest.
Piano (process$:Piano @0xDC770, 2649 lines): state machine read (v4.129, see below).

## Piano (process$:Piano @0xDC770, compare-chain dispatch; scanAttack$:Piano @0xDF0B0 called as scanAttack(dmg=edx, type=ebx, flag=ecx))
Attack states (frame = base + t, t = +0x43; +0x85 = "already hit" flag, so a swing lands once):
| state | handler | frame base | ends | hit window (frame) | damage |
|---|---|---|---|---|---|
| 0x14 | 0xDD32C | 0x196 (406) | t > 26 → 0x1E (return 0x14) | 0x19A < f < 0x1A6 | 8 (types 0x0D, and 0x0B for an airborne target) |
| 0x15 | 0xDD48A | 0x1B3 (435) | t > 51 → 0x1E | 0x1B8 < f < 0x1C0 and 0x1C7 < f < 0x1D3 | 12 |
| 0x16 | 0xDD5BF | 0x1E9 (489) | t > 109 | 0x20B < f < 0x249 | 12 |
State 0x15 also moves with a per-frame x velocity from the frame table (ds 0x7984 +5, <<8). The second scan type (0x0B) is used when the target is airborne ([target+0x40] == 1). Trigger (v4.129, read from `Piano.process`): no random choice, no rest — the attack gate runs only when the object counter +0x10 (age, ticks since spawn) % 35 == 0, requires |dy| <= 4, and the distance band picks the attack: |dx| < 50 -> 0x14, 50 <= |dx| < 60 with age % 70 == 0 -> 0x16, 60 <= |dx| < 110 -> 0x15. States: 1 idle (frame 272+bt%48; age%500==100 -> 0x10, age%300==200 -> 0x1E), 0x10 show (frame 25+bt%246, bt > 244 -> 1; footstep sounds `playSoundStereo` at frames 126/186/203 -> id 74 PIANO2, 143/154/167 -> id 73 PIANO1), 0x1E chase (frame age%24, x1 speed s60/256, s64/256; |dx| > 200 -> 0x1F, age%700==0 -> 1), 0x1F fast return (frame 321+age%22, x3 x-speed; |dx| < 60 -> 0x1E). All attacks end in 0x1E. States 4 (jump) and 0x0D (fall) not read (port has no enemy terrain height). Ctor: HP 130, gems 5, box hw 12 / height 28 / depth 3.
Arena (v4.129): `stepPiano` implements the states above (bs is the exe state); the old v4.12 random trigger (`Int.random(in: 1...3)`, 60-tick cooldown) is deleted. Per-instance speeds in `_spawns.json` MAP007: (60,40),(80,30),(140,90),(80,60),(100,50),(120,40),(70,80),(90,60),(95,90) in file order. Arena (v4.145): the three event-group Pianos (ControlPianoKeyboard wave: (874,916), (1182,916), (1010,960)) now get their exe speeds (60,40)/(80,30)/(70,30) from `Data/_event_groups.json` (`EventGroupJSON.Spawn.sp`, carried through pending spawns); before this they ran at the (64,40) fallback because `speeds(p.cls, nil)` dropped the per-instance values. The first two duplicate the stage-load Pianos at the same spots; the third is wave-only.

## Attack lunge velocity (read from data)
The per-frame table the attack states read (ds 0x7980 for Monitor, 0x7984 for Piano, 0x799c/0x79c8 for Motor) is the set's own MFM frame-record array: 7 bytes per frame = [part count][u16 first part][4 extra bytes]. Byte +5 (JSON `e[2]`, signed) is the x velocity in px per tick (the exe shifts it <<8 into the 24.8 fixed-point velocity) and is mirrored when facing left; byte +6 (`e[3]`) is a z delta used by jump states.
Examples: MONITORX frames 422-436 move 3-8 px/tick and 453-463 up to 5 px/tick (t = 19-33 / 50-60, right around the two hit windows); PIANOX attacks lunge 1-8 px/tick (e.g. frames 437-448, 465-475).
Arena v4.13: Monitor and Piano attacks use this lunge (floor-checked); they face the player only when the attack starts.

## Motor (ctor 0xB0A00, `ControlMotor` — v4.129)
HP variant by the ctor's 6th stack arg: 0 -> HP 147 / gems 6 / +0xb7=10 (normal); != 0 -> HP 100 / gems 4 / +0xb7=11. Spawns: MAP003 (1098,992), (1752,1114), (1977,927) flag 0 -> 147/6 x3; MAP004 (520,998) flag 1 -> 100/4 x1. Speeds are hardcoded in the ctor: +0x60=128, +0x64=64. `ControlMotor` respawn (v4.145): NOT on death — every Motor built with index 0 (all stage-load Motors) creates a ControlMotor at construction with counter 0; its process shows the warning sparkle (effect 0x22C) at counter 14975 and spawns a replacement Motor at the same spot when the counter passes 15000 (~15001 ticks after stage load), then self-deletes (returns 0); the replacement (index 0, variant 0 → HP 147 even in MAP004) creates its own ControlMotor, so the chain repeats. The stage-controller ControlMotors (Control6Stage4/Control9Stage4, counters ~14925–14945) are one-shot wave spawns (~55–75 ticks). Death (state 0x51) has no counter/gate/spawn linkage. +0xb7 (v4.145): the heavy-hit damage threshold in `setAttacked` — a surviving hit with damage < 7 (+0xb3) → light reaction (+0x41=0x11/5, [0x6e]=4, [0x7a]=1); 7 <= damage < +0xb7 → medium (+0x41=6, [0x6e]=8, [0x7a]=2); damage >= +0xb7 → heavy (+0x41=7, [0x6e]=8, [0x7a]=2). E1_MOTOR/E3_MOTOR are separate event classes, not Motor variants. Unconfirmed: the DOS tick rate (the port uses 15001 port ticks for the respawn).
Arena (v4.129): `spawnHP()` at both spawn sites (MAP004 -> 100, else 147), `dropGems` MAP004 Motor -> 4 gems, `_arena.json` Motor hp [147,100] (was [100,147] with a "HP variant order" guess; the port previously gave ALL Motors 100). Arena (v4.145): `motorTimers` — one 15001-tick timer per stage-load Motor (restarted in `reset()`), plus one per event-group Motor when it spawns; on fire it spawns a variant-0 Motor (HP 147, speeds 128/64) at the recorded spot and restarts (sparkle not ported). The `setAttacked` damage-tier reactions are NOT ported (no Motor state machine in the port; Motor hits keep the generic 10-tick stun).

## Stander1 / Tracer1 / Disc1 (read)
All three attack through scanAttack(dmg = **2**, type 0x0D, or 0x0B when the target is airborne), only while the actor's attack value (+0x35) is 3 and the "already hit" flag (+0x87) is 0.
- **Stander1** (process @0x16.. , scanAttack @0x1BD40): attack state: frame = counter (+0x92) for counter 0..14, attack value = byte table ds 0x14B8 = [1,1,3,3,3,3,3,3,1,1,1,1,1,1,1] → live for counter 2..7; after counter > 14 → state 0x1E (return 0x14). Walk frames 314 + t%26.
- **Tracer1**: same table and shape with counter +0x91.
- **Disc1**: frame = 250 + t (t = +0x43), live for t 20..31 (byte table ds 0x209C, stride 2), ends at t > 40; per-tick x velocity word table ds 0x2048 (px/tick, <<8 in the exe): 0,0,0,1,2,0,1,0,2,1,2,0,1,0×19(…),1,0,4,0,0,1,1,0,2.
Not read: what starts these attacks (distance/state checks), and the other states (hurt, death, spawn). Trans1/Condens/Roach/Nut1/Mouse/Snow/WalkBomb damages from the scan call sites: Roach 8/4/8, Nut1 10/4, Mouse 6/11/8/10, Snow 10/4/14, Condens 5/2/1/6/3, WalkBomb 13 (explosion type), Trans1 via vtable. Their windows are not decoded yet.
Arena v4.14: Stander1, Tracer1 and Disc1 use these attacks (2 damage per swing) instead of contact damage; the trigger distance (|dx| < hw+14), rest time and hit box (50×14) are guesses.

## Condens (scanAttack sites in process @0x8ED40; frame bases from enemy_states.json)
Animations (frame = base + t, `base,len`): 668,51 · 121,48 · 196,99 · 402,41 · 444,131 · 587,80 (+ walk 80,27). Damage windows (lo < frame < hi) at the scan calls: 668<f<700 → 5; 142<f<145 → 2 (two sites); 261<f<277 → 1; 403<f<412 → ? (unknown, assumed 6) and 412<f<436 → 6; 455<f<480 → 3 (+0xA035F → 6, window not decoded); 644<f<664 → 5. Which window belongs to which animation is inferred from the frame ranges.
Trans1: the scan sites are inline (vtable setAttacked) with damage = [esi+0x8b] = 4 or 5 (set in the constructor: 0x4, 0x5, 0x4 branches), active when the attack value bit 2 ([esi+0x35] & 2) is set; frame windows not decoded. The contact guess of 4 stays.
Arena v4.15: Condens picks one of the six animations when close; Trans1 unchanged.

## Roach (process$:Roach @0xD8xxx; scanAttack @0xD9E70, type 0x0D, three attacks)
Counter c = [esi+0x8b] (+1 per tick), t = [esi+0x43].
- state 9: frame 827 + c/2, scan while c/2 in 2..6 → 8 damage; ends when c/2 > 7 → state 7 (13 if the target flag is set).
- c-indexed attack: frame = c (0..46), scan while c in 15..22 → 4 damage, ends c > 46.
- 838+t attack: frame 838 + t, 8 damage at t == 5 only, x velocity from [esi+0x47] (floor checked); length 12 inferred.
Arena v4.17: Roach uses these three (no contact damage). Nut1 (10 / 4), Mouse (6 / 11 / 8 / 10), Snow (10 / 4 / 14) use the same style but are not decoded.

## Nut1 (scanAttack @0xA8F20, type 0x0D; "already hit" flag +0x85)
- Attack A (state at 0xA78A1): frame 590 + t, t = +0x43 (0..82), attack-value table ds 0x5228 = 1 for t < 50, 3 for t 50..83 → 10 damage once per swing; x velocity = signed frame byte e[2] << 9 (2 px per unit; negated when facing left).
- Attack B (0xA7B25): frame 680 + t, ends t > 80; table ds 0x527c = 3 for t 50..79 and additionally 716 < frame < 741 (frames 730..740) → 4 damage.
Arena v4.18: Nut1 uses both (with the lunge, scale 2).

## Mouse (v4.19)
Counter `+0x84` ticks up each frame; animation frame = base + counter % mod.
| Attack | base | mod | ends at counter | damage |
|---|---|---|---|---|
| 1 | 441 | 54 | 19 | 6 on every new frame (type 0x0D) |
| 2 | 580 | 52 | 111 (guess: 2 loops) | 11 while 611<f<614 |
| 3 | 640 | 89 | 89 | 8 for 652<f<700 (type 0x0B), 10 for 700<f<708 |
Guessed: attack 2 length, hit box 70x14.

## Snow (v4.20)
Frame = base + tick (+0x43); lunge velocity = frame record e[2] (<<8, scale 1). Hit sets a 4-tick (8 for the 14-dmg hit) re-hit delay.
| Attack | base | ends at tick | damage windows |
|---|---|---|---|
| 1 | 619 | 66 | 10 for 638<f<644 (once) |
| 2 | 688 | 142 | 4 for 710<f<716, 4 for 720<f<737, 14 for 757<f<772 |
Not yet ported: Snow's other states (0x14-0x16, 0x32-0x36, 0x51) — movement/idle variants.

## Trans1 (v4.21)
Attack state (code 0x20F84): per-tick DS tables of 42 entries — frame (0x1c1c: 64,64,65,65…89,89), attack value (0x1c48: 3 for t=15..25, else 1) and x speed (0x1c74: 1 px at t=12,13,28,32,34,36,38, <<8, mirrored by facing). Hit when attack value & 2 and boxes overlap (frame part box via table 0x79c8); damage [+0x8b] = 4 (5 in one constructor branch). State ends when t > 40; a hit sets a 14-tick stun flag. Arena: one attack, frames 73..81 within 70×14, 4 dmg.

## WalkBomb (v4.22)
State 10 (code 0xF2131, attack value 4): spawns blast effect 0x11 and deals 13 damage once to targets with |dx| < w+30 and |dy| < ~20+h. Fuse states 3..5 use frames 0x32f+t / 0x37d+t (45 ticks to spawn effect 0x47, 76 ticks total). Arena: death of a WalkBomb deals 13 to the player within 44×30 (guess). Fuse/self-detonation not ported. HighQuality (v4.129, `process$:HighQuality` 0x2A170, `setAttacked$` 0x2ADC0): no scanAttack exists — the only damage is attack state 0x14 at t==5 (4 damage, box |dx| < 55, |dy| < 20, target +0x41=0x0D, spark 0x544, `playSoundStereo(5,...)`, HP -= 4 directly, +0x57=1). States: 1 (STAND table 0..97, t > 96 -> 0x1E, +0x8b+=1), 2 (STAND2 table 240..279, t > 38 -> 0x1E, +0x8b=0), 0x1E (frame 30, t > 30 -> +0x8b > 5 ? 2 : 1), 0x14 (frame 100+t, t==0 `playSound(44)` HQSWORD, t==5 hit, t > 36 -> 0x1E), 0x19 shield (SHIELD1 table 140..236, t > 95 -> 0x1E), 0x22 runaway (v4.145: trigger is the scripted ControlEvent1_2, MAP000 — a grounded player inside rect x 2607..3200, y 1090..1200; in 0x22 HQ is unhittable, plays run frames 280..374 from the DS 0x2836 table (t%132), and despawns at t==130 with no gems; the MAP004 HQ never enters 0x22). All ActEnemy tables are identity sequences, so frame = base + t. A surviving player hit sends HQ to 0x19 (95 ticks) and forces the player into stagger state 0x0D with no HP damage; bomb/mine damage (types 0x4C/0x4D) sends HQ to 0x19 without the stagger. The +0x35=4 states (0x0A..0x0F) are hit-reaction animations the player cannot reach. Ctor: HP 40, gems 5, box hw 11 / height 39 / depth 20, speed (128,64), initial state 0x21. Spawns: MAP000 (3180,1128), MAP004 (776,935) — the MAP004 one was missing from `_spawns.json` and was added in v4.129. Arena (v4.129): `stepHighQuality` implements the states above. Arena (v4.145): state 0x22 + the MAP000 rect trigger + the exe run table (`hqRunFrames`); the cutscene (camera pan to (2878,1000) + dialog frames) is not ported.

## Enter (v4.34, set ENTERKEX)
HP 200 (ctor 0xF78A0; spawn args: x, y, ecx 70..120 and stack[0] 50..90 are per-instance ranges, 15 spawns on MAP007). `process$:Enter` (0xF7BC0, 10.7 KB) has three attack states (frame = base + tick, scanAttack 0x10A930 with type 0x0D):
| attack | base | ends | window | dmg |
|---|---|---|---|---|
| 1 | 1034 | t > 32 | 1050 < f < 1061 | 10 |
| 2 | 1069 | t > 28 | 1079 < f < 1097 | 10 |
| 3 | 1100 | t > 71 | 1107 < f < 1116 and 1119 < f < 1164 | 4 |
State 6 is the hurt state (remembers the previous state in +0x83); scanThunderAttack (0xFAC30) / scanThrowAttacked (0xFAFA0) are for the thunder / throw interactions. Arena: Enter is no longer a static dummy; it walks (frames 0..29, guessed) and uses the three attacks. The per-instance ranges, the thrown projectile and thunder are not ported.

## DiskSaw (v4.48, floor trap, 7 in MAP002)
Ctor 0x379F0 (x, y, z, wait +0x22, spin +0x1e, anim divisor +0x26), process 0x37A60, scan 0x37BC0, sprite set KEY2X frames 0xa2e..0xa44. Hidden until the wait (+0x22) elapses (frame 0xa2e); emerge frames 0xa2e + t/div, dangerous from frame 0xa33; spin frames 0xa38 + (t/4)%3 for +0x1e ticks (dangerous); retract frames 0xa3b + t/div, dangerous while the frame is below 0xa40. Contact box |dx| < 10 (+ the player's half width), depth -6..+10, hits through the player's vtable slot 3 with argument 4. The spawn list does not carry wait/spin/div, so the port uses 90 / 90 / 3 and damage 5 (all guesses) and staggers the start phase.

## Diod (v4.49, process 0x89360)
- Set DIODX; box half-width 8, depth 4, height 0x13; +0x7b = 10 (assumed HP).
- Falls in at state 3 (frame 0xF0 + (t/4)%22, z −1 every 4 ticks) → idle state 1 (frame (t/2)%6, 60 ticks) → picks the nearer player, chooses one of 6 directions from ds 0x5168 (±128,0/±64 pairs) → state 0x1e walk (frame 7 + t%22).
- scanAttack hit (0x89210) → state 0x49: **10 damage**, frames 42 + (t/2)%17 for 33 ticks, then removed (kamikaze).
- Close to the player in walk state (|dx|<100 on the +0x15==28 frame) it lunges (state 6, vx 320/256, vy 128/256) — not implemented.
- Arena port: generic chaser (walk 7..28, speed 128/64), contact = 10 damage + explosion. Guessed: HP 10, spawn from the screen edge. Not done: fall-in, lunge, 6-direction wandering.

## Banana (v4.50, process 0xD7860, ctor 0xD7700)
- Set BANANAX. ctor: +0x35 = 4 (Diod has 1; possibly "not hittable by the player" — unconfirmed), box half-width 4 / depth 2, no HP field.
- States: 0 idle (frame 0, 110 ticks → changeTarget 0xD8070) · 1 (frame (t/4)%3, 10 ticks) · 2 walk (frame 4 + (t/2)%7, speed from ds 0x5644: (±256, 0/±64) pairs) · 3/4 (frames 12 + (t/4)%3, 10 ticks, scanAttack 4 dmg when the target is within ±50/±100) · 5-7 not decoded.
- Arena port: generic chaser, frames 4..10, speed (256,64), HP 30, contact 4 — all guesses except speed/frames. States 3/4/5-7 not ported.

## BigRock (process 0x365F0) — NOT ported
- Breakable rock (back actor): HP +0x30 (0x28/0x19/0x3c by variant), damaged by setAttacked in stages 0→1→2→3 (frame +2 each), a hit >20 at stage 3 breaks it: state 5 plays frames +0x48+8+t/2 for 96 ticks, spawns item (createItem 0x356B0, type +0x4e/+0x4f) and a 0x40 effect; state 6 = bounce table ds 0x3210. Crushes (+0x23=0x14) objects of type 0x21 inside its box.
- v4.51: ported. Back sets exported with `tools/export_back.py` (BACKST4/6.NFS + .PSP, stage palettes) → Data/BACKST4.json, Sprites/BACKST4/. Spawn args (from the call sites): MAP004 rock base frame 63, flag +0x4c=1, item 0x33; MAP006 rocks base 4, flag 0, items 0x21/0xe/0x20/0x21 on 4 of them. Frame = base + 2·stage, break anim base+8+t/2.
- Variant A (flag 1): HP 60→40→40→0, final stage breaks on a hit > 20. Variant B: 25→20→15→10→break. Hit shake x offsets (−1,0,1,0,−1,0,1) (ds 0x3210), here ×2.
- v4.54: drops ported: MAP006 rocks at (1352,1728) Mine×10, (264,1712) Bomb×5, (192,1552) Mine×12 (types 0x21 Mine / 0x20 Bomb from createItem 0x356B0; 0xe Drink and MAP004 SpecialKey 0x33 not implemented).
- Port guesses: hit box (±42 x, ±18 y), blocking box (±26 x, ±8 y), 4 stages for variant B reading of the exe. Not ported: item drops, crushing, floor height update.

### Diod dash (v4.52)
State 6 (0x898F1) ported: |dx| 30..100 on the same row → locks the player's x, dashes 5 px/tick (320/256·4) with frames 30 + t%11 until it passes the locked x (or 40 ticks / blocked), then 75 tick cooldown; touching the player during the dash = 10 damage + explosion. The exe trigger gate (frame 28 + parity) is simplified; fall-in (state 3) still not ported.

## Height-based terrain objects (analysed v4.53, not ported)
The arena/stage port has no vertical terrain (no floor height per tile), so these are documented only.
- **SunkBlock** (ctor 0xC5A20 (x,y,z,frame,max,min?…), process 0xC5A70, only runs while on screen ±): a platform whose height +0x1e sinks by 1/tick (down to +0x22) while a player (or an item / enemy standing at the same z) is within its box, and rises back by 1/tick (up to +0x26) when nothing stands on it. Standing actors get their z (+0x2d) lowered with it. Draws frame +0x15 at y − height (show 0xC5CD0). Spawns: MAP004 ×8 (+2 event), MAP007 ×3.
- **Elevator** (ctor 0x59EC0, process 0x59F20, changeBlockHeight 0x5A240, IsIn 0x5A200): same idea, a moving height block that cycles every +0x36 ticks while on screen; MAP001 ×3, MAP002 ×2, MAP007 ×1.
- **Trash1** (ctor 0x4DF40, process 0x4DFE0, scanWind 0x4E6E0): purely cosmetic litter, set TRASH (frames 0x15E + t%80 when blown, 0..13 when settled); gets blown by the fan character's wind (scanWind) with sine tables at ds 0x3C04/0x3CA4. Needs the TRASH set exported (like tools/export_back.py) — low value.
Porting SunkBlock/Elevator needs a per-tile height layer in Floor.swift first (FLOOR*.DAT has it? not decoded).

## Symbol table fix (v4.66)
`tools/syms.py` addresses are *off by one record*: the real VA of a symbol is the address listed after the **previous** record in file order, plus 0x10000 (TalkBox ctor: listed 0x4a610, real 0x5a5b0 = address of the preceding `changeBlockHeight` + 0x10000). `tools/real_syms.json` holds the corrected name → VA map; use it for new disassembly.

## ConveyerController (corrected reading)
Not a conveyor that pushes actors: it is a decorative machine (MAP000 ×2, MAP001 ×2, MAP002 ×2). Ctor 0x385C0, process 0x386E0: spawns 2 `MovingEYE` (0x37D80, eyes that track the player within 8 pupil steps), 3 `ConveyArrow` (0x381D0, draw set 0xe frames 0x132/0x9c/6 + anim) and a `Conveyer` (0x38420, spark particles every 80 ticks, belt frames 0x15e+). Only active while on screen (camera ±150). No gameplay effect found -> not ported.

## Stage 1 key quest (v4.67 reading, not ported)
ControlKey1Stage1 (0x8B0B0) spawns KeyDisk 55 at (300,1160) at stage start; ControlKey2Stage1 handles KeyDisk 56 at (836,662). Picking a KeyDisk clears a flag byte (0x7AC4/0x7AD4) and spawns an `EffectArrowSign` (55 -> (475,1079) flag 31430; 56 -> (171,735) flag 31437) which points at the `Elevator` of the same floor ((448,1080), (144,736)). So the quest is: pick the disk -> arrow -> the elevator block rises to the next floor. The Arena stage mode treats every non-wall height cell as walkable (no z comparison), so the elevators are never needed to reach another floor and the disk/arrow chain has no gameplay effect there. SpecialKey (0x33 item, 870,1010) is the third key type; its consumer is a door in the OldMan/Jail group (not read). Tool: `tools/dumpcls.py Class` disassembles ctor/process/show with the corrected symbol table. (v4.143: the MAP001 half of this chain is ported — disks 55/56 spawn and spin, pickup spawns the arrow sign and starts the elevator; MAP002/003 disks 59-64 are not mapped yet. Details in docs/ARENA.md.)
