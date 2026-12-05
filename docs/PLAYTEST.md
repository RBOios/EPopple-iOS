# Playtest checklist (v4.34)

Build `full` or `slim` IPA (the `tiny` variant has no sprites). Pick a stage in the Arena tab. Values marked **guess** are not from the exe and should be tuned by feel.

| Area | What to check | Guessed values (ArenaScene.swift) |
|---|---|---|
| Stages 0–7 | enemies appear, gates work, boss gates (codes 5/8/9/13/15) lead to the boss stages, boss clear → next stage | gate arrival points |
| Roach / Nut1 / Mouse / Snow / Trans1 / Enter | attacks start when close, damage windows look right, lunges move the right way | trigger distance (`reach`: Monitor 70, Piano 50, others 14 + body), rest time 45 ticks, hit box 70×14 |
| WalkBomb | blast on death (13 dmg) | blast box 44×30 |
| Boss 1 (HDD) | 5 attacks, quake always hits (no jump) | walk frames 37/34, speed, spawn (340,306), start (45,330), attack C frame offset |
| Boss 2 (Motor) | see BOSS_MOTOR.md | rest times, hit boxes |
| Boss 3 (Roach run) | corridor, 3 hidden Cooler targets at the right end, wind push, clear → Stage 4 | Cooler boxes (default), wind scale, start (45,260) |
| Boss 4 (Megatron) | 4 attacks | spawn (500,330), walk frames 400/98, speed, attack lengths |
| Final (Ock) | placeholder: chase, body 18, homing missile 14 | everything except damage numbers |
| Enter | Stage 7 has 15 | walk frames 0/30, speed |

Tuning knobs (all in `ArenaScene.swift`): `walkSpeed`, `speedTable` (per class speeds from the exe, used when `sp` exists), `cooldown` assignments (`= 45`, `= 90`), the `abs(dx) < 70 && abs(dy) < 14` hit test inside `stepMultiAttack` / `stepSimpleAttack`, `reach` in the chase branch.

When reporting: stage, enemy/boss, what felt wrong (too fast / too slow / hits through me / never hits / wrong animation), and the build number. A compile log is enough for build failures.
