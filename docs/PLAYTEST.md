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

## v4.43 items (guessed effects)
- ItemSpeedGlove1 / ItemRoller1: walk speed +40% each (max x1.8). exe: they add inventory types 0x23 / 0x25; the real factor is not read.
- ItemTimeWatch1: all enemies frozen for 1000 ticks (exe sets player +0xf7 = 1000; only the HUD `Timeclocktime` object reads it in the code I traced, so the real effect is unknown).
- ItemJumpShoes: pickup only (sets player +0xf9 = 1000 in the exe; no jump move in the port). ItemBonus/ItemDrink/ItemRocketPunch: still not spawned (Drink adds its +0x30 value to player +0x9a = score).

## v4.47 heat gauge
Attack spam should now tire the player: with 3-hit combos each combo adds about 3-6 heat, standing cools 1 per 16 ticks, so after ~15 combos in a row the player gets a `A_Tired` pause (HUD shows HEAT n). If this feels too punishing, check whether attacks should add heat per hit or per combo (the exe adds 1 at the start and 1 on connect).
