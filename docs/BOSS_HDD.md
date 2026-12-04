# Boss1 (HDD, set HDDBOSS) — attacks and stage setup

`BossStage1Control` ctor (0x84A60) creates `Boss1(x 0x154=340, y 0x132=306, HP 0x78=120, 5)`; initial state 0x17. Map MAPBOSS1 / FLOORBS1 (60×50 cells, walkable lower half).
`process$:Boss1` (0x6FF00, 8.8 KB) is a large compare-chain state machine on +0x42 (not decoded as a whole). Only three `scanAttack` call sites exist (0x82610):
| Attack | state | frame | window | dmg | end |
|---|---|---|---|---|---|
| A | 0x11 | 209 + c (+[+0x87]) | c 13..24 | 6 | c > 35 |
| B | 0x10 | 448 + c, c jumps to 96 on the first tick | c 96..108 | 10 | c == 139 |
| C | 0x34-ish | 288 + counter (guess) | +0x43 99..111 | 10 | +0x43 > 116 |
Each hit sets a 6/10-tick re-hit delay and +0x98 = 1 ("already hit"). Lunge velocity = e[2] of the HDDBOSS frame record (<<8).
Other attack classes (scanFallBodyAttack, scanFallDownAttack, scanQuakeAttack, setThrowAttacked, Boss1Badak = EffectQuake) are NOT ported.
Arena v4.23: stage picker "Boss 1 (HDD)"; the boss chases with the generic AI (walk frames 37 mod 34 guessed) and picks one of A/B/C when close. Player start (45, 330) and speeds are guesses.

## Quake attacks (v4.24)
`scanQuakeAttack` (0x83110): damages every player whose `+0x35 & 1` and ground flag (+0x40) == 0 is set, with no distance test (the player must jump to avoid it), then sets +0x57.
Boss1 calls it in two states: state 0x0B (frame 412 + c%35, c 1..10, dmg 8, state ends c > 139) and state 0x12 (frame 257 + c, c 48..53, dmg 6, state ends c > 113). Arena has no jump, so both always hit unless invulnerable.
Boss1's attack list is therefore complete: scanAttack A/B/C + quake D/E (no FallBody/FallDown calls in Boss1's process).

## State machine notes (partial, v4.25)
Dispatch is a compare-chain on +0x42 (0x7FF10): <0x17 → 0x81F53 → (<0xF → 0x82086: 1,2,4,0xB,0xC,0xD) (0xF) (0x10,0x11,0x12,0x13) (0x14,0x15) (0x16); 0x17, 0x32, 0x34, 0x35, 0x4B-0x51 above. HP <= 0 → state 0x51 (death, attack value 4).
- State 1 (0x80387, idle): frame = +0x87; picks the nearest living player (+0x1d); after 30 ticks: if a player stands on the boss (|dx|,|dy| < 20) → state 0x12/0x13 (0x13 starts at c=0x60); if |dx| > 30 on the facing side → state 2 (walk toward); otherwise further checks (not decoded).
- State 0x14 (frame 592+c, c==60 spawns TalkBox, c==110/120 spark effects): intro/dialog, first state after the control sets 0x17.
- State 0x12 (jump, +0x40 = 1, frame 176+c), state 0x15 (frame 564+c).
The A/B/C/D/E attack data in this file is exact; the labels "state 0x10/0x11/0x0B/0x12" in the table above were inferred and may be off by one, which does not change frames/damage.
Not decoded: which attack the boss picks and when; Arena picks at random in reach.
