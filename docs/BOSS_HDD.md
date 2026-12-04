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
