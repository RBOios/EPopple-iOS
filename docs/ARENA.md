# Arena 프로토타입 (앱 Arena 탭)

설정은 `Resources/Data/_arena.json`(캐릭터·적 종류), `_atr_tables.json`, `_hitboxes.json`, `_player_damage.json`에서 읽는다.

해독한 규칙을 실제로 움직여 보는 최소 전투 장면. **Swift 코드는 컴파일하지 못했다**(이 환경에 Swift/Xcode 없음, 괄호 짝만 점검) → GitHub Actions 빌드에서 오류가 나면 고쳐야 한다.

## exe에서 복원해 쓰는 것
| 항목 | 출처 |
|---|---|
| 공격 활성 창 `Atr==3` 틱 (Attack1/2/3) | `A_Attack*` + `Atr1ATTACK1/2/3` 테이블 (`Data/_atr_tables.json`) |
| 판정점 = 프레임 마지막 파트 (x,y) | `scanAttack` 분석 (docs/HITBOX.md) |
| 플레이어 피해량(레벨별), 최대 HP | `initLevel`의 `0x161~0x163`, `0x160` (`Data/_player_damage.json`) |
| 파워글러브 ×2 (공격1/2) | `Powerglovetime` |
| 적 HP 16 / 60(강화형), 접촉 피해 3 / 6 | `Stander1` 생성자·`scanAttack` |
| 몸통 상자 halfW/h/depth | 생성자 (`Data/_hitboxes.json`) |
| 적 걷기 프레임 REGISTX 314~339, 플레이어 프레임 범위 | 애니 범위 분석 |

## 추정/임의값 (원본에서 복원하지 못함)
- 이동 속도, 적 AI(접근 후 접촉 피해), 스폰 간격(90틱), 강화형 출현 규칙(4번째마다).
- 틱 속도 30/s, 콤보 입력 타이밍, 피격 경직 길이, 넉백 6px.
- 판정 가로 허용치(몸통 halfW + 12px), 세로 허용 ±24px, depth 판정.
- 모든 레벨에서 CPULV1X 프레임을 사용(레벨별 세트 프레임 번호는 검증 안 함). 레벨은 피해량·최대 HP만 바꾼다.
- Attack3 프레임 길이는 Atr 테이블(30틱)을 24틱으로 잘랐다.

## 조작
왼쪽 가상 스틱 이동, ATTACK 탭: Attack1 → (진행 중 다시 탭) Attack2 → Attack3. "Debug boxes"로 몸통 상자(초록=플레이어, 빨강=적)와 판정점(활성 시 빨강)을 본다.

## v2 변경 (FAN + 적 5종 + 스테이지 구성)
- 캐릭터: CPU(공격 3단) / FAN(공격 2단, `FANAtr1ATTACK1/2`, 활성 틱 3~6 / 11~18, 기본 프레임 30, 걷기 30~73). FAN 피격 프레임은 `Attacked3Front`(694~)의 앞 20프레임 사용.
- 적: Stander1(HP 16/60, 접촉 3/6), Tracer1(HP 32, 접촉 6) = 복원값. Trans1(HP 90), Condens(32), HighQuality(40)의 HP는 복원값, **접촉 피해 4는 추정**, HighQuality 걷기 길이(24프레임)도 추정. Tracer1은 REGISTX 걷기를 Stander1과 공유(실제 색/세트 차이 미확인).
- "Enemy mix": 스테이지 스폰 목록에 들어 있는 적 종류(위 5종)를 그 개수만큼 가중해 뽑는다. 해당 종류가 없으면 Stander1.
- 판정 세로 허용은 몸통 `depth`+8로 완화했다(`depth`가 5~8로 작아 원본 의미가 z 두께인지 미확정).

## v3: DOS 전용 세트 통합 (적 14종)
- 추가 적: Disc1(접촉 2 복원), Motor(HP 147 일반형 / 100 MAP004 변종 — v4.129에서 확정), Nut1, Roach, Piano, Mouse, Snow, WalkBomb(접촉 13 복원, 폭발 피해로 보임), Monitor. 걷기 프레임은 각 클래스 `process`의 첫 프레임 식(base,mod)을 사용했고 시각 검증은 `analysis/new_enemies_walk.png`로 했다.
- 접촉 피해 4는 Disc1/WalkBomb 외 모두 추정. Enemy mix는 스폰 데이터에 있는 종류만 후보로 쓴다.
- CPULVSPX/FANLVSPX(스페셜 레벨 세트)는 저장소에 들어 있으나 Arena는 아직 LV1 프레임만 사용.

## v3.1
- 레벨 선택이 스프라이트 세트도 바꾼다(`CPULV1X`~`5X`, `CPULVSPX`, FAN 동일). 확인: 같은 캐릭터의 레벨 세트는 프레임 수(CPU 3229, FAN 3036)와 공격 프레임의 마지막 파트(판정점) 위치가 같고 장식 파트 수만 다르다.
- 성능: 프레임 세트 JSON, 스폰/트리거/피해 표를 정적 캐시로 읽는다(이전에는 호출마다 파싱).

## v4 — Stage mode
Arena → Mode picker selects MAP000–MAP007: scrolling map background, camera follows the player,
walkability from FLOOR*.DAT (`FloorMap.walkable`: not 0/1/999/1999/3333/9999), enemies placed at the exe spawn
positions and activated when the player is within 300×200 px. Spawn positions validated: 163/165 ground-enemy spawns lie on walkable cells.
Player start = first StageGate +40 px (guess). Elevation (z), events/triggers, items and gates are not yet used.

### v4.1 — Event waves
`Resources/Data/_event_groups.json`: per stage, hard-coded spawn groups from the exe's event classes (names filtered by their StageN suffix; groups whose spawns are not on walkable floor — ControlEvent3, BossStage1Control — dropped). A group fires once when the player gets within 300×220 px of one of its spawn points; each enemy appears after its own delay (15000 − ctor arg ticks). The extracted camera-origin conditions are kept in the JSON but unused: for MAP004 they contradict the spawn coordinates (direction of the compare is unreliable).

### v4.2 — Energy pickups
From the exe (`process$:ItemEnergy1/2/3`, VA 0x50100/0x50380/0x50530): on touch HP += maxHP(+0x103)·pct/100 with pct = 25 / 100 / 50. (The exe adds without a visible cap here; the port clamps to max.) ItemDrink instead adds a value to player field +0x9a (not HP; unresolved). Item sprites live in ITEM*.NFS (not extracted yet) so the stage mode shows coloured "+" markers. Other items (Mine, Bomb, Glove, Jump shoes, ...) not implemented.

### v4.3 — Item sprites (ITEM17)
ITEM17.NFS uses 5-byte frame records (a, start u16, 2 extra) and 6-byte parts (sprite,x,y i16) — different from the MFM layout. Set `ITEM17` (1566 frames, 622 sprites from the Android textures; HD via scale2x) added. Frame bases from the item ctors/process: Energy1 14+t%14, Energy2 5+t%8, Energy3 29+t%14; Drink 44/78 base ([+0x34] = 0x2c or 0x4e); other ranges seen in the sheet: 0-3 glove frames, 44-111 Drink/pink gear, 112-119 roller skates, 120-132 jump shoes, 134-178 time watch, 179-191 gloves, 193-223 mines/switches, 224-227 bomb, 229+ cards.

### v4.4 — Equipment items (partly)
Inventory = linked list of (type u8, count u8, cap 99) on the player (+0xa0): add via 0x88b50 (increments existing entry or appends). Types: 0x20 Bomb, 0x21 Mine, 0x22 PowerGlove, 0x23 SpeedGlove, 0x25 Roller (counts from the ctor, [+0x30]/[+0x34]/[+0x4d]); TimeWatch/God/JumpShoes instead create 0x14-byte status objects (0x86a90/0x86b40 + 0x86c60). ItemGod also stores 0x4b0 (1200) at player+0x13e. Item frame bases (ITEM17): Roller 112, JumpShoes 121, TimeWatch 134, Mine 193, Bomb 224, God 229, PowerGlove 245 (+(t/3)%25), SpeedGlove 271.
Implemented in the stage mode: PowerGlove (sets the glove damage doubling, permanent in the port) and God (1200 ticks invulnerable, tick rate assumed 30/s). Not implemented: Bomb/Mine usage, SpeedGlove, Roller, JumpShoes, TimeWatch (effects need their consumer code; the glove count/duration consumption is unread).

### v4.5 — Bomb / Mine
From the exe: player +0xa0 = inventory list, +0xa4 = selected type (0x1f none); using an item decrements its count (`add(type,-1)`) and removes the entry at 0.
- A_ThrowBomb (type 0x20): CPU frames 1622+t, object (ItemBomb ctor 0x51c90) created at t=23, ends t>32; FAN 1618+t, release 27, ends 46.
- A_DropMine (0x21): CPU 1709+t, release t=20 (object ctor 0x511d0 at x±20), ends t>29; FAN 1720+t, release 20, ends 33.
- ItemBomb.scanAttack: enemies with |dx|<40, |depth|<20, |z|<20 -> setAttacked(dmg 0x10=16, dir, type 0x4c). ItemMine1.scanStepOn: |dx|<20, |depth|<10, |z|<6 -> dmg 0xc=12, type 0x4d.
- setAttacked(dmg=edx, dir=ebx, type=ecx) signature confirmed on Stander1 (HP -= dmg).
- Pickup counts come from the spawn ctor args (Bomb: 3rd int; Mine/Glove/God: first arg), exported as `n` in _spawns.json (51 entries).
Port: bomb thrown 80 px, explodes after 15 ticks (flight time guessed), mine placed 20 px ahead and triggers on step-on. Buttons BOMB/MINE in Arena.

### v4.6 — Thrown bomb flight
ItemBomb ctor (0x51c90): +0x35 = ±1 (facing), +0x39 = 0x300 (3 px/tick), +0x3d = 9 (bounce counter), state 0x15, z = player z; process (0x51db0) animates frame 0xe1 + (t/8)%3 (225..227), moves with bouncing off the floor (getZHeight), and every tick scans the enemy list in the box dx<40, depth<20, z<20 applying dmg 16 (type 0x4c), also toggles other object lists (+0x41 = 0x4c) and the player gate flags. The port: 3 px/tick horizontal, explodes on the first enemy in the box, at a non-walkable cell, or after 40 ticks (the last two guessed). Vertical bounce and the exact end-of-life condition (the 500-tick limit when bounces ≥2) are not modelled.

### v4.7 — Gate travel between stages
`_gates.json` (from StageGate ctor args; see docs/GATES.md). Walking onto a gate switches to the stage given by its NextStage code (codes 2/3/4/6/7/10/12 -> MAP000/001/002/003/004/006/007); boss/event/warp codes (5, 8, 9, 11, 13, 14, 15, 18, 1) are not in the port and only print a status line. You arrive at the gate of the new stage whose codes lead back to the stage you came from (falls back to the first gate); HP, bombs, mines, God timer and glove carry over; gates are ignored for 90 ticks after arrival. The exe also passes a StartPoint (a4) that probably selects the arrival position; not modelled. The type 0/1/6 variants of a gate sometimes carry different codes (MAP002 (726,904): 6 vs 5, MAP003 (1094,904): 12 vs 9) — likely mode/difficulty-dependent; the port takes the first code with an available map.

### v4.8 — Boss dummies
Arena enemy mix "Boss dummies (static)": Enter (HP 200, set ENTERKEX), MegatronBoss (600, MEGABOSS), MotorBoss (360, MOTORBS), Ocking (300, OCKING). They stand still (no AI, no contact damage — their real AI/attack patterns are NOT reversed) and take damage through the verified rules in Combat.swift (Enter guard 1/3, Megatron phases, Motor plain). Idle frames: Megatron 10, Motor 10 (ctor +0x15), Ocking 0x63c; Enter has none in the ctor (frame 0 used). Boss stage entry codes: 5 Boss1Stage, 9 Boss2Stage, 8 Boss3Stage, 13 Boss4Stage, 15 BossOckStage (maps MAPBOSS1..4, MAPOCK); only MAPBOSS3 has a spawn list (9 Roach + TalkBox); the boss objects themselves are created in the play*/init code.

## v4.9 – real enemy speeds
Common process tail (0x1b855/0x1b8d0) adds velocity (+0x47/+0x4b) to the 24.8 fixed-point position each tick.
Chase state: vx = ±(+0x60)*4/256, vy = ±(+0x64)*2/256 px/tick (+0x60/+0x64 come from ctor args or immediates).
- Stander1/Disc1/Tracer1: args[0]=+0x60, args[1]=+0x64 (Stander1 verified; Disc1/Tracer1 assumed same order, unverified). Exported as `sp` in `_spawns.json` (38 spawns).
- Immediates: Trans1 192/128, Condens 128/64, Motor 128/64, Roach 64/32, Mouse 128/192, Monitor 200/80.
- Event-group spawns have no args → class default table. 30 ticks/s assumption still unverified.

## v4.10 – Motor boss (approximate AI)
"Boss dummies" mix: MotorBoss now idles / shows / walks / attacks (see BOSS_MOTOR.md). Other bosses are still static dummies.

## v4.11 – Monitor attack
Monitor performs the exe's state-9 attack (8 dmg at ticks 20–32, 12 dmg at 56–58) instead of contact damage; see ENEMIES.md. Lunge velocity not applied yet.

## v4.12 – Piano attacks
Piano performs its three exe attack states (8 / 12 / 12 damage) instead of contact damage. See ENEMIES.md.

## v4.13 – attack lunges
Monitor/Piano attacks now move by the per-frame x velocity from the frame records (ENEMIES.md).

## v4.14 – Stander1/Tracer1/Disc1 attacks
See ENEMIES.md (2 damage per swing, exe attack windows).

## v4.15 – Condens attacks
See ENEMIES.md.

## v4.16 – Boss 2 (Motor) stage
Stage picker "Boss 2 (Motor)": MAPBOSS2 (512×384) with FLOORBS2 (walkable strip y 288–384). MotorBoss spawns at (246, 357) — the immediates of the ControlMotorBoss ctor (0xC1E40: x 0xF6, y 0x165, args 0x100/0x80/0xC8/0xA); the player starts at y 374 (initViewPlayerBoss2 0x344B0 uses y 0x176; x not decoded, 45 used). The exe's boss-stage camera is fixed (view origin 0,184). Killing the boss shows "STAGE CLEAR" and restarts after 8 s (the real end flow: BossStageOver flag → NextStage code is not decoded). The other boss stages (Boss1/3/4/Ock) need their bosses' AI first.

## v4.17 – Roach attacks
See ENEMIES.md.

## v4.18 – Nut1 attacks
See ENEMIES.md.

## v4.19
Mouse attacks added via `multiAttack` (new `mod` field: frame = base + t % mod).

## v4.20
Snow attacks added to `multiAttack` (+ lunge).

## v4.21
Trans1 attack (table-driven frames/lunge).

## v4.22
WalkBomb death explosion (13 dmg area).

## v4.23
Boss 1 (HDD) stage MAPBOSS1 with the three decoded attacks; see docs/BOSS_HDD.md.

## v4.24
Boss1 quake attacks (D/E).

## v4.25
Boss1 state-machine notes (docs only).

## v4.26
MAPBOSS3 corridor with its 9 Roaches added to the stage picker (docs/BOSS3.md).

## v4.27
Boss 3 structure documented (3 Coolers + lasers); not yet playable as a fight.

## v4.28
Boss 3: three Cooler targets with wind push and stage clear (docs/BOSS3.md).

## v4.29
Boss 3 laser data documented (10 dmg bolts); not implemented.

## v4.30
Boss gates (codes 5/8/9) and boss-end flow (Boss1->Stage3, Boss3->Stage4, Boss2->Stage7); see docs/GATES.md.

## v4.31
Boss 4 (Megatron) stage with four attacks; see docs/BOSS4.md.

## v4.32
Ock placeholder stage (chase + body contact 18 dmg).

## v4.33
Ock volley with homing Miss (14 dmg).

## v4.34
Enter: real enemy with three attacks (Stage 7 has 15).

## v4.35
Added docs/PLAYTEST.md (checklist of all guessed values).

## v4.36
Fix: Boss 4 player start (80,340) was outside the floor (player stuck, camera never reached the boss). Start (150,340), boss (450,330). All other boss start points verified inside their floors.

## v4.37
- Player parts: stripped the 50%-black rectangular halo (CPU/FAN part 174) that looked like a broken fist on bright Boss 4 floor.

## v4.38 – single-file resource packs
- `tools/make_pack.py Resources --out Resources --verify` builds `game1.pack…` (all but HD) and `hd1.pack…` (HD only), each ≤20 MB (GitHub web upload limit is 25 MB).
- `Library.data(rel)` reads from the packs first and from loose files second, so both layouts work. Images, JSON, Floor DAT and audio all go through it.
- With the packs in `Resources/`, delete the loose `Sprites/ HD/ Stages/ Effects/ Floor/ Audio/ Data/` folders: the CI copy step then handles 2 files instead of ~32k.
- CI variant `slim` also drops `hd*.pack`.
- v4.39: camera starts centred (Flat arena was shifted); translucent coloured glove rim made solid.
- v4.40: Flat arena random pool no longer contains still boss dummies (Megatron/Motor/Ock/Cooler).
- v4.41: CPU idle left hand (teal ball etc.) recoloured to the glove's hue so the pair matches.
- v4.42: Megatron gets its remaining two scan attacks (6 attacks total).
- v4.43: SpeedGlove1, Roller1, JumpShoes, TimeWatch1 items spawn and can be picked up (guessed effects, see PLAYTEST.md).
- v4.44: Ock gets the real frame loop (idle/fly/volley/taunt/rest+regen/land/drop/slam).
- v4.45: Ock phase-2 transform (heals to 480) and defeat sequence (spin, fall, victory pause, fade).
- v4.46 (docs only): HEAT.md - heat gauge mechanic found, not ported.
- v4.47: heat gauge + A_Tired (fatigue after overheated combos).
- v4.48: DiskSaw floor trap (MAP002).

## v4.49
- Diod added to _arena.json and ArenaScene (kamikaze contact, see ENEMIES.md).
- v4.50: Banana added (guessed HP/damage). BigRock analysed, not ported (needs Back frame set).
- v4.51: BigRock (breakable rock, stages 4/6) via new BACKST4/BACKST6 sets (tools/export_back.py). Rocks block walking and projectiles.
- v4.52: Diod dash.
- v4.53: docs only — SunkBlock/Elevator/Trash1 analysed (need floor height layer).
- v4.54: BigRock item drops (mines/bombs).
- v4.55: ItemDrink (-80 heat) spawns/pickup; MAP006 rock at (280,1688) drops one.
- v4.56: **ItemBonus = 1UP.** ds 0x7F9C (P1) / 0x7FA4 (P2) is the spare-life counter (addPlayerCPU sets it to 2, CharNumProcessShow draws it clamped to 99, A_Dead 0x6E5C0 decrements it: >= 0 → revive in place with full HP (+0x103) and +0x9A = -108, < 0 → game over). ItemBonus (ctor 0x4F200, process 0x4F2F0) adds 1 after 7 ticks of touch; frames 51..75 (table ds 0x41A4). Port: HUD ` xN`, death + ATTACK press revives while lives > 0 (the exe revives automatically after the death animation), otherwise restarts the arena.
- v4.58: **ItemRocketPunch** (ctor 0x52780 / process 0x52860 / scanAttack 0x536C0) + player move **A_RocketPunch** (0x6D8E0). Map-placed pickups (MAP001 171,744 · MAP002 1514,1135 · MAP006 1127,1728 · MAP007 ×2) give inventory type 0x24; the item button runs A_RocketPunch (CPU frames 0x679 = 1657 + phase; phase 30 spawns the fist 0x19 px in front via ctor, phase > 0x31 ends; with the speed-glove timer +0xE9 ≠ 0 it loops phase 0x1C..). The fist flies ±6 px/tick (frame 0xDB, item set ITEM17) and hits with attack type 0x4E. Port: ROCKET button + ` RKT n` HUD (CPU base 1657 end 50, FAN base 0x683 = 1667 end 51 — v4.59), pickup +1, damage = CPU Attack3 ×2 (**guess** — the exe reads a byte at player +0x89), range 400 px, stops on walls/first enemy.
- v4.59: FAN A_RocketPunch (0x77A90) frame base 0x683 = 1667, phase 30 spawn, end > 0x32.
- v4.60: **Dialogs (TalkBox)**. TALKnX.MFM + FNTnX.PSP (X = Korean text, EX English, JX Japanese; FNT = 9x8 glyph sprites, palette STAGE1.PAL) are exported by `tools/export_talk.py` as sets TALK1X, TALK2X, TALK31X, TALK3X, TALK3VX, TALK4MX, TALK7X, TALKHDX, TALKHQX, TALKMSX (they also show up in the Frames tab). A TalkBox (ctor 0x5A5B0: x, y(+0x22), start, end, speed, done-flag ptr, wait) draws frame start + t/speed of its set (bubble outline + glyphs typed so far) at the 320x200 screen position (x, y) until `end`, then blinks a prompt (frames 0x264/0x265) and waits for a button. Port: MAPBOSS1 plays the 20 BossStage1Control lines (TALK1X 0..352) before the fight, ATTACK finishes typing / goes to the next bubble, the game is frozen meanwhile. Other call sites (Control2Boss3 TALK3?, Control1Stage7 TALK7X 770-790, OckStageControl, OckStageEndControl, HintMan TALK1X 480-699, HintVideo, HintDenser) are decoded in the log but not wired: see the call-site list in docs/DIALOGS.md.
- v4.61: dialogs also for MAPOCK (OckStageControl, TALKHQX 0-177, before the fight) and after Ock dies (OckStageEndControl, TALKHQX 192-283; the arena then restarts as before). Set identification by rendering frames: TALK7X = stage 7 vent talk, TALKHQX = Ock, TALK3X = Boss3, TALK4MX 1068 = HintDenser, TALK1X 699 = HintMan.
- v4.62: Boss 3 corridor dialogs (Control2Boss3, TALK3X 0-70) start when the player passes x 1450 (exe: camera x > 1200 then scripted walk to x 1502). Stage 7 vent cutscene (Control1Stage7: camera 1610..1706, scripted walks to (1738,898)/(1718,876)) not ported.
- v4.62b: Stage 7 vent dialog (TALK7X 770-781, 783-790; box positions from Control1Stage7 args, which of the 2 position variants depends on a P1/P2 flag - guessed) starts when player x is 1700..1800 in MAP007 (exe: camera x 1610..1706 then scripted walk to (1738,898)). Scripted walk/camera not ported.
- v4.64: Hint NPC dialogs (HintMan MAP001 TALK1X 480-699, HintVideo MAP002 TALK2X 200-300, HintDenser MAP004 TALK4MX 800-1068; positions/speeds from the TalkBox ctor calls). Start when the player is within 80x100 of the NPC spawn (guess; exe uses its own state machine/camera lock). Frames 940-952 of Denser have no call site and are skipped.
- v4.65: Trash1 paper scraps (stages MAP000/MAP001, 67 spawns): static settled state only, frame variant*430 + (t/4)%14, flip flag; ctor args in Data/_trash.json, set TRASH exported with tools/export_back.py (TRASH.NFS/PSP, STAGE1.PAL) -> ship game4.pack. Falling-from-air state and FAN wind (scanWind) not ported.
- v4.68: MAPBOSS3: the corridor is split at x 1248 by a solid floor line (value 999), so the Roach run could not pass it. Now (Control2Boss3) when the player passes x 1225 the player is auto-walked through the line to (1502,188) (ignoring the wall), then the TalkBox dialog starts. The wall line stays solid for normal walking (guess: exe scripted walk ignores it).
- v4.69: FIX stage mode floor lookup: MAP001 looked for FLOOR001.DAT (files are FLOOR1.DAT) so every non-boss stage silently fell back to the flat arena. Now MAPnnn -> FLOOR<n>. Stage mode (map, walls, spawns) for MAP000-MAP007 is therefore used in Arena for the first time - expect new problems.
- v4.70: Boss 3 fans: push no longer sums over the three Coolers (max instead of sum) so walking (2.5 px/tick) can still reach them; guess.
- v4.71: stage-mode chasms. Analysis of FLOOR*.DAT reachability from each start gate: with plain walkable() the start area of MAP001 (799 of ~36k cells) and MAP004 (751) is sealed by pits (floor value 1) 40-50 px wide; the exe crosses them with its height model (actors store floor heights at 3 sample points +0x68/+0x6a/+0x6c, canMove needs z+6 >= each; canFall/canStandGround) and jumping/elevators, which the port lacks. FloorMap.bridgeGap = 48: a pit cell with real floor on both sides within 48 px counts as walkable (MAP000-007 only). Result: MAP001 799 -> ~24k cells, MAP002 10.8k -> 31.8k, all key spawns reachable except 2 Tracer1/2 Disc1. MAP004 start is still sealed (north edge value 1999 = probably an event-controlled barrier, 4-5 Control*Stage4 events) -> not solved. Exe rule for later: canMove (0x17E80) = z+6 >= floor height at (x-half, x, x+half) (half = +0x7B).
- v4.72: Arena sound effects (new Sfx.swift, SFX toggle next to Debug). Mapping is a GUESS from the file names (Resources/Audio, 38 FLAC; the exe's sound ids are not mapped): enemy kill ENEMYDIE, player hurt HITH, player death DIE1P, pickup PICKITEM (1UP LEVELUP), bomb/mine throw BOMBTHR1, rocket ROCKET, blast EXPLODE. No BGM exists in the resources.
- v4.73: SFX use AVAudioSession .playback + mixWithOthers so they play with the silent switch on (volume buttons control the level).
- v4.74: melee hit sound on a connecting hit that does not kill: HITS (dmg<8) / HITM (<16) / HITB (guess from file names).

## v4.75 — 기본 점프 (z 모델 1단계)
- EXE 근거: A_Jump/A_JumpFall 계열이 데이터 테이블을 사용 — z 증감 `DS 0x4408`(32틱, 0,0,5,4,6,6,3,5,2,4,2,2,2,3,0,4,0,0,-4,0,-3,-2,-2,-2,-4,-2,-5,-3,-6,-6,-4,-5; 합계 정점 48px, 착지 시 0), 스프라이트 `DS 0x43e8`(148→158→150). 낙하(A_Fall)는 `0x44b8` = -1,-2,-3… 가속. z+6 ≥ 바닥 높이 규칙은 기존 문서 참조.
- 구현: JUMP 버튼, 정지/이동 중 점프(idle 상태에서만), 공중에서는 구덩이 칸(값 1) 통과 가능, 벽/마커는 그대로 막힘.
- 추측: 착지 지점이 구덩이/벽이면 도약 전 위치로 복귀(EXE는 추락 처리), 피격 시 점프 취소, 점프 중 공격 불가, 효과음 JUMPS1, 다른 캐릭터 점프 프레임(148–158은 CPULV1X 기준).
- 미구현: 바닥 높이 차(계단/플랫폼 위 착지), 추락 데미지, 점프 공격(A_JumpAttack), JumpShoes 아이템 조건(A_Jump 는 JumpShoestime과 무관해 보이나 미확인).

## v4.76 — Stage 4 시작방 탈출
- 분석(FLOOR4.DAT flood fill): 시작 게이트(54,2336)의 방은 폭 96px 구덩이로 둘러싸여 있고 1999 벽을 열어도 막힘(855칸). bridgeGap 48/64/80 → 751칸 그대로, 100 → 33,827칸 + BigRock(560,1168) 도달, 128 → 36,289칸. CaveGate(744,864)는 아직 미도달.
- 적용: MAP004 만 bridgeGap 100 (추측: 원작은 SunkBlock/점프로 건넘). 점프 중 수평 속도 ×1.3 (추측, 80→104px 도달).
- 미해결: CaveGate 도달 경로, SunkBlock 실제 구현.

### v4.76b — CaveGate 정정
- 위 "CaveGate 미도달"은 오판: bridgeGap 100 flood fill 에서 게이트(744,864) 바로 아래(y≥872)까지 닿음. 게이트 칸 자체는 1999 알코브(6~10칸 폭).
- CaveGate(ct 0x395f0 / process 0x39650) 는 상태기계: 1(열림 대기, 0x39ab0 조건) → 2(대기, 60틱 카운트) → 3/4(플로어에 값 +0x2a 를 써서 통로 개방, 플레이어 2명 위치 확인) → 5… 이후 NextStage 8. 즉 문을 열고 들어가는 동굴 출구이며, 포팅하려면 trigger 조건(0x39ab0)과 NextStage 8 의 목적지 확인이 필요 (미해결).

## v4.77 — CaveGate → Boss 3
- EXE: 0x39ab0 = 플레이어가 게이트 박스 안(x ∈ (gx, gx+40), 맵 y ∈ (gy+16+7.., gy+16+16) 즉 887–896, 공중 아님)에 서 있는지. 60틱 유지 → 바닥 개방 → NextStage 8 = loadBoss3Stage. 보스 3 종료 후 Stage 4 (StartPoint 3)로 복귀.
- 포팅: MAP004 에서 x 744–784, 맵 y 880–900 에 60틱 서 있으면 MAPBOSS3. 보스 3 클리어 후 MAP004 의 (764, 900) 에 도착(추측: StartPoint 3 좌표 미확인).
- 미구현: 문 열림 연출/바닥 쓰기, 2P 조건.

## v4.78 — SpecialKey (MAP004 바위)
- EXE: SpecialKey ctor 0x54be0 — 키 종류 0x33, 플레이어 데이터(+0xa0) 의 checkKey(0x33) 값 0..4 에 따라 프레임 시작 0x60b/0x5fd/0x5d3/0x5e1/0x5ef(개수 1/13) 선택. (정정: 처음에 적은 setKey/checkKey 는 키보드 입력 함수라 열쇠와 무관.) 열쇠 단계는 0x88d60 = ItemSelectScreen::getNumberKey(0x33) — 캐릭터/아이템 선택 화면에서 고른 아이템 0x33 의 개수(0..4)이며 addPlayerCPU/FAN 이 같은 값을 읽음. 즉 SpecialKey 는 선택 화면 보유 수량에 따라 모양/종류가 달라지는 특수 아이템. 소비처는 미확인.
- 스프라이트: 프레임 번호(~1500대)가 ITEM17(622프레임)에 없음 → 어느 세트인지 미확인.
- 포팅: MAP004 의 BigRock 를 부수면 specialKey += 1 을 즉시 부여, HUD "KEYn" 표시 (추측: 원작은 바위 → 아이템 드롭 → 습득). 소비처 없음.

## v4.79 — TelephoneCard
- EXE: TelephoneCard ctor 0x55130 / process 0x55220: 종류 0x34/0x35/0x36 → 프레임 0x143/0x15c/0x175 (+ (t/4)%24, 세트 ITEM17 의 323/348/373 부터 24프레임), 접촉 시 0x88cf0 (ItemSelectScreen 보유 수량 += 수량) 호출 후 사라짐. 즉 선택 화면에서 쓰는 수집 아이템(SpecialKey 0x33 과 같은 계열). MAP004 (1164,2226) 에 종류 0x34 한 장, SpecialKey 는 MAP001 (870,1010), MAP002 (1566,1300), MAP004 바위에도 있음.
- 포팅: 카드 습득 시 HUD "CARDn" (소비처 없음). SpecialKey 필드 스폰은 스프라이트 세트 미확인으로 보류.

## v4.80 — 바닥 높이 모델 (옵션 "Heights", 기본 꺼짐)
- 분석(FLOOR*.DAT, 시작 게이트에서 flood fill, 높이 상승 한도별 도달 칸 수): MAP000 6208(제한 없음)/5873(step≤6)/6208(점프 54), MAP001 803/660/660, MAP002 10778/1118/10244, MAP003 22019/18981/21359, MAP004 751/583/599, MAP007 26309/8103/8685. → 높이를 적용하면 MAP002 는 점프로 대부분 열리지만 MAP007/MAP001 은 엘리베이터·SunkBlock 없이 막히므로 기본은 끔.
- EXE 규칙: 이동은 z+6 ≥ 바닥 높이, 낙하는 DS 0x44b8 (-1,-2,-3…/틱), 점프 DS 0x4408 (±48 px). 표시 y 는 평면 y 그대로 두고 점프/낙하분(z−바닥)만 위로 올림 — 배경이 높이를 이미 포함해서 그려져 있기 때문(스폰 z 필드는 바닥 높이와 단순 비례하지 않음, 확인 안 됨).
- 구현: zAbs, 가장자리에서 낙하, 점프 중 더 높은 칸으로 이동 후 하강 시 그 높이에 착지, 구덩이(값 1)는 공중에서만 통과, 구덩이에 40틱 넘게 떨어지면 도약 지점 복귀(추측), 피격 시 점프 취소.
- 수정: 점프/낙하 중에는 공격 불가 (이전에는 공중 공격 시 점프가 멈추는 문제).
- 적/아이템/보스는 아직 높이 무시.

## v4.81 — Elevator (Heights 모드)
- EXE (ctor 0x59EC0 / process 0x59F20 / IsIn 0x5A200 / changeBlockHeight 0x5A240): 스택 인자 = (lo, hi, 프레임, 주기), 생성자 인자 순서가 정방향임을 FLOOR 값으로 확인 (MAP001 (448,1080): 바닥 344 ≈ lo 342, hi 382 = +40). 높이 h 는 lo→hi→lo 로 `주기` 틱마다 ±1 (보통 1틱), 화면 안(카메라 x −80…+340)에 있을 때만 동작. 박스 = x..x+56, y..y+24 (IsIn). 플레이어 z == h 이고 x, x±8 중 하나가 박스 안이면 같은 양만큼 함께 이동. 박스 내부 바닥 칸은 매 틱 현재 h 로 덮어씀.
- 데이터: Data/_elevators.json (MAP001 2개, MAP002 2개, MAP007 18개; MAP007 은 y 인자가 z 인자와 같은 값).
- 포팅: FloorMap.overrides 로 박스 높이 덮어쓰기, Heights 켠 때만 탑승 이동. 스프라이트(프레임 29/44/57 — 전역 프레임표 미해독)는 없음: 배경 그림에 발판이 정적으로 그려져 있을 것으로 추정(미확인).
- 미구현: KeyDisk/화살표 이후에만 움직이는 조건(MAP001 퀘스트 — 지금은 항상 움직임), 적/아이템 탑승.

## v4.82 — SunkBlock (Heights 모드)
- EXE (ctor 0xC5A20 / process 0xC5A70): 스택 인자 = (lo, hi, 프레임, 초기높이; 0이면 hi). FLOOR4 로 확인: 블록 위치의 바닥값이 hi (552,2048 → 605, 1136,2216 → 396, 320,1752 → 668). 높이 h 는 플레이어가 위에 서 있으면(z == h, x/x±8 박스 안) 틱당 -1 (lo 까지, 플레이어도 같이 -1), 아니면 +1 (hi 까지). 화면 x −80…+400 안에서만 동작.
- 블록 모양: FLOOR4 에서 8px 칸 기준 가로 7/5/5칸의 팔각 3줄(56×24)로 관측 → 오버라이드 마스크로 사용. 이벤트 블록 (368,1656),(440,1656) 은 초기 h = lo(690)이며 바닥에 구덩이(1)만 있어 마스크로 새로 생김(동작은 추측).
- 데이터 Data/_sunk.json (MAP004 8개, MAP007 3개). 스프라이트 없음(프레임 번호 전역 테이블 미해독). 적/아이템 탑승 미구현. Heights 켠 때만 탑승 반응.

## v4.82b — Heights 모드 도달성 점검 (tools/reach_heights.py)
시작 게이트에서 flood fill (엘리베이터/SunkBlock 은 hi 높이로 가정, 구덩이 건너뛰기 ≤104px). 도달 칸수(4px 격자) / 전체 걷기 가능 칸수:
| 스테이지 | 걷기만(상승≤6) | 점프(상승≤54)+발판 | 전체 | 걷기만 못 가는 게이트 |
|---|---|---|---|---|
| MAP000 | 5873 | 6208 | 37234 | – |
| MAP001 | 660 | 23177 | 36386 | 게이트(62,720) |
| MAP002 | 1118 | 29443 | 32314 | 게이트(726,904) |
| MAP003 | 18981 | 21372 | 22141 | 게이트(2398,864) |
| MAP004 | 583 | 30661 | 33325 | – (CaveGate 포함 도달) |
| MAP006 | 2800 | 16161 | 44086 | – |
| MAP007 | 8107 | 8901 | 39487 | – |
- 점프+발판이면 MAP001~004 의 모든 게이트에 도달. MAP000/006/007 은 전체의 15~40% 만 도달 → 높이가 큰 단차(엘리베이터 이벤트·KeyDisk 조건·적이 여는 문 등)가 더 있음. MAP007 은 Elevator 18개 중 일부가 이벤트로 켜질 가능성.
- 결론: Heights 모드는 MAP001~004 에서 사용 가능, MAP000/006/007 은 기본(꺼짐) 권장. 미해결: 위 3개 스테이지의 추가 승강 수단 조사.

### v4.82c — 도달성 재계산 (엘리베이터를 디딤돌로 취급)
- 보정: 엘리베이터/SunkBlock 은 최저 높이(lo)로 올라탈 수 있으면 진입 가능, 올라탄 뒤에는 hi 높이로 취급. 시작 위치는 face==1 이면 게이트 x−40.
- 결과(점프≤54, 구덩이≤104px): MAP001 23177/36386 (64%), MAP002 31264/32314 (97%), MAP003 21372/22141, MAP004 30661/33325, MAP007 26067/39487 (66%; 이전 8901).
- MAP007 의 엘리베이터 (424,968) lo 446 > 바닥 404: 구덩이 위에서 올라오는 승강기 → 404→446(+42) 으로 올라탄 뒤 582 까지 상승해 580 대 구역으로 연결되는 구조 확인.
- MAP000: 전체의 17% (6208 칸) 에 갇힘. 경계는 높이 차가 아니라 벽(999 마커 314칸, 구덩이 1, 9999) → 높이가 아닌 마커 벽(이벤트로 열리는 장벽?)이 막고 있음. MAP006 도 경계 대부분이 9999/3333/1999 마커 → 마커 해석(이벤트로 열림?)이 다음 과제. 이 둘은 Heights 와 무관하게 평면 모드에서도 같은 영역에 갇히므로, 사용자가 확인한 "Stage 0 색종이 잘 나옴" 범위가 6208칸 안인지 확인 필요.

## v4.83 — 달리기 점프 (MAP000 탈출용)
- 분석: MAP000 시작방(x 2600–3200)은 서쪽에서 폭 약 136px 구덩이(FLOOR0 y≈1092, x 2536–2670)로 끊겨 있음. ExpCondenser/Condens/ConveyerController 는 바닥을 열지 않음(ExpCondenser 는 2735,928 에서 뒷벽 아래 장식 블록; 바닥 쓰기 함수 목록: CaveGate, Elevator류, SunkBlock류, Rock/BigRock/Statue/KeyButton/PlayButton 등).
- EXE: 달리기 점프는 수평 속도 [+0x47] = ±0x300(짧은, 3px/틱) / ±0x400(긴, 4px/틱), 점프 중 이동은 프레임 ≥5 부터. 짧은 달리기 점프 z 테이블(DS 0x4944) 정점 22px, 체공 약 30틱 → ≈80px. 긴 점프의 z 테이블은 로드 데이터([0x7974])라 길이 미확인.
- 구현(추측 포함): 이동 입력을 누른 채 JUMP = 달리기 점프, 수평 4px/틱, 40틱(≈160px, 길이는 추측), 정점 48px 유지. 서 있다 점프는 기존(1.3배, 32틱).

## v4.83b — 마커 값의 정체와 MAP006 분석
- EXE 이동 판정(0x17710): 새 위치 3점의 바닥값 ≤ 액터 z 이어야 이동 가능. 즉 999/1999/3333/9999 는 별도 "마커"가 아니라 액터 z 보다 큰 **높이 값 자체**(= 벽). 9999 는 맵 위/아래 경계, getZHeight 가 범위 밖에 1(좌우)/0x270f(상하)를 돌려줌. 셀에는 높이 외에 속성 바이트가 있음: Spark(+6 & 2), Warp(+6 >> 2 = 워프 번호), Convey(+4…).
- MAP006 스폰: BigRock ×11(부술 수 있는 벽 — 도달성 계산에서는 벽으로 취급되어 면적이 작게 나옴), ControlSpecialOpenDoor, ControlWarp_Megatron, Stage6Control3/4, Snow_*.
- ControlSpecialOpenDoor (ctor 0xF9E50 / process 0xF9ED0): SpecialKey 의 소비처. 상태기계: 1(플레이어들의 위치를 기록) → 2(100틱 대기) → 3(효과음 0x42, 60틱) → 4(플레이어 상태 2, 목표 (303,1550) 로 이동 지시) → 5(30틱 후 전역 플래그 0x7cf5 = 1). 목표 (303,1550) 는 FLOOR6 의 1999 줄(y 1548, x 48–220) 근처 → 열쇠로 여는 문 연출. 문 개방(바닥 쓰기)은 별도 객체가 담당하는 것으로 보임(미확인).
- 결론: MAP006 의 갇힘은 BigRock/문/워프 이벤트에 의한 것. 도달성 스크립트는 이들을 모델링하지 않으므로 MAP006/MAP000 수치는 하한.

## v4.83c — SpecialKey → Special Room (분석)
- playStage6 (0xCB19E): 전역 플래그 0x7cf5 == 1 이면 NextStage = 14 (loadStageSpecial_Event 0x1166d0). 플래그를 켜는 것은 ControlSpecialOpenDoor(state 5, 30틱 후). 즉 Stage 6 의 열쇠 문 → **스페셜 룸**. (Stage 3 의 ControlEvent3OpenDoor 도 같은 플래그를 씀 → Stage3 Event 로 이어지는 같은 구조.)
- 스페셜 룸 스테이지: 리소스 MAPSPCL / FLOORSP 존재, 객체는 ControlSpecialRoomEvent 하나 + ItemSelectScreen(process/process2/show), 플레이어 HUD(heat gauge, energy bar, gem 레벨). SpecialKey(0x33)·TelephoneCard(0x34–0x36) 가 쓰이는 ItemSelectScreen 의 보유 수량(getNumberKey/add 0x88cf0)과 같은 계열 → 카드/열쇠를 쓰는 상점/아이템 선택 방으로 추정(추측).
- SpecialRoom 종료 시 NextStage 10 (Stage 6) 으로 복귀.
- 다음 작업 후보: ControlSpecialRoomEvent 와 ItemSelectScreen 해독 → MAPSPCL 에 진입/복귀 구현. 현재 데이터(_spawns/_gates)에는 MAPSPCL 항목이 없음.

## v4.84 — 대화 재생 초기화 / 스페셜 룸 이벤트 규모
- 메뉴에서 스테이지를 직접 고르면(pickStage) dlgSeen 을 비우고 게이트 도착 코드를 0 으로 초기화 → 같은 앱 세션에서도 대화를 다시 볼 수 있음. 게이트/보스 이동은 기존대로 유지(대화 1회).
- ControlSpecialRoomEvent (ctor 0x116E40, process 0x116ED0–0x118330, 약 5 KB): 2인 플레이어 전제의 12상태 연출(상태 1–7, 10–12). 1P/2P 활성 플래그 0x7a89/0x7a8a 에 따라 분기, 상태 2 에서 두 플레이어를 (210,220)/(120,220) 로 이동, 상태 3 에서 프레임 카운트로 대기, 상태 4 이후 setSpecialRoomPalette 로 팔레트 전환. 대사/그래픽 구조 미해독 → 별도 큰 작업으로 보류.

## v4.85 — 구덩이 낙하 (Heights 모드)
- 문제: v4.80 에서 구덩이(바닥값 1)는 공중에서만 통과 가능하고 걸어서는 투명 벽이라 "안 떨어짐".
- EXE: 이동 판정은 바닥값 ≤ z 이므로 값 1 은 통과, 이후 canFall(z−6 > 바닥) 로 낙하 시작. 포팅: Heights ON 에서 구덩이 칸에 걸어 들어가면 낙하(-1,-2,-3…/틱), 스프라이트가 아래로 가라앉고, 40틱 후 마지막으로 서 있던 단단한 바닥으로 복귀(추측: EXE 의 추락 처리—피해/목숨 감소 여부 미확인, 피해 없음).
- Heights OFF 에서는 변경 없음(48px 이하 틈은 자동 다리).

## v4.86
- UI: Glove x2 / Debug / Heights / SFX toggles now use `.toggleStyle(.button)` (a lit button = ON) so each switch sits with its own name; the old switch-right-of-label layout was confusing (Debug ON was mistaken for Heights ON).
- Verified by user: v4.85 pit falling works with Heights ON.

## v4.87 (analysis only) — ControlSpecialRoomEvent / Special Event stage
EXE-derived:
- `ControlSpecialRoomEvent::process` (0x116ed0..0x118330) is a 16-state scripted sequence (state byte at +0x20, sub-state +0x22, timer +0x10, script index +0x23). 1P/2P presence flags are 0x7a89/0x7a8a; player objects 0x7a68/0x7a6c (their +0x42 is set to 1/2 = cutscene lock). Players are placed at (0xd2,0xdc) and (0x78,0xdc) in state 2.
- States 1-4 gather the players, 5-8 run a timeline whose script index +0x23 steps through values 0x0c,0x18,0x27,0x31,0x43,0x4e,0x53,0xd4,0xe3,0xed,0xff,0x37,0x104,0x138,0x147,0x151,... (calls 0x120e0/0x120d0 are dialog/anim helpers, still undecoded). State 9 flashes the room palette: `setSpecialRoomPalette(50 + t/2)` for t<100 (0x13490), ends after t>0x96. States 10/11/12 are the 2P/1P-only variants of the closing dialog (cmp 0x8c / 0x126 / 0x170 ticks). State 13 locks players again, 14 waits 100 ticks, 15 fades for 98 ticks (0x124d0 / 0x12510), 16 finishes.
- On finish it sets `0x8d38=1`, `0x7bb1=1`, `0x7bb2=0` and returns 0. `playStageSpecial_Event` then sets next-stage code `[0x7ab8]=0xa` (Stage 6 / MAP006) when 0x8d38==1 (matches the earlier "returns to Stage 6").
- `0x7bb1` is READ by every `PlayerCPU/FANLevel1..4::A_LevelUpStart` (and cleared elsewhere), so the special room is a LEVEL-UP ceremony: after the event the player starts the level-up animation/transition. `0x7bb2` is initialised by ControlSpecialOpenDoor's ctor.
Guess / not done: exact dialog text per script index, what each Level class switches to in A_LevelUpStart, MAPSPCL/FLOORSP spawn data. Not ported (no data); Arena unchanged.
Next candidate: decode A_LevelUpStart (Level1) to see what the flag triggers, then add a "level up" step after the key door.

## v4.88 (analysis only) — A_LevelUpStart
EXE-derived (PlayerCPU/FANLevel1..5, all identical in structure):
- `A_LevelUpStart` is the level-up animation state: it sets 0x7a88=1, runs a counter at +0x12e (it ends at 0x99 then continues until the effect timeline is over), spawns `EffectLevelUpLetter`, `EffectLevelUpGem` and a burst of 8x `EffectEnemyDie`, and plays two sounds chosen by flag 0x7bb1 (set: SFX group 0x19/0x13/0x7, clear: 0x17/0xb).
- At the end it replaces the player object with a NEW player class: if `0x7bb1==1` → next level class (Level1→Level2→Level3→Level4→Level5); otherwise → `LevelSp` (the "Sp" form). Level5 can only go to Sp. The new object is built with the old one's position/state (x,y,z, facing, hp field, 0xc8, ItemSelectScreen pointer).
- Therefore: the Stage-6 special room (ControlSpecialRoomEvent sets 0x7bb1=1) = "promote to the next normal Level", while a level-up without that flag makes the Sp form.
Not yet known: who starts A_LevelUpStart in normal play (gem/exp threshold?) and the exact meaning of 0x7bb1 in that case.
Implementation idea (not done): after the key-door event, play level-up effect and switch Arena's level picker to level+1 (Lv5 → Sp).

## v4.89 (analysis only) — who starts the level-up
EXE-derived:
- `A_PickUpGem` (PlayerCPU 0x6bcc0 / PlayerFAN 0x76040) runs ~34 ticks (counter +0x132, ends when counter/2 > 16), then sets player state byte +0x42=1, action id `[+0x128]=0x2e`, clears +0x40 and the action timer +0x12e, and sets +0x129=1. The value 0x2e is written ONLY by these two functions (no code compares +0x128 with immediates; actions are dispatched through a table).
- `CPU_LevelUpStart/FAN_LevelUpStart` (0x63710/0x63c10) just call vtable slot +0x34 on the player (0x7a68); nothing in the code calls these wrappers (they appear only in the debug-symbol table), so the real trigger is the action id route above.
- `Gemstatus` (0x574d0, setMaxGem 0x57510) and the `Gem` item (0x4f670) belong to this chain: picking up a Gem leads into the level-up state.
Interpretation (GUESS, not proven): a normal Gem pick-up starts A_LevelUpStart with 0x7bb1==0 → player becomes the `LevelSp` ("Sp") form; the Stage-6 special room sets 0x7bb1=1 → player becomes the next normal Level (1→2→3→4→5). Still unverified: that action id 0x2e is exactly LevelUpStart, the Gem drop conditions, and how long Sp lasts.
Not implemented in Arena (needs the action-table decode to be sure).

## v4.90 (analysis only) — CORRECTION of v4.89
EXE-derived:
- Player byte `+0x42` is the CURRENT state id and `+0x128` is the PREVIOUS action id (e.g. `A_Stand` compares +0x128 with 0x1e/0x1f = run-left/right to allow a quick re-run; `A_PickUpGem` ends with +0x42=1 (Stand) and +0x128=0x2e = "previous action was PickUpGem").
- So `0x2e` is the PickUpGem action id itself, NOT LevelUpStart, and a Gem pick-up simply returns to Stand. The v4.89 guess "Gem pick-up starts the level-up" is NOT supported; treat it as wrong.
- State dispatch in `PlayerCPU::process` is `call [state*4 + DS:0x7fac]` (0x5dfb2); that table is filled at run time (it is not in obj2.bin, whose size is only 0x7000), so the state-id → function mapping (and the id of LevelUpStart) is still unknown. The immediates written to 0x7fb0/0x7fb4/0x8168/0x816c by StageGate/CaveGate/ControlSpecialRoomEvent (0x537f0/0x537e0/0x53cf0/0x53ce0 ...) are not state handlers but frame/animation pointers (cutscene poses for player 1/2).
- Still true from v4.88: A_LevelUpStart ends by building the next Level class when 0x7bb1==1, otherwise LevelSp; the special room sets 0x7bb1=1.
Open: who sets the state to LevelUpStart in normal play; find the run-time initialiser of the table at DS:0x7fac (look for stores via registers, e.g. `mov [reg+disp],imm` in a Player/Game init function).

## v4.91 (analysis only) — gem-based level-up (SOLVED trigger), corrects v4.89/4.90
EXE-derived (high confidence):
- Player state table: `PlayerCPU::process` calls `[state*4 + DS:0x7fac]`; `initCurStateFuncPTR` (0x63dc0) fills it with CODE OFFSETS (add 0x10000 for the VA) of the `CPU_*` wrapper functions (FAN uses the copy at DS:0x8160). Checks: state 0x2e -> 0x636f0 = `CPU_PickUpGem`; state 0x3f -> 0x63710 = `CPU_LevelUpStart`; state 0x40 -> 0x63720 = `CPU_LevelUpEnd`. (So v4.89's "0x2e = level-up" was wrong: 0x2e is PickUpGem; LevelUpStart is state 0x3f.)
- Player fields: +0x53 = collected gem count, +0x84 = gems needed for the next level, +0x88 = level index, +0x9a = a gauge that every gem lowers by 10, +0x3a = score.
- `Gem::process` on pickup (gem kind at +0x38): kind0 +1 gem (+3 score), kind1 +2 (+4), kind2 +3 (+5), kind4 +4 (+6); kind5 = special (despawn path). Each pickup also does `+0x9a -= 10`.
- `PlayerCPU/FAN::process` (0x5e2fd..0x5e344): when gems (+0x53) >= needed (+0x84) it sets state 0x3f (LevelUpStart), gems=0, timer reset, +0x35=4, 0x7a88=1. In 2P it waits while player 2 is already in state 0x3f.
- Needed gems per level (`initLevel`, CPU and FAN identical): Lv1 50, Lv2 130, Lv3 280, Lv4 500, Lv5 and Sp 100000 (= never). `Player::GemProcessShow` zeroes the gem count when level index >= 5.
- `ControlSpecialRoomEvent` also forces state 0x3f at 0x117ae3 / 0x117c05 (the level-up in the special room).
Not settled (needs runtime or more reading): the exact meaning of the global byte 0x7bb1. A_LevelUpStart builds Level N+1 only if it is 1, else LevelSp; it is written ONLY by ControlSpecialRoomEvent (0 each tick of state 2, 1 at the very end), and it sits in a block of story flags 0x7bae..0x7bb3 (0x7bb3 = Boss4Event2 done -> showEnding). Two readings: (a) 0x7bb1 is the "special room done" flag and the special-room level-up itself gives Sp; (b) the value is 1 during ordinary play by an initialiser I did not find. Do not port the Sp/next-level choice until resolved.
Safe to port next: gem pickups with weights 1/2/3/4 and the 50/130/280/500 thresholds (Arena level picker already has Lv1..5/Sp classes); needs gem spawn/drop data (Gem::ct args, which enemies/containers drop gems) first.

## v4.92 (analysis only) — drops: random item vs gems (`processItemCreate`, 0x4e920)
EXE-derived:
- Called when an enemy dies as `processItemCreate(x, y, g)` where `g` is the enemy's own gem value (field +0x53 set in its constructor); Stage6Control1 passes a constant 4.
- Gate: `rand() % 100 < DS[0x6bd0]`; `main` initialises DS[0x6bd0] = 0x21 = 33. Pass (33%) -> random item cascade; fail (67%) -> gems.
- Item cascade, r = rand() & 0x7f (0..127), buckets by upper bound: <2, <9, <0x1e (ItemDrink), <0x2f (ItemDrink), <0x43, <0x57, <0x62, <0x6d, <0x78, else. Sizes 2/7/21/17/20/20/11/11/11/8 of 128. Only the two ItemDrink buckets are identified by name; the other classes are known only by vtable (0x47070, 0x47090, 0x46ff0, 0x47000, 0x47030, 0x46fd0 ...) and are not yet named.
- Gem branch: `g < 5` -> one Gem of value g at (x,y). `g >= 5` -> one value-4 Gem at (x,y) plus (g-4) value-1 Gems placed at the first valid of 8 small offsets (DS 0x4220/0x4228: (-5,4) (3,5) (-3,-4) (5,3) (-2,-1) (2,1) (1,-5) (-1,3)), skipping offsets whose floor height is outside +-6 of the drop height; `g >= 8` -> value-4 Gems at all valid offsets instead. Gem ctor argument 1/2/3/4 = value +1/+2/+3/+4 (arg 10 = special type 5).
- Gem values per enemy ctor: Disc1 1; Bolt1, Condens, Tracer1, WalkBomb 2; Monitor, Roach, Snow 3; Key2, Nut1 4; Piano 5; Motor 6 (some variant 4); Mouse 7; Chip1, Chip2, Enter 8; Trans1 2/4/3 by variant.
- Pickup rule (v4.91): player gems += value; level up at 50/130/280/500 gems for Lv1..4.
Not done: Gem sprites (global frame table still undecoded), item class names, Gem lifetime/float motion (Gem::process uses tables at DS 0x3eca/0x3f6a/0x400a: rise/bob offsets, pickup allowed after 8 ticks). Arena unchanged.

## v4.93 — gems, pickup and gem-based level-up in Arena
Ported from the exe (see v4.91/v4.92): enemy death -> `dropGems` (67% gems, 33% would be the random item cascade, which is NOT ported so nothing drops), gem value per enemy kind (table above; unknown arena kinds default to 2, Trans1 3 = guesses), g<5 one gem of value g, g>=5 one value-4 gem plus (g-4) value-1 gems at the 8 tiny offsets, g>=8 value-4 gems at all valid offsets. Pickup after 8 ticks, +value gems, and each pickup lowers the fatigue gauge by 10 (`heatPending -= 10`, exe +0x9a). When gems >= need (Lv1 50, Lv2 130, Lv3 280, Lv4 500) the level goes up by one (Lv5/Sp never), gems reset to 0, HP is kept (clamped to the new max), HUD shows `GEM n/need`, the level picker follows.
Guesses: gem sprite (coloured disc, radius 2+value; real frames unknown), level-up animation (only 2 s invulnerability + LEVELUP sfx; the exe locks the player in state 0x3f for ~0x99+ ticks with Letter/Gem/EnemyDie effects), next-level vs Sp (0x7bb1 unresolved: normal play assumed to go to the next level), no gem despawn timer, no float/bob motion beyond a 1px blink.
Not built (no Swift toolchain here; CI compiles). Files: ArenaScene.swift, ArenaView.swift.

## v4.94 — random item drops (cascade fully identified)
EXE-derived: the 33% branch of `processItemCreate` picks r = rand & 0x7f and builds, by upper bound: <2 ItemEnergy3, <9 ItemEnergy1, <0x1e ItemDrink (ctor value -0x50), <0x2f ItemDrink (ctor value +0x50), <0x43 ItemBomb, <0x57 ItemMine1, <0x62 ItemPowerGlove1, <0x6d ItemSpeedGlove1, <0x78 ItemRocketPunch, else ItemRoller1 (classes read from the vtable pointer each branch installs: 0x47070/0x47090/0x47060/0x46ff0/0x47000/0x47030/0x47020/0x46fd0/0x46fb0). Probabilities /128: 2, 7, 21, 17, 20, 20, 11, 11, 11, 8.
Arena: `dropRandomItem` implements the table (Energy 50/25% heal, Drink -80 heat, the +0x50 Drink as "ItemDrinkHot" +80 heat with the normal Drink sprite (guess: its real frame unknown), Bomb/Mine/RocketPunch x1 (amount guessed), PowerGlove (skipped when already owned - guess), SpeedGlove/Roller +speed). Flat arena and boss rooms now also step items so drops can be picked up; reset clears them.
Pending guesses: amounts per Bomb/Mine/Rocket drop, the sign meaning of the +0x50 Drink.

## v4.95 (analysis only) — 0x7bb1 re-checked statically
EXE-derived, all verified:
- The two constructors in `A_LevelUpStart` really are `PlayerCPULevel(N+1)` (0x57ce0 for Level1; its body calls `initLevel:PlayerCPULevel2`) and `PlayerCPULevelSp` (0x104580, calls `initLevel:PlayerCPULevelSp`). `0x7bb1 == 1` -> Level N+1, anything else -> Sp. Level5's function can only build Sp.
- 0x7bb1 lives in BSS (obj2.bin ends at 0x7000), so it starts as 0. Its ONLY writers in the whole exe are `ControlSpecialRoomEvent`: state 2 stores 0 every tick, state 16 (the very last state, ~490+ ticks after the room forces state 0x3f) stores 1. Its only readers are the 8 `A_LevelUpStart` functions (+ the Sp-less Level5). No block-clear/initialiser touches the neighbouring story flags 0x7bae..0x7bb3.
- Consequence if nothing runtime-only intervenes: a gem level-up in normal play (flag 0) would build the Sp form, and the special-room level-up also builds Sp (it finishes before the flag becomes 1); Level N+1 would be reachable only after one special room has completed. That contradicts the 130/280/500 gem thresholds of Levels 2-4 (they would never be used) so either those classes are entered some other way (e.g. a level chosen at game start / saved game via `Player::setLoadData`, which stores +0x53) or a runtime path I cannot see statically sets the flag.
- Arena keeps "gems -> next level" (the only reading that uses all thresholds); treat Sp as unresolved.
Next possibilities: decode `Player::setLoadData` / the title-menu level selection to see how Level2..5 are normally entered; check ItemSelectScreen's use of 0x7bb0 area.

## v4.96 (analysis only) — how Level 2..5 are entered
EXE-derived:
- `PlayerCPULevel2/3/4/5` constructors are called from exactly one place each: the `A_LevelUpStart` of the previous level (the `0x7bb1 == 1` branch). `PlayerCPULevelSp` is called from the 5 `A_LevelUpStart` functions (the `!= 1` branch). No title/continue code builds Level2+ directly.
- `Player::setLoadData` (0x17b10, called only by `playLoadScreen1P/2P`) writes level index +0x88 (dl), gem count +0x53, +0x36, then re-adds 6 inventory items (`addItem`) and the keys (`addKey`, skipping value 0x32) from the saved record; it does not create a different Level class. The level index shown by `Gemstatus::LevelShow` is that byte.
- Symbol sizes around `SpecialStageOver` (0x18d38..0x1b9d0) are wrong: that range is Enemy code, so its +0x88 stores belong to an Enemy field, not the player's level.
Conclusion: statically, a permanent Level 2+ only appears if 0x7bb1 is 1 at level-up time; the only code that sets it is the end of ControlSpecialRoomEvent. Either (a) the very first level-up of a run must be done through the special room, or (b) a runtime path outside the code I can see sets the byte. Arena keeps gems -> next level.

## v4.97 — gem lifetime (Gem::process decoded)
EXE-derived (`Gem::process` 0x4f770, state byte +0x23 dispatched through a code-segment jump table at CS:0x3f734):
- Ctor (0x4f670): z argument 0 -> state 0xb (placed on the floor, z = getZHeight), otherwise state 0xf (falling from z). Gem value 1/2/3/4/10 -> kind +0x38 = 0/1/2/4/5. Frame = anim table DS:0x3e2a[(timer % 0x50)] (10 frames x 8 ticks over 80 ticks, base 319..328) + kind*10.
- State 0xf/0x11/0x12: fall with gravity (+2 per tick on the speed +0x2c), on landing the speed is halved and it bounces (several decaying bounces, then state 0xb).
- State 0xb (rest): timer +0x2c counts up to 0x50 = 80 ticks while the x/y wobble tables (DS 0x3f6a / 0x400a) move it by 1 px; pickup is allowed when the timer > 7. At 80 it goes to state 0xc.
- State 0xc (break): 22 ticks (0x16) of the break animation (frame table DS 0x40aa, x/y motion tables 0x40da/0x410a over 24 steps, alternating frames 0x10b/0x10c every 2 ticks), then the gem is deleted. So an uncollected gem lives ~80 + 22 ticks.
Arena: gems now disappear after 102 ticks (flicker from tick 80, still pickable while flickering = guess). Falling bounce and the exact break motion are not drawn (ground drops only, as processItemCreate uses z = 0).
Files: ArenaScene.swift, docs.

## v4.98 — level-up animation (A_LevelUpStart timeline)
EXE-derived (PlayerCPULevel1::A_LevelUpStart 0x4b150, all levels share it): state timer +0x43 (ticks since entering state 0x3f) and a second counter +0x12e. At tick 0 the palette/fade helpers run (0x7eda0 / 0x86050 / 0x85f40 / 0x85fb0). Tick 20: `EffectLevelUpLetter(x, y)` and `EffectLevelUpGem`. After tick 35: every 6 ticks (48-tick cycle, offsets 0x12,0x18,0x1e,0x24,0x2a,6,0xc) one `EffectEnemyDie` is spawned around the player. When +0x12e reaches 0x99/0x9a (153/154) the closing sounds/palette calls run and the player object is replaced by the next class (Level N+1 if 0x7bb1==1, else Sp), so the whole level-up lasts ~154 ticks (~5 s at 30 fps), during which the player is locked (state 0x3f).
Arena: when gems reach the need and the player is idle on the ground, controls lock for 154 ticks (attack/jump/bomb/mine ignored, movement frozen, 2-tick rolling invulnerability = guess), a bouncing "LEVEL UP!" label appears at tick 20, an expanding yellow ring every 6 ticks after tick 35 (8 directions) plays the ENEMYDIE sound, and the level changes at tick 154. Effect sprites are placeholders (real Letter/Gem/EnemyDie frames not wired here); enemies keep moving during the lock (exe behaviour unknown).

## v4.99 — level-up bursts use the extracted effect clip
Resources/Effects has no LevelUpLetter / LevelUpGem clip (they are not in the extracted set; the "LEVEL UP!" text and ring stay placeholders), but it does have `DieEffectSmall` (8 frames) which is the best available stand-in for `EffectEnemyDie`. Arena got a small `playFX(name, at:)` helper (one-shot clip with its own frame times, from `Library.effects()`), and the 8 burst effects of the level-up animation now play that clip (falling back to the old ring if the clip is missing). Guess: that DieEffectSmall is the clip EffectEnemyDie plays.
Open: identify the EffectLevelUpLetter / LevelUpGem frames (global frame table), use playFX for pickups (Item_Bonus?) and other Arena effects (explosions currently drawn by the existing code).

## v4.100 — Stage 6 key door -> special room -> level up -> back
Ported chain (exe: ControlSpecialOpenDoor 0xF9ED0 -> flag 0x7cf5 -> NextStage 14 `loadStageSpecial_Event` -> ControlSpecialRoomEvent 0x116ed0 -> NextStage 10):
- MAP006: with a SpecialKey (MAP004 rock, v4.78) standing within (303,1550) +-40/30 starts the door sequence: key consumed, controls locked, 100-tick wait, sound (placeholder LEVELUP; exe plays sound 0x42), 90 more ticks (60 sound + 30 walk in the exe), then `MAPSPCL` (MAPSPCL.png 336x240 + FLOORSP.DAT, camera centred because the map is smaller than the view).
- MAPSPCL: player 1 starts at (210,220) (exe state 2: 0xd2,0xdc). Timeline (our compression): 60-tick fade in, ~100-tick wait where the exe runs the gather/dialog states (dialog text NOT ported), tick 160 level-up animation starts (exe forces state 0x3f), white palette flash 0..0.5 (setSpecialRoomPalette(50+t/2)), at tick 360 and after the animation a 98-tick fade-out, then back to MAP006 at the spot where the door sequence began (exe return position unknown).
- Level-up inside the room gives the next level (Lv5/Sp stay); whether the exe gives Sp there is unresolved (0x7bb1 is still 0 at that moment).
Guesses: trigger zone (the exe's trigger is the player using the key via ItemSelectScreen, whose UI is not ported), door wall opening is not drawn, sound, fade lengths before state 9, return position, no other objects in the room.
Also reachable manually: pick MAPSPCL in the Stage menu to watch the room event (then it returns to MAP006).

## v4.101 — is the Stage 6 door trigger reachable? (tools/reach_heights.py now checks it)
Flood fill from the Stage 6 start (gate at 1606,1712; see tools/reach_heights.py `TARGETS`):
- Heights OFF (default; only walls/pits block, step height unlimited): (303,1550) is reachable (all gates too) -> the v4.100 door chain works in the default mode.
- Heights ON: not reachable with the jump model (step <= 54 px, pit hop <= 104 px): the door plateau (floor 700) sits above the surrounding 596/420 floors; it only connects when steps of >= 300 are allowed. MAP006 has no Elevator/SunkBlock data, so the exe's route to the door in the real height model is still unknown (candidates: BigRock walls at (192,1552),(264,1712),(280,1688), the Megatron warp, or heights simply not blocking walking in the original).
Arena keeps the default (Heights OFF) as the supported way to reach the door.

## v4.102 — BigRock::changeHeight 해독 (분석 전용, 코드 변경 없음)
EXE 사실 (0x36990 / ctor 0x364e0 디스어셈블):
- 바닥 배열은 DS:[0x7a58], 폭(셀 수)은 DS:[0x7a5c], 셀 크기 7바이트, 값은 16비트. 바위 위치 (x-0x20, y)/8 에서 8×3 셀을 씀.
- ctor가 먼저 0x16d10(바닥 조회)으로 원래 높이를 +0x2a에 저장한 뒤 changeHeight(1)을 호출.
- changeHeight(1, 생성): 각 셀에 (원래높이 + 0x8000 [+0x3e8 if byte+0x4c==0]) + 가로 프로파일 오프셋(0x22,0x28,0x2e,0x34,0x38,0x30,0x1a,0x10) 기록 → 둥근 혹 모양. +0x4c==0이면 +1000이라 사실상 벽.
- changeHeight(0, 파괴): 8×3 셀 전체에 (원래높이 + 0x8000) 평평하게 기록 = 생성 전 값으로 복원.
결론: 바위 파괴는 새 높이를 만들지 않고 원래 바닥으로 되돌릴 뿐 → Heights ON에서 Stage 6 문 고원(700)으로 가는 새 길을 열지 않음. 문 챕터는 Heights OFF 전제 유지. (0x8000 비트의 의미는 미확정 추정.)

## v4.103 — ControlWarp_Megatron / 워프 화면 해독 (분석 전용, 코드 변경 없음)
EXE 사실 (ControlWarp_Megatron ctor 0xfa100, process 0xfa130; initWarp 0x483f0, loadWarp 0x482e0, playWarp 0x484f0, getAttrWarp 0x17240):
- 트리거 사각형은 ctor에 고정: x 0x24e(590) < px < 0x27b(635), y 0x479(1145) < py < 0x48d(1165) (경계 제외). 1P/2P 각각 (플래그 DS:0x7a89/0x7a8a, 플레이어 포인터 DS:0x7a68/0x7a6c) 검사.
- 조건: 플레이어 +0x2d(4바이트)가 0x51f 일 때만 발동 (이 필드의 의미는 미확정). 발동 시 플레이어 state(+0x42)=0x4f(워프), +0x12e=0, +0xa6=100, 현재 위치를 DS:0x7a78/0x7a7c(1P) 또는 0x7a80/0x7a84(2P)에 저장, 상태 함수 포인터 DS:0x7fb0/b4(1P) 0x8168/6c(2P)를 0x537f0/0x537e0 / 0x53cf0/0x53ce0 으로 교체, 그리고 process가 0 반환(오브젝트 종료).
- 바닥 셀 attr 바이트(+6)>>2 = 워프 번호(getAttrWarp). 워프 화면(playWarp)은 WARP PCX + 스프라이트 0x72, 번호 1~6에 따라 팔레트 0x15~0x1a 로 전환, DS:0x7c10 = 현재 워프 번호, DS:0x7c14 부터 25바이트 단위 테이블(활성 플래그, 좌표 등)로 화면에 마커 표시, 100단계 검은 페이드 인/아웃.
- 스폰 데이터에서 이 객체의 좌표/인자는 없음(인자 0개) → 사각형이 그대로 월드 좌표.
추정/미확정: 어느 맵에서 생성되는지, 워프 번호→도착 스테이지 매핑(WarpStage 0x17c14 테이블), +0x2d==0x51f 조건. 이 값들이 풀리기 전에는 포팅하지 않음. Stage 6 문까지의 Heights ON 경로 후보 중 BigRock(v4.102)은 제외됨.

## v4.104 — 워프 발판 위치 확정 (분석 전용, 코드 변경 없음)
EXE 사실/데이터 확인:
- 플레이어 +0x2d 는 z(바닥 높이, setCurHeight 3점 중앙값; FLOOR.md 기재). 따라서 v4.103의 조건 "+0x2d == 0x51f" = **바닥 높이 1311 위에 서 있을 때**.
- FLOOR*.DAT 전체를 검사하면 트리거 사각형(x 590~635, y 1145~1165)에서 1311 이 나오는 맵은 FLOOR6(= MAP006)뿐 → ControlWarp_Megatron 은 MAP006 객체.
- MAP006 의 1311 구역은 x 584~632, y 1144~1160 (17셀)의 꼭대기 단상이고, 둘레는 1292(한 단) → 1164/1204/1244 로 내려가는 계단식. 단차가 19/40/48 이하라 점프 모델(단차 ≤54)로 Heights ON에서도 걸어 올라갈 수 있음.
- 즉 워프는 "계단식 단상의 맨 윗단(1311)에 서면" 발동. 단상 중앙 부근이 보스4(Megatron) 쪽 워프 입구로 추정(이름에서의 추정, EXE 미확인).
미확정: 도착 스테이지(워프 번호 → WarpStage 테이블 0x17c14는 BSS라 정적 해독 불가, 채우는 코드 필요), 발동 후 연출(state 0x4f 의 A_Warp 0x6e190).
이번에도 포팅 안 함(도착지 미확정).

## v4.105 — 워프 화면(playWarp) = 스테이지 선택 화면 (분석 전용, 코드 변경 없음)
EXE 사실 (playWarp 0x484f0 선택 결과 분기 0x48c91~0x48d02, 점프 테이블 obj1+0x384d0):
- 워프 화면은 WARP PCX 위에서 번호 1~6을 고르는 스테이지 선택 화면. 번호는 DS:0x7c10, 항목은 25바이트 단위 테이블(DS:0x7c14 + n*25; +0 = 활성 플래그, +9/+0xd = 화면 좌표, +0x11/+0x15 = 스프라이트/이미지 포인터). 커서(DS:0x5d72/0x5d76)는 0..0x140 × 0..0xc8 안에서 움직이고, 방향키로 번호 이동(활성 항목만; 예: 3번은 DS:0x7c5f, 2번은 0x7c46 플래그 확인), 확정 키(0x1c Enter / 0x39 Space)로 종료.
- 번호 → 다음에 실행할 스테이지 로더(DS:0x6bdc 에 저장, DS:0x7aac = 2):
  1 → loadStage1 (0x494d0), 2 → loadStage2 (0xa3110), 3 → loadStage3 (0x4a020), 4 → loadStage4 (0xb5a80), 5 → loadStage6 (0xca7d0), 6 → loadStage7 (0xe2c00).
  (loadStage5 는 목록에 없음 = 번호 5가 Stage 6, 번호 6이 Stage 7.)
- 팔레트도 번호별로 0x15~0x1a 6종. 화면 진입 시 1P/2P 플레이어 state(+0x42)=1 로 초기화(initWarp 0x483f0).
- Megatron 발판(v4.103/104)은 이 화면으로 이어지는 입구: 발판에 서면 플레이어가 워프 state 0x4f 로 들어가고 플레이어 조작으로 위 6곳 중 한 곳을 고르는 것으로 보임(발판→playWarp 호출 경로는 A_Warp 0x6e190 해독 필요, 추정).
미확정: 각 항목 활성 플래그를 채우는 코드(진행도 기반 추정), 번호→게임 내 Stage 코드 매핑(loadStageN 은 EXE 내 Stage N 로더; 포트의 MAP 코드와는 별도 대응 필요), A_Warp 연출. 포팅은 안 함.

## v4.106 — Megatron 워프 발판 → Boss 4 (포팅)
EXE 사실 (A_Warp 0x6e190): 워프 state 0x4f 진입 시 사운드 0x18, 프레임 0x7bd + 2t/3 로 사라지는 연출, 2t/3 > 0x39 (t≈88)에서 종료. 종료 때 플레이어 +0xa6 값으로 다음 스테이지 코드(DS:0x7ab8)가 정해짐: 0x34→1, 0x32→0x12, **0x64→0xd(13)**. Megatron 발판은 +0xa6=100 → 코드 13 = Boss4Stage(MAPBOSS4). 종료 후 플레이어 state=1, +0x128=0x4f.
포트: MAP006에서 x 590~635, 맵 y 1145~1165, 바닥 높이 1311 위에 서면 88틱 워프 → MAPBOSS4 (arrivedFromCode 10). Boss 4 클리어 시 기존 bossNext(13→MAP006)로 복귀.
추정(코드에 반영): 페이드(58~88틱 검은 페이드), 사운드 LEVELUP 대체, 도착 위치는 기존 Boss 4 시작점. 소멸 프레임 애니메이션과 사운드 0x18 은 미구현. Heights 설정과 무관하게 바닥 데이터로 판정.

## v4.107 — 워프 카드 규칙과 워프 속성 셀 위치 (분석 전용, 코드 변경 없음)
EXE 사실 (ItemSelectScreen::process2 0x88850~0x88934, A_Warp 0x6e190):
- 선택 화면에서 아이템 종류 0x34 또는 0x32 를 사용하면, 플레이어가 서 있는 바닥 셀의 워프 속성(getAttrWarp = 셀 +6 바이트 >> 2)이 **1** 일 때만 발동: 플레이어 +0x41 = 0x4e(워프 시작 state), +0xa6 = 아이템 종류, +0x35 = 4. 그렇지 않으면 아무 일도 안 일어남(아이템 소모 없음; 0x34 는 사용 후 수량 처리 코드가 이어짐).
- A_Warp 종료 시 다음 스테이지 코드: 0x34 → 1, 0x32 → 0x12(18), Megatron 발판(0x64) → 0xd(13). 0x34 = TelephoneCard(종류 0x34, MAP004 (1164,2226) 에 1장). 코드 1 은 워프 선택 화면(playWarp, v4.105)으로 추정(미확인), 코드 0x12 는 미해독.
- 워프 속성 1 인 바닥 셀(8px 셀, 맵 좌표) — 카드 사용 지점: MAP000/001 x232~264 y1080~1088 (속성 2 가 x464~480 y1080~1088, 3 이 x160~176 y736~744, 5 가 x872~896 y968~976; MAP001 에는 4 가 x2768~2784 y992~1000), MAP002 x1376~1408 y992, MAP003 x752~784 y872, MAP004 x544~576 y1656, MAP006 x1240~1272 y1312~1320, MAP007 x24~56 y1104. 큰 값(8, 32, 60 등)은 같은 바이트의 다른 속성(Spark/Convey 등)과 겹치는 값으로 워프가 아님. MAP006 의 속성 63 셀(x288~312 y1552~1560) 은 Stage 6 문 자리(303,1550) 와 일치 → 문 트리거 셀일 가능성(추정).
- 값 2~12 는 워프 선택 화면의 번호/도착 표식(해당 맵의 "도착 지점" 셀)으로 추정(미확인).
포팅 보류: 선택 화면(ItemSelectScreen) UI 가 없어 카드 사용 입력을 만들 수 없음. 만들 경우 '워프 속성 1 셀 위에서 버튼' 같은 임시 입력이 필요(추정).

## v4.108 — 스테이지 코드 → 로더 표 확정 (분석 전용, 코드 변경 없음)
EXE 사실: 각 스테이지 루프가 끝날 때 DS:0x7ab8(다음 스테이지 코드)로 DS 테이블 0x32b0(4바이트 함수 포인터, obj2 직접 오프셋 + 0x10000)을 인덱싱해 DS:0x6bdc(다음 실행 함수)에 넣는다.
코드 → 로더: 1 loadWarp(워프 선택 화면) · 2 loadStage0 (MAP000) · 3 loadStage1 (MAP001) · 4 loadStage2 (MAP002) · 5 loadBoss1Stage · 6 loadStage3 (MAP003) · 7 loadStage4 (MAP004) · 8 loadBoss3Stage · 9 loadBoss2Stage · 10 loadStage6 (MAP006) · 11 loadStage3Event · 12 loadStage7 (MAP007) · 13 loadBoss4Stage · 14 loadStageSpecial_Event · 15 loadBossOckStage · **18(0x12) loadSaveZone** · 20 Screenshot. (0, 16, 17, 19, 21~ 은 비어 있음.)
따라서: 텔레폰 카드(0x34) → 코드 1 = 워프 선택 화면(v4.107 의 추정 확정), 아이템 0x32 → 코드 18 = **세이브 존**. 워프 선택 화면 번호 1~6 은 코드 3,4,6,7,10,12 = MAP001, MAP002, MAP003, MAP004, MAP006, MAP007 (MAP000 은 선택 불가). Stage 로더가 코드 1(워프)로 나갈 때 DS:0x7c10=1(선택 번호) 및 DS:0x7c2d=1(1번 항목 활성)을 쓰고, 코드 4 로 나갈 때도 0x7c2d=1 을 씀 → 항목 활성 플래그는 스테이지 진입/이탈 시 채워진다(추정: 도달한 스테이지가 선택 가능해짐).
미확정: loadSaveZone(0xe5da0) 내용(FLOORE3? 세이브/컨티뉴 방), 활성 플래그 전체 규칙. 포팅 보류.

## v4.109 — 세이브 존 = 저장/불러오기 화면 (분석 전용, 코드 변경 없음)
EXE 사실 (loadSaveZone 0xe5da0, initSaveZone 0xe5f50, playSaveZone 0xe63d0, deleteSaveZone 0xe8430, loadSavedData 0xe9860, initSaveSlot 0xec140, loadSaveZoneBack 0xe97a0):
- 코드 18(아이템 0x32 로 진입)은 맵 스테이지가 아니라 **저장 슬롯 화면**: 검은 페이드 → 배경(SaveZoneScreenPTR, FileMerg 로 읽은 PCX 데이터, 64000 바이트 한 화면 분량 검사 0xfa00) 로드 → 슬롯 5개에 대해 loadSavedData(슬롯, …) + initSaveSlot(슬롯) 을 호출해 슬롯 요약을 구성, 이후 playSaveZone 이 메뉴를 진행. 항목 수 비교(0x88b80 getNumberItem 결과 vs 8)로 보유 아이템 표시.
- 이 화면의 불러오기가 이전에 해독한 `Player::setLoadData`(0x17b10)로 이어져 레벨/젬/아이템/열쇠를 복원하는 경로로 보임(추정 — 호출 연결은 playLoadScreen 쪽에서 확인됐음, 슬롯 UI 는 미확인).
- 결론: 워프 카드(코드 1)와 달리 저장 화면은 게임플레이 규칙이 아니라 메뉴이므로 Arena 포팅 대상이 아님. 필요하면 나중에 iOS 용 간단한 저장/불러오기(UserDefaults) 로 대체 가능.

## v4.110 — EffectLevelUpLetter / EffectLevelUpGem 규칙 (포팅: 글자 이동)
EXE 사실:
- EffectLevelUpLetter ctor 0x32350(x,y) / process 0x323d0 / show 0x32410: x 는 -100 에서 시작, 목표 x = (인자 x − 0x2e)를 10..240 으로 제한, y 는 화면 고정 40. process: x < 목표인 동안 매 틱 x += v (v = +0x10 틱 카운터, 0부터 1씩 증가 → 가속), v > 0x82 이면 추가로 x += v − 0x78 (오른쪽으로 날아감), x > 320 이 되면 종료. show: 글자 스프라이트 8개(putFixedSprite2, 세트 4, 프레임 0x1bf~0x1c6)를 x +0,10,20,30,40,55,65,75 에 y=40 으로 그림 (5글자 + 간격 + 3글자 → "LEVEL" "UP!" 로 추정).
- EffectLevelUpGem ctor 0x324e0(x,y,z,level): 레벨 1/2/3/4/그 외에 따라 ItemFrame 시작 프레임 0x264/0x2f3/0x382/0x411/0x4a0 (각 0x8f 프레임 간격), process 는 프레임 = 시작 + 2t/3 로 재생하다 2t/3 > 0x8d(141) 에서 종료, showItemFrame(x, y−?, 프레임)로 그림. 즉 레벨별 보석 회전 애니메이션 141프레임 ≈ 212틱.
포트(ArenaScene): 글자 라벨이 위 이동 규칙대로 화면 상단 y 40 에서 왼쪽 밖(-100)에서 가속해 들어와 목표(320 뷰 기준 114)에 멈췄다가 v > 130 에서 오른쪽으로 날아가 사라짐. 라벨은 레벨업 잠금과 별개로 계속 진행. 글자 스프라이트: 슬롯 4 = loadSprite(0x5a) = da4 의 ITEM17.PSP(해독됨), 프레임 0x1bf~0x1c6 을 렌더해 L E V E L U P ! 글리프(폭 8/12/12/12/8/12/12/4, 높이 12)임을 확인 → 포트는 실제 ITEM17 프레임으로 그림(v4.111). 보석 애니메이션(ItemFrame 0x264.. 은 리소스에 없음) 미구현. 목표 x 는 플레이어 화면 x 를 160(중앙)으로 가정한 값.

## v4.111 — 레벨업 글자를 실제 스프라이트로
EXE: putFixedSprite2 의 세트 인자 4 는 loadSprite(id 0x5a, 슬롯 4) 로 적재된 스프라이트 = da4 의 90번 ITEM17.PSP. 프레임 447~454 를 렌더하면 글자 L,E,V,E,L,U,P,! 가 나옴 → 포트의 라벨을 ITEM17 프레임 0x1bf+k 8개(x +0,10,20,30,40,55,65,75)로 교체. (수정 v4.112: 처음에 NFS 프레임 0x1bf 으로 그리려 했으나 putFixedSprite2 는 PSP 스프라이트 번호를 직접 쓰므로 Library.partTexture 로 스프라이트 PNG 를 왼쪽 위 기준으로 그림.)
미구현: EffectLevelUpGem (ItemFrame ITEM17.NFS 0x264.. 은 이 PSP 와 별개의 NFS 프레임 세트).

## v4.112 — 글자 스프라이트 수정 + EffectLevelUpGem 포팅
수정: v4.111 은 글자를 ITEM17 NFS **프레임** 0x1bf.. 로 그렸지만, putFixedSprite2 는 **PSP 스프라이트** 번호를 직접 쓰고 ITEM17 의 프레임 447 ≠ 스프라이트 447 이다 → 스프라이트 PNG(ITEM17_0447..0454)를 왼쪽 위 기준으로 배치하도록 바로잡음. 글자 목표 x 는 EXE 처럼 플레이어 화면 x(160 + px − cam.x) − 0x2e 로 계산(10..240 제한). (EXE: A_LevelUpStart 0x4b220 에서 ctor 인자 x = 플레이어 x − 뷰 x.)
EffectLevelUpGem 포팅 (EXE ctor 0x324e0, process 0x32580, show 0x325a0; 생성 지점 A_LevelUpStart tick 20(0x14) 직후 0x4b27b..): 플레이어 위치에서 발 아래 기준 20 px 위에 ITEM17 NFS 프레임을 `시작 + 2t/3` 로 재생, 시작 = 레벨 1/2/3/4/그 외 → 0x264/0x2f3/0x382/0x411/0x4a0, 2t/3 > 0x8d(141) 에서 종료(약 212틱, 레벨업 잠금 154틱보다 길어 잠금 후에도 이어짐). 인자 레벨(1)은 Level1 의 A_LevelUpStart 에서 확인; 다른 레벨의 인자는 같은 구조라는 가정(미확인). 프레임 그림 자체는 렌더로 검증하지 않음 → 체크리스트에서 확인.

## v4.113 — 레벨업 중 플레이어 자신의 애니메이션
EXE: A_LevelUpStart 0x4b200~0x4b212 가 매 틱 플레이어 프레임(+0x15)을 `0x361 + 카운터(+0x12e)` 로 설정(카운터 0..0x99, 0x99/0x9a 에서 다음 레벨 플레이어로 교체). 레벨 세트(CPULV1X.. / FANLV1X..)는 프레임 번호 체계가 같다고 가정(기존 포팅 전제와 동일).
확인: CPULV1X 프레임 865(0x361)~1018(0x3fa)을 렌더하면 회전·전기·빛이 도는 레벨업 연출이 맞음(0x361+0/10/20/…/153 샘플 확인, 몸통·글러브 회전, 마지막에 원래 포즈로 수렴).
포트: levelUpT>0 이면 refreshPlayer 가 `show(0x361 + min(levelUpT-1, 0x99))` 로 그리고 무적 깜빡임(alpha 0.5)을 끔. 잠금 동안 일반 상태 프레임(idle/attack…)은 쓰지 않음.
미확인: FAN 캐릭터 세트에서도 같은 프레임 번호가 쓰이는지(FANLV1X 는 3036 프레임이라 범위는 충분), 연출 중 위치 고정(포트는 잠금으로 이동 불가).

## v4.114 — CD 오디오 BGM
발견: DosBox/CD/popple.bin(+cue)에 데이터 트랙 1개와 오디오 트랙 2~18 이 들어 있고, EXE 는 스테이지 루프 시작 때 `cdPlay(트랙)` 으로 재생한다. EXE 의 cdPlay 인자(호출 지점별 mov eax,imm 추출):
- 2 = 인트로 FLI(playVisualFLI, 0xd31f2), 3 = Stage0/Stage1(playStage0 0x103ec1, playStage1 0x49911), 4 = Stage2, 5 = Boss1, 6 = Stage3, 7 = Stage4, 11 = Control2Boss3(보스3 후반 추정), 12 = Boss2, 13 = Stage6, 14 = Boss4, 15 = Stage7, 16 = BossOck, 17 = 엔딩(showEnding).
- 레벨업: A_LevelUpStart 가 SBSTOP(효과음 정지) 후 cdPlay(8) (CPU 계열) / cdPlay(9) (FAN 계열) 재생, 끝나면 DS:0x6bb2 에 저장된 스테이지 트랙을 다시 재생(0x4b7b2). 트랙 8 = 7.6 s, 9 = 7.4 s 로 레벨업 154틱(≈7.7 s)과 일치.
- Boss3(playBoss3Stage 0xb870b)와 BossOck 일부는 변수(DS:0x6bb2)로 트랙을 넘겨 정적으로 확정 못함 → Boss3 = 10 은 **추정**(10번이 어느 곳에서도 즉시값으로 안 쓰임, 11 은 Control2Boss3).
- 트랙 18(3.6 s)은 즉시값 호출이 없어 미사용으로 보고 제외.
변환: ffmpeg 로 raw CD 섹터 → AAC 64 kbps 32 kHz (트랙당 0.05~1.9 MB, 합계 약 18 MB). 파일: Resources/Audio/BGM/t02~t17.m4a.
포트: Bgm.swift (AVAudioPlayer, 스테이지 트랙 루프 / 레벨업 징글 1회), ArenaScene.syncBgm() (stage 변경·레벨업 종료 시), ArenaView 에 BGM 토글, 화면 이탈 시 정지. 평지 Arena 와 특수 방(MAPSPCL)은 무음. 징글이 없으면 기존 LEVELUP 효과음 사용.
미구현/추정: EXE 의 특수 방·Ock 이벤트 트랙, 보스 전투 중 트랙 전환, 루프 지점(CD 는 끝에서 처음으로 단순 반복 가정), 인트로/엔딩 트랙 연결(타이틀 흐름 미포팅).

## v4.115 — BGM 트랙 확정 (Boss3 = 10)
EXE: 현재 트랙 변수 DS:0x6bb2 의 쓰기 지점 전부 확인. initBoss3Stage(0xb8088 `mov dh,0xa` → 0xb80ba)에서 10 이 저장되어 Boss3 = 10 **확정**(v4.114 의 추정 해소). Control2Boss3.process(0xb6ac5/0xb71d5)는 11 을 저장 → 보스3 특정 구간(후반 추정)에서 곡 전환. initStage3Event(0xccd04)·initStageSpecial_Event(0x11686d)는 트랙 1(= 데이터 트랙, 곧 음악 없음)을 저장 → 특수 방/Stage3 이벤트는 무음이라는 뜻으로 현재 포트(MAPSPCL 무음)와 일치.
코드 변경은 주석뿐(Bgm.swift). 보스3 후반 트랙 11 전환 조건은 Control2Boss3 해독 필요(미포팅).

## v4.116 — Control2Boss3 = 보스3 이벤트 연출, 트랙 11 의 정체
EXE (process 0xb69f0, 관련 지점 0xb6a60~0xb6af0, 0xb7170~0xb7237): Control2Boss3 는 **보스가 아닌 연출 컨트롤러**. 진입 시 플레이어들을 state 1(대기)로 놓거나, 조건이 맞으면 플레이어 state(+0x41)를 0x56 으로 보내고 상태 함수 포인터(DS:0x7fb0/b4, 0x8168/6c)를 0x53370/0x53380, 0x538a0/0x538b0 로 교체, 이어서 cdStopPlay → 트랙 **11** 로 바꿔 재생(cdSeek(11, 위치) — 위치는 DS:0x8554 가 가리키는 객체의 두 필드 차이 ÷ 0x4b × DS:0x6be4 로 계산되는 재생 위치 동기화값). 즉 11번은 보스3 후반이 아니라 이벤트(대화/연출) 구간 음악으로 보이며 Arena 의 보스3 전투에는 필요 없음.
따라서 v4.114~115 의 "보스3 후반 11 전환" 표현은 취소: Boss3 전투 = 10, 연출 구간 = 11(추정). 코드 변경 없음.

## v4.117 — 구덩이 추락 = 사망 (CPU_DeadFall)
EXE: A_Fall(0x69520 CPU / 0x735d0 FAN)은 매 틱 중력 하강 후 `canStandGround`(0x177d0)가 참이면 state 1(서기)로 착지하고, 거짓인 채로 화면 좌표(y − z + DS:0x7a64 − 뷰 기준)가 DS:0x7a3c(화면 아래 한계)를 넘으면 state **0x3d = CPU_DeadFall**(0x63690, 상태표 시뮬레이션으로 확인: 0x3d DeadFall, 0x3e DecideDead, 0x3f LevelUpStart)로 간다. A_DeadFall(0x6e650)은 첫 틱에 playSoundStereo, 30틱 경과 후 state 0x3e(DecideDead)로 → 남은 목숨에 따라 부활/게임 오버(또는 state 0x51), ItemSelectScreen::setDie 호출. 즉 값 1(구덩이) 바닥으로 600px 가까이 떨어지면 화면 밖으로 나가 **사망 처리**.
포트(v4.85 의 "40틱 후 복귀" 추측 대체): fallT > 40 에서 pHP=0, .dead(기존 A_Dead 규칙: 목숨 -1 후 제자리 부활, 없으면 reset)로 처리하고 FALLDIE1(CPU)/FALLDIE2(FAN) 효과음 재생(어느 사운드 id 인지는 미매칭 → 이름 추측). 부활 위치는 v4.118 에서 EXE 규칙(생성 위치)으로 교정.
영향: Heights ON 에서만 해당(구덩이 낙하는 Heights ON 한정).

## v4.118 — 부활 위치 = 플레이어 생성 위치 (A_DecideDead)
EXE: A_DecideDead (PlayerCPU 0x6e7e0): (+0x8a,+0x8e) 에 저장된 위치로 이동(2P 협동에서 상대가 살아 있으면 상대의 저장 위치를 복사), getZHeight 로 z 설정, 좌우 ±8 의 바닥 높이가 같고 Convey 속성이 없고 직전 행동(+0x128)이 0x42 면 그 행동으로 복귀, 아니면 state **0x41**(위에서 떨어져 들어오는 등장: 시작 z = 화면 위쪽 +30, DS:0x44b8 표로 −1,−2,…−35 가속 하강, canStandGround 가 참이면 state 1, +0x128=0x41, +0x13e=0xc8). +0x8a/+0x8e 의 쓰기는 플레이어 위치 초기화 함수(0x17a41, SDPosition 로 심볼 오표기) 하나뿐 → **스테이지/게이트 진입 때 만들어진 위치**가 부활 지점. 마지막 단단한 바닥이 아님.
포트: reset() 이 정한 시작 위치를 spawnPoint 로 저장하고 A_Dead 부활 시 그 위치로 이동(바닥 높이 재계산). 구덩이 추락 사망(v4.117)도 같은 경로. 위에서 떨어지며 등장하는 연출과 +0x13e=0xc8(200, 용도 미확인 — 무적 시간일 수 있음)은 미구현(무적 60 유지).

## v4.119 — 부활 등장 연출 (state 0x41)
EXE A_DecideDead 0x6e8e4~0x6e91a, 0x6e950: 부활 때 z(+0x2d) = 플레이어 화면 y + 0x1e(30) → 화면 맨 위 바로 밖. 이후 매 틱 z += DS:0x44b8[+0x136++] (−1, −2, … −35, 이후 0) 로 가속 하강하며 canStandGround 가 참이 되면 state 1 로 착지. 이 동안 조작 없음.
포트: dropZ = (카메라 위쪽 − 플레이어 y) + 30 에서 시작, 매 틱 1,2,3…(최대 35)씩 줄여 0 이 되면 착지. 중에는 입력/이동/공격 잠금(locked), 프레임은 기존 idle 프레임(EXE 의 state 0x41 전용 프레임은 미확인), 무적 유지.
미확인: 0x41 상태의 프레임 번호, 착지 후 +0x13e = 200 의 의미(무적 60 그대로).

## v4.120 — 무적 타이머(+0x13e)와 부활 프레임 확정
EXE: PlayerCPU::process(0x5e063~0x5e09e, FAN 0x60b73~0x60bae): +0x13e 가 0 이 아니면 매 틱 감소하고 (값/4)%2 가 홀수인 틱마다 프레임을 0x3d(빈 프레임)로 바꿔 **깜빡임** → +0x13e = 무적(깜빡임) 타이머. 쓰는 값: 부활 착지 0xc8(200, 0x6e9aa/0x6eaa1/…), 0x4b0(1200, 0x50bce / ItemSelectScreen 0x86aad — 무적 아이템/God 계열 추정), 0x1068(4200, 0x5d1a6 등 — 용도 미확인). 부활 등장 중(state 0x41, 0x6e961) 프레임은 0.
포트: 낙하 연출 중 프레임 0 표시, 착지하면 invuln = 200(+깜빡임은 기존 alpha 규칙, 4틱마다 → 포트는 invuln%4<2 로 근사). 이전 v4.118 의 "착지 후 무적 60"을 200 으로 교정.
미확정: 0x4b0 / 0x1068 이 정확히 어떤 아이템/상황인지(포트의 God 타이머 값과 대조 필요).

## v4.121 — 무적 값 0x4b0 / 0x1068 정체 (분석 전용, 코드 변경 없음)
EXE: +0x13e 에 0x4b0(1200)을 쓰는 곳은 ItemGod::process(0x50bce)와 Godtime 생성자(0x86aad, 아이템 시간 목록 Itemtimelist 에 등록되는 God 타이머) → **God 아이템 1200틱**(포트의 godTicks = 1200 과 일치, 이전 분석과 동일). 0x1068(4200)은 processCheatKey(0x5d1a6, 0x5d208, 0x5d34d, 0x5d46c; 1P/2P 각각 2곳)에서 Godtime 객체를 만든 뒤 +0xef 와 +0x13e 를 4200 으로 설정 → **치트키 God 모드(4200틱)**. 일반 플레이 규칙이 아니므로 포팅하지 않음.
정리: +0x13e 값 = 부활 착지 200 / God 아이템 1200 / 치트 4200. 모두 같은 무적(깜빡임) 타이머.

- v4.122 (EXE analysis, docs only): **Special room dialog (ControlSpecialRoomEvent 0x116ed0 / show 0x118330)**. Fact: the class contains no text strings. `show` draws showEventFrame(0x9f,0xb4, frame=[+0x15]) every tick (start frame 0 / 0x96 / 0x12c in ctor, by player count/variant). In states 5,6,7,10,11,12 it waits for Enter (checkKey 0x1c) at six pages and draws `showFixedFontFrame(x,y,[+0x23])` (0x16190) at (0x8f,0xbb) or (0x6a,0xbe) (two speech-bubble positions). showFixedFontFrame reads FontFrameInfo (DS 0x79b4, 7-byte records: count byte + dword offset) and FontFrame (DS 0x79f0, 6-byte sprite records x,y,index) and draws every sprite with putSprite(…, 5); i.e. the text is pre-composed frames of a font frame set, [+0x23] is the frame index (a timeline counter 0x0c,0x18,0x27,... see v4.10x). Not found: the routine that fills 0x79b4/0x79f0 (only freeFontFrames 0x13ee0 and the init zeroing at 0x46cc4 reference them directly; the loader writes through a pointer), so which file (FNT*/TALK*) holds the special room text is unknown. Guess: it is the same TALK/FNT mechanism as the TalkBox sets. Port unchanged (no dialog text in the special room).

- v4.123 (EXE analysis, docs only): **Run-jump horizontal motion** (A_LongRunJump 0x65de0, A_ShortRunJump 0x660a0, CPU). Position is 8-bit fixed point (canMove 0x17710 uses (x+vx)>>8), so vx +0x47 is in 1/256 px per tick. Long run jump: counter +0x12e starts 0, vx = 0 for counter < 5, then +/-0x400 (= 4 px/tick, facing by +0x14); frame 0x10a+counter, z drop per tick = byte +6 of that frame record; the jump is flying until counter > 0x25 (37), then state 0x25 (LongRunJumpFall); if counter > 0x15 and canStandGround (0x177d0) it lands earlier. So the horizontal reach is about 4 x (37-5) = 128 px for the long jump, ending in the fall state. Short run jump: vx = 0x300 (3 px/tick) from counter 5, flying until counter 0x11 (17) => about 36 px. Port today: run jump = 40 ticks x 2.5*1.6 = 4 px/tick (speed matches the long jump, duration 40 vs exe 37), normal jump airMul 1.3. Whether Long or Short is chosen by run duration is not yet decoded; the 40-50 px pits of MAP000/001/004 are within both reaches of the long jump. Port unchanged.

- v4.124 (EXE analysis, docs only): **Long vs short run jump selection**. State table (initCurStateFuncPTR 0x63dc0): state 0x20 = CPU_LongRunJump (0x63540), 0x21 = CPU_ShortRunJump (0x63550); fall states: 0x22 = ShortRunJumpFall, 0x23 = LongRunJumpFall. In A_Run (0x655b0), when the jump flag (DS 0x6d51) is set the next state is `0x20 + (run counter +0x12e < 0x11)`: a run counter >= 17 ticks gives the LONG jump (4 px/tick, ~128 px), < 17 ticks the SHORT jump (3 px/tick, ~36 px). The run counter increments every run tick (0x17 = 23 ticks is where the run dust effect starts) and is reset when the run starts / turns. The direction of both jumps is fixed by the facing (+0x14) at take-off; there is no air steering. Port still uses one 40-tick run jump with free air steering (guess, not changed): a faithful port would count run ticks and pick 128 px (>=17) or 36 px (<17).

- v4.125: **Run jumps ported (long/short)**. Run tick counter `runT` (moving on the ground); jump while moving with runT >= 17 = long jump (39 ticks, frames 266+k (FAN +5), z per tick = frame byte +6 table: +3 x5, +2 x5, +1 x5, 0 x4, -1 x5, -2 x5, -3 x5 = peak 30), else short jump (31 ticks, frames from DS 0x4816 / FAN 0x4d8e, z table DS 0x4944 / 0x4dcc, peak 22). Both: vx = 0 for 5 ticks then 3 (short) / 4 (long) px per tick in the facing direction, no steering, no y motion (exe: only +0x47 is set). Flat-ground reach: long ~132 px, short ~78 px (z returns to 0 at tick 39 / 31). Standing jump (no movement) unchanged. Note: the exe checks canStandGround from counter 0x15 (long) / 0x11 (short); the port lands when z <= floor after the peak (heights) or at the end of the table. FAN frame offsets (+5) and FAN long z come from the FANLV1X frame data (z bytes +5 shifted, i.e. FAN long base 0x10f).

- v4.127: **0x7bb1 ported as the original code (H1, user decision 2026-12-10: DOS original is the authority, not the Android version)**. `specialRoomDone` (= DS:0x7bb1) is cleared on entering MAPSPCL (exe state 2 writes 0) and set when the room finishes (state 16 writes 1); `levelUpDestination()` returns Sp while it is 0 and the next level while it is 1 (Lv5 always Sp). So the first gem level-up and the in-room forced level-up now give Sp; only a player who was dead through the room and revives afterwards can take the ==1 branch to the next level. This corrects v4.100's "Level-up inside the room gives the next level" and the port's old "gem -> next level" assumption. It also resolves the open points of v4.81/v4.82 (elevator/sunk sprites were "none — frame table undecoded", now drawn from the BACK sets), v4.87/v4.88/v4.95/v4.96 (0x7bb1 unresolved, now H1), and v4.93/v4.97 (gem sprite was a coloured-disc placeholder, now ITEM17 frames 319+kind*10). External AI claim (via a wiki summary) that the original has no special room / Sp is wrong: symbols.json has 45 PlayerCPULevelSp entries and 7 ControlSpecialRoomEvent entries, and _sets.json has CPULVSPX/FANLVSPX — Sp is a level form, not a stage. **SpecialKey wired**: ITEM17 frames 1491/1505/1519/1533/1547 by keys held (13 frames, 4 keys = 1 frame); MAP001/MAP002 field pickups increment specialKey, MAP004's key at (560,1168) is still granted by breakRock (no duplicate field item). **Gems drawn**: addGem now uses ITEM17 frames 319+kind*10 (kind = value-1), 10 frames at 8 ticks/frame, replacing the coloured-disc placeholder. **SunkBlock/Elevator drawn**: _sunk.json gains frame (MAP004=13, MAP007=109) and base = spawn z + hi (event blocks: y+302 = 1958, empirical); _elevators.json gains base = spawn z + hi; BACKST1/2/3/7 exported from the DOS archives (25/2660/45/70 NFS frames, 116/280/80/117 PSP sprites; HD Scale2x copies made) and added to the packs (sets 60 -> 64). SunkBlock draws its PSP sprite with the top at map row y+(hi-h) (full height: on the box top where the player stands; sinking: (hi-h) px lower); elevators draw the top h-lo+extra rows only (Elevator2 +27 on MAP007/MAP001, basic +23 on MAP002 — MAP001/002 subclass unconfirmed), bottom fixed at base-lo+extra; MAP007 (424,968) Elevator3 draws BACKST7 NFS frame 57 via ActorNode (PSP sprite 57 is a 28x15 wedge, not the platform). Anchor correction (same day, before build): the sunk slab was first placed at the exe's literal DOS screen row (base-h), but that is a DOS *screen* row (screen_y = map_y - h + 302), not a map row — used as a map row it put the slab (hi-302) px above the box (MAP004 (552,2048) at row 1745, in empty black background, while the ledge/player are at 2048; MAP007 (2120,912) at row 486, in empty green wall). The stage backgrounds (Stages/MAP004.png, MAP007.png) show the ledges/platforms at the box level, so the anchor is y+(hi-h). The elevator anchor is unchanged (its spawn z ~= map y, so base-h ~= y+hi-h). Verified: BACKST4 sprite 13 is 54x45 with 2186 opaque px, BACKST7 sprite 109 is 44x32 with 1255 opaque px, matching the analysis; repacked game1/game2/hd1 (7,268/11,701/16,820 files, verified, nothing removed). Still unconfirmed (playtest): whether the sunk/elevator sprites look right on screen (background may already paint the platforms statically — report if doubled), MAP001/002 elevator subclass, event SunkBlock base, and whether re-entering the special room as Sp stalls (predicted by the exe's state-9 Stand wait).

- v4.128: **Diagnostic log (GameLog)**. The user found the PLAYTEST checklist too tedious to verify item by item, so diagnosis moves to a log: play normally, and if something feels wrong send Documents/launch.log (Files app -> EPopple -> launch.log). `GameLog` (EPoppleApp.swift, next to Breadcrumb) writes timestamped event lines to the same launch.log, so there is still only one file to send; the Breadcrumb lines stay as they were. Rotation: over 1 MB the oldest part is dropped, keeping roughly the last 500 KB. Throttle: repeated events are capped at one line per key per second (gem pickups, HD fallbacks, missing textures/JSON), so logging costs nothing in frame time; everything else is one line per event. Logged: LAUNCH v4.128 + startup inventory (pack names and entry counts, set/stage counts, HD on/off); SESSION (version, character, level, stage, Glove/Heights/SFX/BGM toggles) at Arena init and stage picks; STAGE transitions with the next-stage code; LEVELUP (trigger gem/special-room, gem count, destination Sp/next level, specialRoomDone flag) and LEVELUP done (from -> to); SPCL enter (flag=0) / done (flag=1, return MAP006); DOOR key use and MAP006 -> MAPSPCL; WARP start and MAP006 -> MAPBOSS4; GATE (coords, codes, target) and unported gates; BOSS enter/killed/clear (incl. Boss3 coolers, Ock phase 2 / defeated); ITEM pickups (class, count, position, HP/lives/keys/cards/bombs/mines/rockets after) and the SpecialKey rock grant; GEM pickups (throttled); DEAD (cause hit/fall, damage, lives, position) / REVIVE (lives left, spawn point) / REVIVE landed (invuln=200) / GAMEOVER; SUNK/ELEV missing sprites (set, frame, stage, position) and Elevator3 frame-57 fallback. Library.swift: missing JSON (including decode failures), missing textures, HD -> SD fallback (with the exact path), missing stage images and audio are all logged with their paths; frame-set misses surface through the JSON miss. Docs: PLAYTEST.md gets the "play normally, send the log" guidance; README.md gets the log location. Still unconfirmed (needs a device run): that the log actually appears in the Files app and stays readable after long sessions; the rotation cut was only reasoned about, not run (no Swift toolchain on this VM — bracket balance checked only).

- v4.129: **Warp screen assets + SFX ID mapping + Piano/HighQuality/Motor state machines.** (1) Warp: `WARPMAP1.PCX` (da1[73], 640x400, built-in palette), `WARP.NFS`/`WARPK.NFS` (da3[110-111]), `WARPSPR.PSP` (da4[114], 126 sprites) exported via new `tools/export_warp.py`; sets 64 -> 66 (WARP/WARPK), `Data/WARP.json` 53 frames / `WARPK.json` 54 frames, `Sprites/WARP/` + `Sprites/WARPK/` 126 PNGs each (+ HD copies), `Stages/WARPMAP1.png` (+ HD). Code NOT connected: the Megatron pad goes straight to Boss 4 (`A_Warp` +0xa6=100 -> code 13), so the warp map has no place in its fade; the select screen's only entry (TelephoneCard 0x34 use on a warp cell -> code 1 `loadWarp`) is not ported (no `ItemSelectScreen`/card-use path); the active-flag fill rule, marker screen coords (runtime BSS table DS:0x7c14) and palettes 0x15-0x1a are unconfirmed. Assets are usable via `Library.frameSet("WARP"/"WARPK")` + `partTexture(set, i)` + `stageImage("WARPMAP1")`. Number -> stage: 1->MAP001, 2->MAP002, 3->MAP003, 4->MAP004, 5->MAP006, 6->MAP007. Which NFS the exe loads by default is unconfirmed. (2) SFX: exe sound ids confirmed from `Popple.exe` — `playSound` VA 0x7ee70 (106 call sites, arg in EAX) and `playSoundStereo` 0x7f020 (arg in EAX), with `WavSlot` at 0x18350 filled by `main` (0x10380) + the `loadStage*`/`loadBoss*Stage` functions. `Sfx.swift` gains `byId` (87 entries, ids 0-98), `byIdStage` (66: MAP004->IRONDOOR, MAP006->SPDOOR; 98: MAPOCK->BOSSLAGH), `unloadedIds` (9,27,28,43,50,59,69,79,96 -> sample-0 fallback JUMPS1), `fileFor(id:stage:)` + `playSound(_:stage:)`; `play(file:)` stays for files with no exe id (LEVELUP stand-in). Call-site fixes in `ArenaScene`: door 0x42 -> `playSound(66, stage:)` (was LEVELUP; exe sites 0x39926 CaveGate, 0xF9FAB/0xFA079 ControlSpecialOpenDoor), warp 0x18 -> `playSound(0x18)` (WARPST; exe `A_Warp` 0x6E1A3 CPU / 0x78543 FAN), FAN death DIE1P -> DIE2P (exe: CPU death stereo 29 at 0x6BAF3, FAN death stereo 30 at 0x75E73), HQ attack t==0 -> `playSound(44)` HQSWORD (0x2A3E3), Piano footsteps in state 0x10 (frames 126/186/203 -> 74 PIANO2, 143/154/167 -> 73 PIANO1; `Piano.process` 0xDC770), gem pickup PICKITEM -> PICKGEM (0x28; item pickup stays PICKITEM 0x27), ItemBonus pickup LEVELUP -> PICKITEM (all pickups are 0x27), rock break -> ROCKBREK (0x40) + SpecialKey grant -> ITEMSELC (0x23, `processItemKey`), jump JUMPS1-always -> 0/1/2/3 by character and run (CPU stand 0 JUMPS1 / CPU run 1 JUMPR1 / FAN stand 2 JUMPS2 / FAN run 3 JUMPR2; the takeoff sound is played by the current action: `A_Stand`/`A_Walk` -> 0/2, `A_Run`/`A_RunFast` -> 1/3), bomb throw FAN -> BOMBTHR2 (0x13; CPU stays BOMBTHR1 0x12), hit-sound 5/6 boundary 16 -> 15 (Mouse.setAttacked). Ten missing WAVs extracted from da2 (header-only read, RIFF verified) and converted to FLAC into the packs: IRONDOOR, SPDOOR, DIE2P, HQSHIELD, PIANO1, PIANO2, ROCKBREK, JUMPS2, JUMPR2, BOMBTHR2 (Audio/ 38 -> 48 files). **v4.88 correction: "level-up plays two sounds chosen by 0x7bb1 (set: 0x19/0x13/0x7, clear: 0x17/0xb)" is a misread.** Those numbers are arguments to `loadSpritePlayer` (0x11120: sprite sets 0x19/0x1d vs 0x13/0x17), `loadNFSFramesPlayer` (0x14630: 0x5e/0x62) and `loadMFMFramesPlayer` (0x144c0: 0x7/0xb) inside `A_LevelUpStart` (Level1 0x4B150) — i.e. which player graphics to load for the replacement object. No `A_LevelUpStart` in any of the 14 level classes (CPU/FAN Level1..5/Sp) calls any playSound function; the function calls SBSTOP (0x7EDA0) at the start and SBPLAY (0x7ED90) at the end, and the level-up music is CD track 8 (CPU) / 9 (FAN). The four `playSoundStereo` sites at 0x4BA07/0x4BA5B/0x4BA91/0x4BAD5 (ids 4,4,6,7) are in `setAttacked$:PlayerCPULevel1` (0x4B940), not `A_LevelUpStart` — an earlier range scan misattributed them (Level1 `A_LevelUpStart` ends at `ret` 0x4B809). The port's ENEMYDIE-per-burst sound was therefore removed; the `EffectEnemyDie` burst is silent in the exe. Still unconfirmed: the walk-vs-run takeoff distinction (the port uses `jumpRun` for "run"; a true walk jump in the exe plays 0/2); FAN Attack2/Catch play unloaded id 9, which the exe resolves to sample 0 (JUMPS1) — swapping it to THROW1 would be a product decision; and 46 `byId` files are still missing from the bundle (BANANA, BOSSDASH, BOSSLAGH, BUTTON, DISKDOWN, DRUMBOUN, DRUMROLL, ELECSAW, ELEFENCE, FALL1, FALL2, FLOOR, GHOST, GROWBOMB, ITEMSCUP, KEYBOARD, KEYOLD, KEYOPEN, MINEBEEP, MINEDROP, MOTOR1, MSBLOW, MSSHOOT, OPENMOUS, POPSHOOT, PROP, PWBEEP, PWFAN1-3, PWLGATH, PWLSHOOT, RAIN2, RAIN3, ROADANCE, ROAHIT, ROCKHIT, SNOWMAN, SNOWSTEP, TELEEND, TELEST, THUNDER1, THUNDER2, TOUCHBOM, WATERDRO, WHIP) — any `playSound(id:)` for those is silent (Library logs the miss) until the WAVs are extracted from da2. (3) Piano: full state machine ported (`stepPiano`, `Enemy.age`). No random choice, no 60-tick rest: the attack gate runs only when age (+0x10, ticks since spawn) % 35 == 0, requires |dy| <= 4, and the band picks the attack (|dx| < 50 -> 0x14, 50-59 with age % 70 == 0 -> 0x16, 60-109 -> 0x15); attacks end in chase 0x1E. States: 1 idle (frame 272+bt%48; age%500==100 -> 0x10, age%300==200 -> 0x1E), 0x10 show (frame 25+bt%246, bt > 244 -> 1; footsteps above), 0x1E chase (frame age%24, x1 speed s60/256, s64/256 — not the generic x4/x2; |dx| > 200 -> 0x1F, age%700==0 -> 1), 0x1F fast return (frame 321+age%22, x3 x-speed; |dx| < 60 -> 0x1E). Attacks keep `stepPianoAttack` frames/damage/windows/lunge (bs now 0x14/0x15/0x16). Jump/fall states 4/0x0D skipped (no enemy terrain height). Ctor HP 130, gems 5. Per-instance speeds in `_spawns.json` MAP007 (9, file order): (60,40),(80,30),(140,90),(80,60),(100,50),(120,40),(70,80),(90,60),(95,90). Event-group Pianos (MAP007 wave, incl. (1010,960)) keep the (64,40) fallback — speeds unknown. (4) HighQuality: no `scanAttack` exists; the only damage is attack state 0x14 at t==5 (4 damage, box |dx| < 55, |dy| < 20, target +0x41=0x0D, spark 0x544, `playSoundStereo(5,...)`, HP -= 4 directly, +0x57=1). States ported (`stepHighQuality`, `hq8b` counter): 1 (fr=bt, t > 96 -> 0x1E, hq8b+=1), 2 (fr=240+bt, t > 38 -> 0x1E, hq8b=0), 0x1E (fr=30, t > 30 -> hq8b > 5 ? 2 : 1), 0x14 (fr=100+t, t==0 `playSound(44)`, t==5 hit, t > 36 -> 0x1E), 0x19 shield (fr=140+bt, 95 ticks). A surviving player hit on HQ sends HQ to 0x19 and forces the player into the hurt state with 0 damage (`hurtPlayer(0)`); bomb/mine damage (types 0x4C/0x4D) sends HQ to 0x19 without the player stagger (exe tail: the 0x4B..0x4E branch maps to 0x19; the forced stagger is the melee "other" branch). The +0x35=4 states (0x0A..0x0F) are hit-reaction animations the player cannot reach — not implemented; state 0x22 (runaway) trigger unknown. Spawns: MAP000 (3180,1128) was in `_spawns.json`; MAP004 (776,935) (`Control8Stage4`) was missing — added. Ctor HP 40, gems 5. (5) Motor: variant confirmed — ctor (0xB0A00) 6th arg 0 -> HP 147 / gems 6 / +0xb7=10; != 0 -> HP 100 / gems 4 / +0xb7=11. Spawns: MAP003 x3 flag 0 (147/6), MAP004 x1 flag 1 (100/4). Port: `spawnHP()` at both spawn sites (MAP004 -> 100, else 147), `dropGems` MAP004 Motor -> 4, `_arena.json` Motor hp [100,147] -> [147,100] (the old "HP variant order" guess removed; the port previously gave ALL Motors 100). `_enemy_stats.json` (Combat only) already had [147,100] — unchanged. `ControlMotor` respawn (14975 warning sparkle 0x22C, >15000 respawn same variant) not ported. +0xb7 purpose, Motor death/`ControlMotor` linkage, and the DOS tick rate are unknown. This also resolves ARENA.md:35 (Motor HP "which is normal" — 147 is normal, 100 is the MAP004 variant). Packs regenerated from the loose tree (game1 6,792 / game2 12,442 / hd1 17,073 files, 36,307 total, each <= 20 MB, `--verify` passed; counts shift because game1 sits at the 20 MB limit). Swift compile not verifiable on Linux (bracket balance checked only).

- v4.130: **FAN Attack2 sound swapped to THROW1 (product decision, user 2026-12-10)**. The exe's FAN A_Attack2/A_Catch calls playSound(9), which is an unloaded slot -> sample-0 fallback (JUMPS1), so the original plays a jump sound on FAN's 2nd combo swing. The user decided to swap it: `startAttack` now plays `Sfx.playSound(8)` (THROW1, id 8, already in the bundle as Audio/THROW1.flac) when the character is FAN and the combo move is Attack2 (m=1; the port's chain is Attack1 -> Attack2 -> Attack3, and there is no separate Catch move in the port). CPU attacks are unchanged. This resolves the v4.129 open point about id 9.

- v4.131: **Title / intro / ending flow ported (per TITLE_FLOW_ANALYSIS.md, DOS order: logo -> intro -> title -> game -> ending -> exit).** `EPoppleApp` gains `showTitle` / `showIntro` / `showEnding` + `startRequest`: the first screen is the intro, then the title; Start opens the Arena tab; the ending returns to the title. New `TitleView` / `IntroView` / `EndingView` / `TitleAssets` (SwiftUI). **Title art is the original composition, verified from the exe**: POP?TB.PCX (da1[54], 640x480, left strip with the "Electronic Popple" / "BYTE SHOCK!" logos) as the base and POP?TT.PCX (da1[55], 500x480, explosion) at x + 0x8c (140) — playTitle's putPixelVESA(x+0x8c, ...) and 140 + 500 = 640. The Titlexy.dat pixel-by-pixel reveal (239,488 steps) is NOT reproduced; the finished picture is shown statically. Menu labels are SwiftUI text (TITLE.PSP has no menu-label sprites, analysis #1): 1P GAME -> character select (SELECT.PSP portraits: sprite 0 pink "I Player" / sprite 1 blue "II Player" + label_1p) -> Arena Stage 0 (MAP000), Lv1, chosen character; CONTINUE disabled (no save yet — v4.132); 2P GAME disabled (iOS has no 2-player input); OPTION / CREDIT / README / EXIT omitted (EXIT has no meaning on iOS; OPTION is the Arena tab toggles for now; CREDIT*/ECRED*/JM* PCX not exported). The DOS key-settings screen (keySelectScreen1P) is skipped — iOS uses the touch stick/buttons. **Intro**: Byte.pop logo 10 frames x 0.45 s + Scene.pop 36 frames x 1.0 s as a slideshow (full FLI would be ~40 MB of PNGs; DOS is ~5.1 s + ~61 s, so the port is compressed), CD track 2, tap to skip (DOS: Enter/Esc/click). **Ending**: `ArenaScene.finishBoss()` gains a MAPOCK branch -> new `onEnding` callback (wired through ArenaView to the App) — it fires only after the MAPOCK_END dialog has finished, because the call site is `bossClearTimer > 240 && !dialogActive`; an `endingFired` flag stops the per-tick boss-clear check from re-firing it while the ending is showing. EndingView shows da6 20 frames x 1.0 s (~20 s, DOS ~37 s) then the 12 stills in exe order (ENF1/ED1/ED2/ENF2/ED3/ED4/ENF3/ED5/ED6/ENF4/ED7/ED8, fade 0.8 s + hold 2.0 s + fade 0.8 s each, ~43 s; the DOS tick rate is unconfirmed so the 100/320/100-tick timings are an estimate), track 17 from the start (the exe resumes it from the boss-fight position; that offset is not reproduced). **Product decisions (differ from DOS, not Android)**: tap-to-skip is allowed on the ending (DOS has no skip); ENF5 is NOT shown (the exe never writes 1 to DS:0x7bb3 on a fresh boot->ending path, so the original never displays it); the two ending voice WAVs (frames 225/236+) are silent (file names unconfirmed, analysis #6); after the ending the app returns to the title (DOS exits the program, which iOS cannot reproduce). **Assets**: loose files under Resources/Title/ (84 files, 3.2 MB — intro_logo 10, intro_scene 36, ending_fli 20, ending_stills 12, title_tb/tt, select 4), exported by new `tools/export_title.py` (PCX via export_warp.decode_pcx; SELECT.PSP via decode_psp3, the 0xFF fill rule — tools/psp.py still untouched); no pack rebuild (Library.data() falls back to loose files, project.yml bundles the GameData folder as resources; game1/game2/hd1 packs untouched, each still <= 20 MB). `Bgm.swift` unchanged — t02.m4a and t17.m4a were already loose in Audio/BGM. Logs (v4.128 GameLog, no changes to GameLog itself): INTRO start/done, TITLE show/start, ENDING start/done/trigger, TITLE start applied. **Still unconfirmed (needs a device run)**: Swift compile (no toolchain on this VM — bracket balance + asset references checked only); whether the title composition (TB + TT at +140) looks right on device; the SELECT portrait <-> character mapping is a guess (the exe labels them by player number, not by character); FLI internal palette vs the exe's external SCENE*/END* PAL swaps (frames 159/247/397/486/677 intro, 210 ending — samples used as decoded); intro/ending still timings (compressed vs DOS, tap-skip covers it); game over still resets the arena instead of returning to the title (DOS gameOver -> loadLogo -> title — not ported, separate work).

- v4.132: **Save + CONTINUE + game over -> title.** DOS save format (new disassembly this version, Popple.exe LE obj1 + symbols.json): SAVEDATA is 434 bytes (0x1b2), 10 slots — POPPLE01~05.SAV for 2P, POPPLE06~10.SAV for 1P ("wb"/"rb" filename pairs at DS:0x9db/0xc97; saveSavedData 0xeaf40 / loadSavedData 0xe9860 / initSaveSlot 0xec140; both allocate a 434-byte buffer and zero the pointer fields +0x17c/+0x180/+0x1a8 and SavePlayer+0x1ac; saveSavedData has no direct E8 call sites — called indirectly, presumably from playSaveZone). Layout confirmed from initSaveSlot (zeroes the whole struct: 4 bytes +0x00, 10 dwords +0x04..+0x2b, byte ranges to +0x157, dwords +0x178/+0x17c/+0x180, +0x180..+0x1a3, +0x1a4/+0x1a8/+0x1ac; the last 2 bytes +0x1b0/+0x1b1 are NOT zeroed) and the playLoadScreen1P setLoadData call sites (0x42a67 FAN, 0x42b81 CPU): two 20-byte player records — CPU +0x04 (level idx, +0x36 field, gems, stage code +0x14) and FAN +0x18 (level idx, +0x36 field, gems, PlayerNumber +0x24, stage code +0x28); keys at +0x158 (CPU) / +0x184 (FAN), 6 kinds 0x20-0x25 read from +8 into the array; items count +0x1a4, kinds ptr +0x1a8, counts ptr +0x1ac; stage code 1..7 selects the loader via jump tables (0x30d68 CPU / 0x30d84 FAN; the load-screen table DS:0x32b0 lists stage 1/2/3/4/6/7 loaders); character selector is SAVEDATA+0x04 (0 = FAN path, nonzero = CPU path, 0x42996 test — the earlier claim confirmed); level-index switch on +0x18 (0-2/3/4/5/0x61 branches; 0x61 likely Sp, unconfirmed); PlayPosition bytes +0x1b0/+0x1b1 (FAN +0x1b1 -> 0x7fa8 confirmed, CPU +0x1b0 -> 0x7fa0 inferred); the middle +0x2c..+0x157 holds 7 x 40-byte stage/event progress arrays (restored to BSS 0x7ac3/0x7aef/0x7b23/0x7b4b/0x7b73/0x7b9b/0x7bc3; 4 of them confirmed in the disassembled range at +0xb7/+0xdf/+0x107/+0x12f). setLoadData (0x17b10) restores level index (Player+0x88), gems (+0x53), +0x36, keys (addKey 0x88cf0) and items (addItem 0x88b50, skipping kind 50) — HP, position, lives and score are NOT restored. Unconfirmed in DOS: Player+0x36's meaning (SAVEDATA+0x08/+0x1c dword; no .SAV sample exists to check), the per-byte meaning of the progress arrays, the exact fread/fwrite helpers (CRT, 0x1203cb/0x1206ea), and saveSavedData's indirect call path. iOS design (deliberate deviations, not DOS): single auto-save slot as versioned JSON (Documents/EPoppleSave.json, new SaveStore.swift) instead of 10 DOS slots — the port has no slot-select UI; auto-save on stage entry (stage didSet) and on level-up completion; the flat arena ("") is never saved; CONTINUE (TitleView) shows character/Lv/stage/lives and restores the run at the stage entry (fresh spawn, full HP, saved inventory/lives/gems/score/keys/cards/bombs/mines/rockets + 0x7bb1 flag); lives/score/0x7bb1 are port extensions (DOS does not store them). Restore ordering matters: reset() always clears lives/score (and inventory when carry is false), so restoreSave assigns the saved fields AFTER the stage reset, with an isRestoring guard so the stage didSet's auto-save does not overwrite the file with the wiped state; continuing INTO the special room clears the flag, like a fresh room entry (exe state 2). Game over: attackPressed's dead branch now fires onGameOver -> title (DOS gameOver -> loadLogo -> title; resolves the v4.131 open point); the save is NOT cleared, so CONTINUE resumes at the saved stage entry; with no handler (Arena tab standalone) the old reset() behavior is kept. Trade-off: starting a new game overwrites the continue point (one slot; DOS kept 10) — the title warns about this under 1P GAME. Still unconfirmed (needs a device run): Swift compile (no toolchain on this VM — bracket balance checked only); CONTINUE restore on device (stage-entry spawn, inventory, level-up destination after a Sp continue); whether the auto-save fires at the right moments (log lines SAVE auto / SAVE continue); game-over -> title flow.

- v4.133: **Save slots 1 -> 2 (user decision 2026-12-10; no confirm dialog).** The v4.132 trade-off is resolved: starting a new game no longer silently kills the continue point. SaveStore now has two slots, one JSON file each — Documents/EPoppleSave1.json and EPoppleSave2.json (SaveData gains a `slot` field, default 1; the filename is authoritative — load(slot:) overwrites the stored field, so v4.132 files without the field still decode). Slot rules: auto-save always writes to the current run's slot (ArenaScene.activeSlot — set by ArenaView when a title Start is applied: a new game takes the first free slot, or the oldest save's slot when both are full via SaveStore.slotForNewGame(); a continue takes the saved run's slot; standalone Arena-tab play keeps activeSlot = 1, the v4.132 behaviour). CONTINUE lists every saved slot on the title (one save = one CONTINUE button, two saves = CONTINUE 1 / CONTINUE 2, each with character/Lv/stage/lives); the "new game overwrites the save" warning under 1P GAME now appears only when both slots are full ("저장이 2개 다 있으면 새 게임은 가장 오래된 저장을 지웁니다"). Migration: a v4.132 single-slot file (EPoppleSave.json) is moved into the first free slot (slot 1, else slot 2; discarded only if both slots are already full) on the first loadAll(), and the legacy file is deleted afterwards — an existing continue is never lost by the upgrade (log line "SAVE migrate legacy -> slot N"). Game over keeps the save (v4.132 behaviour). Auto-save timing (stage entry / level-up) and restore semantics (stage-entry fresh spawn + inventory restore, isRestoring guard) are unchanged. Still unconfirmed (needs a device run): Swift compile (no toolchain on this VM — bracket balance checked only); the two-slot flows on device (continue from slot 2, new game into the free slot, oldest-slot overwrite when both are full, legacy migration on first launch after the update).

- v4.134: **Remaining SFX WAVs extracted from da2 + packs (47 files).** List check first: the v4.129 missing list (46 files) was verified against the packs — all 46 were still absent — and one more byId file was missing from both the list and the bundle: PIANO_DO (id 75). So 47 files were extracted, not 46 (the v4.129 list already included FLOOR, the fileFor default for id 98). Extraction: new `tools/extract_sfx.py` reads the da2 directory header-only (u32 count at offset 2, 21-byte records: u32 offset, u32 size, 13-byte encoded name) and seeks to each entry — no whole-file load. Every entry was verified as RIFF/WAVE, then converted with ffmpeg to FLAC (22050 Hz mono s16, same as the v4.129 extracts). WAV 1,317,058 bytes -> FLAC 1,015,714 bytes. Name decoding: dosarc.py's 0x37 is decoded as '_' — inferred, not in dosarc.py: da2 entry 62 is the only PIANO?DO entry and the exe loads it into WavSlot 75, which Sfx.swift names PIANO_DO (v4.129 confirmed every WavSlot store, so the id names the exact da2 entry; PIANO1/PIANO2 are the adjacent entries 60/61). Packs: the loose Resources tree holds only 102 files (BGM/Title loose files), so the packs were extracted first (36,307 files) and the 47 FLACs added, then `make_pack.py --verify` (same method as v4.129). game1 6,792 -> 4,673 files (19,999,800 B), game2 12,442 -> 14,608 files (9,987,245 B), hd1 unchanged (md5 identical, not in the delivery zip); total 36,354 files, every pack <= 20 MB, `--verify` passed. Counts shift because game1 sits at the 20 MB limit — the new Audio files sort first, so files spill from game1 into game2. All 95 Audio files are now in game1, and all 91 byId files (88 byId entries, B1FALL shared by ids 77/78, plus stage-dependent IRONDOOR/SPDOOR/FLOOR/BOSSLAGH) are in the bundle — `playSound(id:)` is no longer silent for a missing file (unloaded ids still fall back to JUMPS1, by design). Sfx.swift untouched (the v4.129 mapping was already correct; the silence was an asset problem, not a mapping problem). Still unconfirmed (needs a device run): Swift compile N/A (no Swift changes); that the new sounds are actually audible on device.

- v4.135: **Build fix (Xcode error from the 2026-12-11 GitHub Actions log).** The build failed with one error: `ArenaScene.swift:1522:65: cannot find type 'EnemyKind' in scope` in `spawnHP` (added in v4.129 for the Motor HP variant). `EnemyKind` is a nested type inside `ArenaConfig` (line 61), so the bare name does not exist at file scope; the parameter type is now `ArenaConfig.EnemyKind`. The two call sites (stageSpawn, lines 1546/1557) already pass `cfg.enemies[...]` values of that type, so no other change was needed. The log's "(3 failures)" all came from this single error (the failed CompileSwift task and its dependents); no other errors were reported across the 17 Swift files. A remaining warning (`guard let f = floorMap` unused at line 1299) does not fail the build and was left alone.

- v4.136: **Final boss invisible during the intro dialog (MAPOCK).** The boss node was created in `reset()` but `ActorNode` starts empty (frameIndex -1, no children), and while `dialogActive` the tick function returns early after `stepDialog()`, so `stepEnemies()` — the only place that positions and shows enemy nodes — never ran until the dialog ended. The MAPOCK intro dialog therefore played with no boss on screen. Fix: position the boss node and show its idle/walk-base frame at spawn time (Ocking2: frame 1596, the exe ctor frame). The boss now stands visible during the dialog; once the dialog ends `stepEnemies()` takes over as before. Same fix applies to the other boss stages (no intro dialog there, so they were only invisible for the first tick).

- v4.137: **Flying final boss can no longer be hit from the ground (port deviation, user-reported).** `applyPlayerHits` ignored the enemy's lift, so a ground attack damaged Ocking2 even while it was flying at lift 80. Verified against the exe: the DOS hit test (`PlayerCPU.scanCatch`, addr 0x4FF60, file 0x86560) requires hitpoint.y in (tgt.y - tgt.h - tgt.z, tgt.y - tgt.z) — the target's z (+0x2d, confirmed as height above ground from the frame-part write at addr 0x10434E (file 0x13A94E) and the hit-point computation) shifts its whole body box up, and Ocking's fly handler (file 0x13A8A8, jump-table state 5, CS 0x1042a8, z += 2/tick up to 410) also clears the hittable flag (`+0x35 = 4`) while airborne, restoring `+0x35 = 1` on landing. So in the original the boss must land before it can be damaged — the user was right. Fix: the vertical span in `applyPlayerHits` now rides up with `e.lift`. Only Ocking2 ever has lift != 0, so other enemies are unaffected; the boss stays hittable while lift is small (early fly / late drop, within the 24 tolerance). Verification notes (corrected in v4.141): symbol `addr` in symbols.json is CS-relative, not a file offset — file = addr + 0x36600. The Ock jump table is at CS:0x103ff4 (file 0x13A5F4, 75 entries), and `W?process$:Ocking` (addr 0x104120, file 0x13A720) IS the Ock state machine; the fly handler (state 5) is at CS 0x1042a8 (file 0x13A8A8). The v4.137 note claiming otherwise read file 0x103ff4 as if it were the table address. Related but NOT changed: the exe also raises the attacker's hit point by the attacker's z, so a jumping player can reach a low-flying enemy; the port's `hy = py + hp.y` ignores the player's jump height `pz` — a separate decision, since it changes jump-attack behavior for all enemies.

- v4.138: **Jump attacks now reach elevated enemies (exe-faithful, user-requested).** The player's hit point ignored jump height (`hy = py + hp.y`), so jump attacks only ever hit at ground level. The DOS hit test (`PlayerCPU.scanCatch`, file 0x4FF60) computes hitpoint.y = att.y + part.y - att.z — the attacker's z raises the hit point — so a jumping player can reach a low-flying enemy. Fix: `hy = py + pz + hp.y` (the player node is drawn at py + pz, so the hit point must be too). Combined with v4.137 (target lift), a jump attack can now catch Ocking2 while its lift is still small (early fly / late drop), but not at full lift 80. Debug overlay updated to match: the hit-point dot uses py + pz, and enemy body boxes are drawn at e.y + lift.

- v4.139: **Warp select screen connected (TelephoneCard -> loadWarp/playWarp).** Entry: the new CARD button calls `cardPressed()` — only on a warp cell (floor-cell attr byte at cell offset +6, `(attr >> 2) == 1`, `Floor.attr()`) and only with a TelephoneCard (item 0x34) in hand; anywhere else nothing happens and the card is NOT consumed (exe `ItemSelectScreen::process2`, 0x88850-0x88934: using 0x34 or 0x32 on a warp-attribute-1 cell only). The screen is a SpriteKit overlay in `ArenaScene` (world paused like a dialog): `Stages/WARPMAP1.png` (640x400, scaled to the 480x270 scene) + one marker per active destination (WARP preview sprite 2n-2 colour when selected, 2n-1 grey when not; inactive destinations not drawn) + the WARPK destination label below it (frame (n-1)*9, bobbing through its 8 animation frames). Selection moves with the joystick through the DOS neighbour graph (3 is the hub; 1-3-5 and 4-6 are vertical chains) or by tapping a marker; ATTACK (or tapping the selected marker) confirms and runs the existing warp fade (`stepWarp`, now generalised with `warpTarget`/`warpTargetCode`) to the chosen stage. Sounds: WARPST (id 24) on open, WARPEND (id 25) on confirm. Active = visited: entering a stage marks its warp number (SaveData.warpActive, persisted in the save; a pre-v4.139 save gets the continued-into stage marked on restore). The Megatron pad still bypasses the screen straight to Boss 4 (unchanged). Warp cells (map coords): MAP000/001 x232-264 y1080-1088, MAP002 x1376-1408 y992, MAP003 x752-784 y872, MAP004 x544-576 y1656, MAP006 x1240-1272 y1312-1320, MAP007 x24-56 y1104. Exe evidence (file = VA + 0x36600, see the addressing correction below): `loadWarp` VA 0x382e0 (file 0x6E8E0) loads WARPMAP1.PCX (da1[73]) + WARPSPR set 0x72 + WARP.NFS (da3[110]) / WARPK.NFS (da3[111], default when DS:0x6ba4 == 0); `playWarp` VA 0x384f0 (file 0x6EAF0) shows the map with the cursor as viewport origin, confirm via Enter 0x1c / Space 0x39 sets the next loader per WarpPosition (1 MAP001, 2 MAP002, 3 MAP003, 4 MAP004, 5 MAP006, 6 MAP007; MAP000 not selectable); `putWarpSprite` VA 0x38430 (file 0x6EA30) draws the markers; the active flags live in the WarpStage table (DS:0x7c14, 8 entries x 25 bytes; +0 active, +1/+5 marker X/Y, +9/+0xd cursor X/Y) and are saved at DOS save +0x2c. Labels decoded from the NFS frame data: WARP (English) 1 REDBOARD, 2 YELLOWBOARD, 3 FACTORY, 4 MT??UN? (font sprites 75/58/59 not yet read), 5 NAMELESS MOUNTAIN, 6 MULTIMEDIA; WARPK (Korean, the default) has 6 labels of 4-5 syllables each, used by the port. **Addressing correction (found in this version's analysis, affects the v4.137/v4.138 citations): `symbols.json` `addr` is a link-time VA, NOT a raw file offset — obj1 file offset = VA + 0x36600 (proved by the jump table at CS:0x382c4/file 0x6E8C4 holding VAs 0x38352/0x3836c/0x38386/0x383a0/0x383ba/0x383d4 whose handlers sit at file 0x6E952/0x6E96c/0x6E986/0x6E9A0/0x6E9BA/0x6E9D4). So v4.137's "scanCatch file 0x4FF60" is really VA 0x4FF60 (file 0x86560, re-verified there: +0x2d = z, +0x35 = hittable flag) and the Ock fly handler IS at file 0x13A8A8 (jump-table state 5, CS 0x1042a8 — the v4.139 note calling that offset string data was wrong; corrected in v4.141), and the +0x35 conclusion is independently confirmed by scanCatch. The v4.137/138 fixes themselves are behaviourally confirmed by the user on device; only the cited addresses were wrong. Still guessed/unconfirmed: marker pixel coords (not in the exe/save — runtime BSS with no static writer found; the port places them from the navigation graph's geometry), the label->destination order (assumed label n = destination n), the key-pair->direction mapping (A=Up, B=Down, C=Right, D=Left, inferred from keycontrol's config order — flip it in `warpNeighbours` if a direction feels swapped), WARPST-on-open / WARPEND-on-confirm (inferred from the names + the pad's use of 0x18), the per-destination palette switch (0x15-0x1a, not ported — the PCX's baked palette is used), and the MAP004 warp-flag writer (no direct write to 0x7c78 found by any pattern). Port adaptations (not DOS): whole-map view instead of the scrolling 320x200 viewport, markers at 0.5 scale, tap-to-select/confirm, no cancel (DOS has none — confirming the current stage re-enters it), and the screen refuses to open (card kept) when no destination is active yet (MAP000 first run).

- v4.140: **Final-boss intro dialog bubble now points at the speaker (user-reported).** Root cause was not the bubble art: the TalkBox frames and all 10 MAPOCK DLine values were verified byte-for-byte against the exe (`OckStageControl::process`, jump table at CS:0x10333C; TalkBox ctor stores x/y and `show` adds them directly to the framebuffer with no camera involved — (x,y) are DOS 320x200 screen coords). The port's MAPOCK spawns were wrong: player (60,320) / boss (350,220) instead of the exe's player (165,169) / boss (323,169) (`initViewPlayerBossOck` calls `initPosition(player1, 165, 169)`; the OckStageControl ctor puts Ocking at (323,169)). So every player-speaking line's tail pointed at empty space (tail-tip gap 165-167 vs 44-55 in DOS) and the fight opened 307 apart instead of 158. Fix: `bossStages["MAPOCK"]` → ("Ocking2", 323, 169, 165, 169), and `showDialogLine` now scales the DOS-screen offset to the 480x270 viewport (`(l.x - 160) * 1.5, (100 - l.y) * 1.35`) — the old (-160+x, 100-y) assumed a 320x200 viewport. Gaps after the fix: 27-66 (DOS: 32-55). Also explains the screenshots: shot 1 is line 1's second utterance ("이제는 도망가지", the PLAYER speaks — left tail is correct, just detached); shot 2 is line 2's end frame ("....", the BOSS speaks — right tail). Line 1 is two utterances (boss, then player) separated by a blank frame; blank frames mid-line elsewhere are exe-faithful, not a bug. Camera stays locked at (64,16) for the whole MAPOCK stage in DOS — the port does not lock it (optional refinement, not shipped: it would show ~16 units of dark background on the left). Not re-verified: MAPOCK_END DLine values, other bossStages spawns (MAPBOSS1/2/4 — same class of error possible). Side finding (not changed): the exe drops both actors in from above at stage start (player +0x2D=480, boss +0x2D=364); the port does not.

- v4.141: **Remaining boss-stage spawns corrected (same class of error as v4.140 MAPOCK).** All four player starts were guesses and all were wrong; MAPBOSS4's boss was wrong too. Verified from the exe (file = symbols.json addr + 0x36600; `initPosition` stores [obj+0]=edx (x), [obj+4]=ebx (y), file 0x3DFD0): MAPBOSS1 player (45,330) → (94,284) (`initViewPlayerBoss1`, file 0x5A990: edx=0x5e, ebx=0x11c; also sets +0x2d=450 drop-in z, state 0x42); MAPBOSS2 player (45,374) → (31,374) (`initViewPlayerBoss2`, file 0x5AAB0: edx=0x1f, ebx=0x176; y was right, x was the guess); MAPBOSS4 player (150,340) → (241,288) and boss (450,330) → (378,319) (`initViewPlayerBoss4`, file 0x5AB20: edx=0xf1, ebx=0x120; `initBoss4Stage`, file 0x120FB0, writes [this+0]=0x17a, [this+4]=0x13f to the MegatronBoss object, HP 600 at +0x3a, vtable 0xf39e0). Bosses already right, re-verified: MAPBOSS1 (340,306) from the `BossStage1Control` ctor (file 0xAB060: Boss1 ctor with edx=0x154, ebx=0x132, HP 0x78), MAPBOSS2 (246,357) from the `ControlMotorBoss` ctor (file 0xE8440: MotorBoss ctor with edx=0xf6, ebx=0x165; the MotorBoss ctor itself stores [this+0]=edx, [this+4]=ebx, HP 0x168=360 at +0x3a, file 0xE3D90). Bonus find (same class, not in bossStages): MAPBOSS3 player start (45,260) → (94,254) (`initViewPlayerBoss3`, file 0x5ADE0: edx=0x5e, ebx=0xfe; +0x2d=0x1e0, state 0x42), also fixed. MAPOCK_END dialog values re-verified: all 5 TalkBox calls in `OckStageEndControl::process` (file 0x139FD0) match the port exactly — (86,155,192,203,5), (100,160,205,224,5), (85,154,226,248,8), (87,152,250,261,8), (86,156,263,283,8); no change. **Second addressing correction (supersedes the v4.137 note and the v4.139 sub-claim):** `W?process$:Ocking` (addr 0x104120, file 0x13A720) IS the Ock state machine — it dispatches via a jump table at CS:0x103ff4 (file 0x13A5F4, 75 dwords, all pointing into the function; state 5 fly → CS 0x1042a8, file 0x13A8A8; state 0x0c → CS 0x105288, matching BOSS4.md's 0x115288 VA). The v4.137 note was wrong because it read file 0x103ff4 as if it were the table address (the table address is CS-relative, so its file offset is 0x103ff4 + 0x36600); the v4.139 note calling file 0x13A8A8 "string data" was likewise wrong — that offset holds the fly-frame code (1437+t%21). The "0x13A000 region" is just this function's file range (0x13A720..0x13BC20). BOSS4.md's correction paragraph and jump-table citation were fixed in place; the v4.137/v4.139 ARENA.md entries' wrong sentences were corrected with a v4.141 marker. Clean rule going forward: **file offset = symbols.json addr + 0x36600** (addr is CS-relative; linear VA = addr + 0x10000).

- v4.142: **Special-room dialogue ported (MAPSPCL).** Text source found: the special-room loader (the function that registers `0x106800` as the callback in `[0x6bdc]`; `0x106800` calls the `ControlSpecialRoomEvent` ctor at addr 0x106e40, file 0x13D440) loads `FontFrameInfo` (DS 0x79b4) via loader `0x3f70` (file 0x3A570) from da3[79/80/81] = TALKSPEX / TALKSPJX / TALKSPX.MFM, and `FontFrame` (DS 0x79f0) via loader `0xf80` (file 0x37580, slot 5) from da4[83/84/85] = FNTSPEX / FNTSPJX / FNTSPX.PSP; language flag DS 0x6ba4: 0 → Korean (81/85), 1 → English, else → Japanese. `showFixedFontFrame` (addr 0x6190, file 0x3C790) draws frame [+0x23] through `putFixedSprite` (addr 0x15d0, layer 5). `ControlSpecialRoomEvent::process` (addr 0x106ed0, file 0x13D4D0) states 7 and 12 are the 1P dialogs: state 7 (pre-level-up) 5 pages — frames 300–312, 314–327, 329–337, 339–355, 357–360 — all at bubble (106,190); state 12 (post-level-up) 2 pages — frames 362–368, 370–394 — also (106,190). Typewriter: frame = base + counter/5, clamped to the page end; Enter fast-forwards (counter += 0x8c) then advances — exactly the port's `stepDialog`/`advanceDialog`. Korean text, rendered from TALKSPX.MFM + FNTSPX.PSP with STAGE1.PAL and read visually: "오... 여긴 어디지?" / "대단해... 정말 근사하군." / "음? 이상해..." / "방금 저놈이 움직인것 같은데...?" / "어잇!" — then after the level-up: "놀래라..." / "메가트론이 말했던 전설의 강한힘이 이걸지도 모르겠어." Implementation: new set TALKSPX exported with `tools/export_talk.py` (397 frames, 59 sprites) into game2.pack (game1 is full at 19,999,800 bytes; `Library` searches every pack); `dialogs["MAPSPCL"]` (5 lines) and `dialogs["MAPSPCL2"]` (2 lines), both at (106,190), sp 5; `stepSpecialRoom` plays MAPSPCL in the t<160 gather phase and MAPSPCL2 after the level-up flash (t>=360, levelUpT==0) before the fade; while a dialog is up `step()` returns early so spclT freezes — the room timeline pauses exactly like the exe's state machine waiting for Enter; ATTACK advances (`attackPressed` checks `dialogActive` before `locked`); `spclDlg1Done`/`spclDlg2Done` reset on room entry so a re-entry replays the dialog; if the TALKSPX set is missing the dialog is skipped rather than stalling the room. The 0x7bb1/H1 logic is untouched. Not ported: the room background event-frame animation (SPECIAL.MFM, states 8–9, `setSpecialRoomPalette` flash) — the port keeps its static room + white-flash overlay; the 2P dialog groups (states 5, 6, 10, 11) do not apply to the 1P port. Unconfirmed on device: bubble position/readability at the 480x270 scale, dialog timing against the fade-in.

- v4.143: **ItemDrinkHot frame fixed + MAP001 KeyDisk quest ported.** (1) ItemDrinkHot: the exe `ItemDrink` ctor (file 0x76C40) sets the frame base from the ctor value — 0x50 (80) → base 0x4e (78), else 0x2c (44) — and the process (file 0x76D00) animates frame = base + (t/3) % 33, so the hot drink's base is 78, not 44. Port: `itemAnim["ItemDrinkHot"]` (44,33) → (78,33). Verified visually: ITEM17 frame 78 is the same cup as frame 44 with a red (hot) checker instead of blue (cold). (2) KeyDisk quest (MAP001): `KeyDisk` ctor (file 0x8ACD0) frame base/count by disk id — 55: 565/12, 56: 578/12, 57: 591/12, 59: 1355/12, 60: 1370/6, 61: 1377/28, 62: 1452/12, 63: 1465/16, 64: 1550, 65: 1558/8 — all ITEM17 frames (565 renders as a floppy disk; the ctor's putSprite pedestal 265/266 is a 12x5 checker shadow, not drawn, like other items' shadows). `KeyDisk::process` (file 0x8AE40) on pickup calls `addKey$` and spawns `EffectArrowSign` — 55 → (475,1079) flag DS:0x7ac6, 56 → (171,735) flag DS:0x7acd, 59 → (1036,1015) flag DS:0x7b13, 60 → (40,895) flag DS:0x7b17, 61 → clears DS:0x7b12 only, 62 → (1095,1048) flag DS:0x7b32, 63 → (2441,887) flag DS:0x7b33, 64 → flag DS:0x7bc8. `EffectArrowSign` ctor/process/show (files 0x68EA0/0x68ED0/0x68F20): four ITEM17 triangle sprites (177 down, 178 right, 179 up, 180 left) around the show centre (edx,ecx) — (475,1012) for disk 55, (171,482) for disk 56 — bobbing with the ArrowMove table (DS:0x2c18, file 0x153218 = [0,1,2,3,4,5,5,4,3,2,1,0], frame = table[(t/2)%12]); it lives while *flagPtr != 0. `createObjects1` (file 0x2C600+) gates the elevator at spawn time: DS:0x7ac5 → ControlKey1Stage1, DS:0x7ac4 → KeyDisk 55 at (300,1160), DS:0x7ac6 → arrow, DS:0x7ac6 != 0 → skip the Elevator (448,1080) + Backobj (462,1079) + floor raise (cells to height 404). `KeyProcess` (file 0xC4B60, from `A_UseKey`): id 55 → Elevator (448,1080) lo 342 hi 382 + Backobj + floor writes + clear DS:0x7ac6 (arrow dies); id 56 → Elevator (144,736) lo 533 hi 572 + clear DS:0x7acd; id 59 → Elevator (1008,1016) lo 730 hi 770; id 61 → DS:0x7ad2 = 2. No code anywhere writes DS:0x7ac6 = 1, so it must be 1 from the start (data image) — that is what lets the arrow live after pickup. Implementation: `keyDiskQuests` table (MAP001 only: 55 at (300,1160), 56 at (836,662)); KeyDisks spawn from `Library.spawns` via `rebuildItems` (ITEM17, per-disk base, animated base + (itemTick/3) % n like the exe); pickup → `onKeyDiskPickup` spawns the arrow sign (4 ITEM17 triangles at the exe offsets, `stepArrowSigns` bobbing) and sets the quest elevator's `Elev.active` (new flag; `stepElevators` skips inactive elevators so they stay put at lo); arrows are cleared on `rebuildItems`. No pack changes — ITEM17 JSON is in game1.pack, its sprites in game2.pack. Deviations (no A_UseKey in the port): the elevator starts on pickup rather than on key-use, the arrow persists for the stage session instead of dying on use, and the KeyProcess floor raise is not applied (no gameplay effect in Arena mode — every non-wall cell is walkable). Not ported: MAP002/003 disks 59–64 (their KeyProcess branches for 60/62/63/64 and ControlKey*Stage2/3 spawns still need verification); the disk is visible from stage start (the exe gates it behind ControlKey1Stage1's camera check, x > 150); the arrow sprite anchor uses the port's (0,1) top-left convention (the exe putSprite record offsets were not decoded). Unconfirmed on device: arrow position/readability at the 480x270 scale, elevator gating behaviour in MAP001.
