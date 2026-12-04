# MotorBoss.process — state machine outline (HP 360)

`process$:MotorBoss` (VA 0xBDB10, 13 KB) switches on `+0x42` (state, 1..105) through a jump table at file offset 0xAD964 (entries are plain offsets). `+0x43` = per-state tick counter, `+0x15` = frame, `+0x40` = airborne flag, `+0x83` = return state.
States 8, 9, 31–49, 54–80, 82–99 point at the common exit (0xB0D62) = unused / default.

Idle (state 1): frame 60 (0x3c); after +0x43 > 50 it rolls dice on rand(): %7==0 → state 30 (0x1e, remembers the previous state in +0x83 and copies +0x60/+0x64 into +0x90/+0x94 = target position), else %6==0 → 20, %5==0 → 21, ... (further branches not decoded).

Frame bases seen per state (adds to the tick; approximate, extracted automatically, so each is "frame base candidate"):
| state | frame base / notes | next |
|---|---|---|
| 1 | 60 idle | 5, 19, 20, 21, 30 |
| 2/3 | +140 | 19, 2/3 |
| 4 | +140, +1090, +1323 | 19 |
| 5 | +400 | 10, 7 |
| 6 | +400 | 7, 19, 1 |
| 7 | +350 | 19, 1, 11 |
| 10/11/12 | +350 | 11 |
| 13/14 | +400 (state 14 ends at t<70) | 105, 15 |
| 15 | +420 | |
| 16 | +470 | |
| 17 | +530 | |
| 18 | +740/+760 | 19, 1 |
| 19 | +130 | |
| 20/21 | | 19, 30 |
| 25–28, 100, 101 | 1090/1160/1250/1280/1323/1333 (attack animations, loops to t<170/56/220) | 19, 26, 101 |
| 29 | +350 | |
| 50/51 | +660/+710/+740 | 14 |
| 52 | +760, 770 | 29, 12 |
| 53, 73 | +600 | 14, 52 |
| 102 | +1390, frames 1419/1423 | |
| 103/104 | 1425, +1431 | 104, 11 |
| 105 | +350 | |
Companion code: `scanAttack$:MotorBoss` (0xB12A0, 848 B) is the attack hit scan, `setAttacked$:MotorBoss` (0xB15F0) the damage rule (HP -= dmg, light/strong reactions), `IsInArea` (0xB16A0) the hit box.
Status: outline only — per-state speeds, damage amounts and attack boxes are not decoded, so the Arena keeps Motor as a static dummy.

## scanAttack / damage (read)
`scanAttack$:MotorBoss(dmg=edx, dir/flag=cl, type=bl)` @0xB12A0: takes the current frame's hit point from the attack table (ds 0x799c indexed by frame, value-1 → position table 0x79e4), checks target box (target = [this+0x1d] = the player: |x - ...| against [+0x25], depth against [+0x29], height against [+0x21]/[+0x2d]; the attacker's own box offsets 0x23/0x37 when the flag is set, else 0x0f), requires the target's attack value ([+0x35]) to be 1 or 3, calls the target's setAttacked (vtable +0x0c) with edx = damage and sets target[+0x57] = 1.
Call sites in `process`: state 17 (two calls, edx=7, ebx=0xd and 0xb), state 22, 23, 24 (each two calls, edx=7), state 102 (edx=13, ebx=0x48). So **MotorBoss deals 7 damage per attack hit (states 17, 22, 23, 24) and 13 with state 102**; the second argument 0xd/0xb is the hit type (0x48 for the heavy one).

## Idle / jump states (read)
- Idle (1) picks its target = the closer of the two players (ds 0x7a68 / 0x7a6c, compares |x| distance) and stores it in +0x1d; then rolls: 1/7 → 30 (stores the previous state and the target position), 1/6 → 20, 1/5 → 21, else (4/5 of the rest) → state 5. After rolling it waits +0x43 ≤ 50 ticks before the next roll.
- State 5: frame 0xd2 (210) + t, airborne (+0x40 = 1), z (+0x2d) adjusted each tick by half of the frame's attack-table z value (ds 0x799c +6), moves via the helper 0x17e40; ends at t > 105 → state 10 (frame 0x140 = 320…).
- State 6: frame 400 + t%12 (loop), +0x40 = 1, z −1 per tick (falling), helper 0x17f40 detects landing → state 7.
- State 7: frame 0x341 (833) + t, landing animation; when on ground (helper 0x17f00) → 0x13 (19); after t > 18 → idle (1).
Helpers 0x17e40 / 0x17f00 / 0x17f40 / 0x18040 (move toward target, ground tests, per-tick physics) are shared by all enemies and not yet documented. Status: still not enough to reproduce Motor's pattern faithfully; the Arena keeps it static.

Correction: helpers 0x17e40/0x17f00/0x17f40/0x18040 are the floor-height probes described in docs/FLOOR.md (median of three samples), not movement code. Motor's horizontal movement is done elsewhere (probably through the +0x60/+0x64 target fields and per-state velocity writes), still unread.

## State 30 = walk to target (read, VA 0xBE556–0xBE6D0)
Handler for the idle roll 1/7 branch (the jump-table entry of state 30 is VA 0xC007B; the block at 0xBE556 is the state that consumes the target — treat the numbering as approximate):
- frame = 0x15e (350) + t%12 (walk loop); facing +0x14 = 1 if x-2 > target x (+0x98) else 0 if x+2 < target x.
- target = (+0x98 x, +0x9c depth y, +0xa0 z); z moves ±1 per tick toward +0xa0, airborne flag set.
- vx (+0x47) = ±(+0x60)/3 toward +0x98 (Motor ctor +0x60 = 128 → 42), vy (+0x4b) = ±(+0x94) toward +0x9c (the copy of +0x64 = 64). Units are 24.8 fixed-point per tick, so ≈0.17 px/tick horizontally — note the chase formula of ordinary enemies is ×4 not /3.
- Each tick the floor probes (0x17de0/0x17d40/0x17ec0) test the next position per axis; a blocked axis zeroes its velocity (vy sign flipped once and retried).
- Arrival (x == +0x98 and y == +0x9c exactly) → state 0x13 (19) with return state 0x1b, target cleared.
Still unread: state 20/21 bodies, 17/22–24 attack animations' timing, state 102 heavy attack. Arena keeps Motor as a static dummy.

## States 20 / 21 / 17 (read)
- State 20 (VA 0xBDC7D): standing animation, frame 30 + (t/2)%28, grounded (+0x40 = 0), no movement; ends when landed-check passes (→19, return 1) or after t > 110 → state 30 (walk to target; +0x90/+0x94 = copy of +0x60/+0x64; re-picks the closer player as target +0x1d when two players are active).
- State 21 (VA 0xBDD69): same shape, frame 70 + (t/2)%67, ends after t > 130 → state 30. So 20/21 are long idle/taunt animations, not attacks.
- State 17 (VA 0xBF702, attack): frame 530 + t%62, +0x35 = 1 (hittable) all along, z follows the attack table (ds 0x799c +5), no velocity writes (stationary). At frames 0x226 (550) and 0x22b (555) it samples the floor at offsets (-7,-15)/(+26,+25) and (+29,+10), spawns dust/hit effects and runs scanAttack (7 dmg). Complete cycle = 62 ticks.
Rough Motor loop from these: idle(1) ≥50 ticks → roll → {5 jump, 20/21 idle show, 30 walk to player} → 19 → ... attack states (17, 22–24) are entered from 19/1 via branches not yet traced.

## State 14 and the attack roll (read)
State 14 (VA 0xBEF34) = guard/chase pose: frame 400 + t%13, faces the target (+0x1d), hittable (+0x35 = 1), z from the attack table. After t > 70 it rolls: 1/7 → 15, 1/6 → 16, 1/5 → **17 (attack, 62-tick cycle)**, 1/4 → 6 (jump), otherwise a target-in-area check → 23. Each tick also 1/10 → helper 0xc16a0 decides a switch to state 105. 

## Arena (v4.10): MotorBoss behaves (approximately)
`ArenaScene.stepMotor`: idle (frame 60, 50 ticks) → 1/4 show animation (frame 30+(t/2)%28, 110 ticks) or walk toward the player (frame 350+t%12, guessed 2 px/tick) → when within 60×6 px, attack (frame 530+t%62; 7 damage at ticks 20 and 25 if the player is within 80×14). Jump (5/6/7), the other attacks (22–24, 102) and the exact branch weights are not implemented.
