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

## v4.128 — 로그로 진단합니다 (일일이 체크하지 않아도 됩니다)
- 평소대로 플레이만 하세요. 앱이 `Documents/launch.log`에 플레이 기록을 남깁니다 (레벨업, 스페셜 룸, 스테이지 이동, 아이템, 사망/부활, 보스, 빠진 리소스 폴백).
- 뭔가 이상하면 파일 앱 → EPopple → `launch.log`를 보내주세요. 로그만으로 원인을 찾습니다.
- 아래 체크리스트는 참고용으로 남겨둡니다. 하나하나 확인할 필요는 없습니다.
- 로그는 1MB가 넘으면 오래된 앞부분을 잘라 최근 ~500KB만 유지합니다.

## v4.43 items (guessed effects)
- ItemSpeedGlove1 / ItemRoller1: walk speed +40% each (max x1.8). exe: they add inventory types 0x23 / 0x25; the real factor is not read.
- ItemTimeWatch1: all enemies frozen for 1000 ticks (exe sets player +0xf7 = 1000; only the HUD `Timeclocktime` object reads it in the code I traced, so the real effect is unknown).
- ItemJumpShoes: pickup only (sets player +0xf9 = 1000 in the exe; no jump move in the port). ItemRocketPunch: still not spawned. (Corrected later: ItemDrink = -80 on the heat gauge, v4.55; ItemBonus = 1UP, v4.56b.)

## v4.47 heat gauge
Attack spam should now tire the player: with 3-hit combos each combo adds about 3-6 heat, standing cools 1 per 16 ticks, so after ~15 combos in a row the player gets a `A_Tired` pause (HUD shows HEAT n). If this feels too punishing, check whether attacks should add heat per hit or per combo (the exe adds 1 at the start and 1 on connect).

## v4.48–v4.56 checklist (Arena tab → Mode menu)
| Mode | What to check | Guessed values |
|---|---|---|
| Stage 1 / 2 | **Diod** walks to you, dashes when you stand 30–100 px away on its row, explodes on touch (10 dmg) | HP 10, dash trigger gate + 75 tick cooldown, spawn from edge in Flat arena |
| Stage 2 | **DiskSaw** floor traps (timings 90/90/3, damage 5) | all timings, damage |
| Stage 4 | one **BigRock** at about (560,1168): 4 stages, breaks only with a hit > 20 in the last stage | hit box ±42/±18, block box ±26/±8 |
| Stage 6 | 11 **BigRock** (25→20→15→10 HP); (1352,1728) drops 10 mines, (264,1712) 5 bombs, (192,1552) 12 mines, (280,1688) a Drink | drop position (rock y−6), boxes |
| Stages 1, 6 | **ItemDrink**: HEAT drops by 80 (gradually, 1/tick) | none (value from the exe) |
| any | **ItemBonus** = 1UP (HUD ` xN`); death → ATTACK revives in place while lives > 0 | 60 tick invulnerability after revive; the exe revives automatically |
| Stage 4 boss / Ock | see BOSS4.md (Ock loop, transform, heat) | Ock speeds, lift, weights, slam damage |
| Flat arena | Banana (BANANAX, speed 256/64) chases; Diod in the Enemy mix | Banana HP 30, damage 4 |

## v4.57–v4.65 checklist
| Where | What to check | Guessed values |
|---|---|---|
| Boss 1 / Ock stage | intro (and Ock ending) dialogs; ATTACK advances, first press finishes typing | bubble screen position (320×200 centred in 480×270) |
| MAPBOSS3 | Boss 3 corridor dialog when you reach x≈1450 | trigger x, no scripted walk/camera |
| MAP007 | vent dialog at x 1700–1800 | trigger, which of the 2 position variants |
| MAP001 / 002 / 004 | HintMan / HintVideo / HintDenser dialogs when you walk up to the NPC | trigger box 80×100; Denser frames 940–952 skipped |
| MAP000 / 001 | Trash1 paper scraps lying on the floor, coloured by variant, flutter 14-frame loop (needs game4.pack) | per-scrap phase offset; no fall/wind |

## v4.75–v4.79 체크리스트
| 버전 | 확인할 것 |
|---|---|
| v4.75 점프 | JUMP 버튼: 정점 48px/32틱, 점프 중 이동, 구덩이 위 통과, 구덩이/벽 위 착지 시 도약 전 위치로 복귀, 피격 시 취소, 점프 효과음(JUMPS1) |
| v4.76 Stage 4 | 시작방에서 구덩이(96px)를 건너 바깥으로 나가는지, BigRock(560,1168)까지 도달 |
| v4.77 CaveGate | 동굴 문(744,864) 앞 x 744–784 / y 880–900 에서 60틱 서 있으면 Boss 3, 클리어 후 Stage 4 (764,900) 복귀 |
| v4.78 SpecialKey | Stage 4 바위를 부수면 HUD "KEY1" (임시 표시) |
| v4.79 TelephoneCard | Stage 4 (1164,2226) 카드 애니메이션, 습득 시 "CARD1" |
| 미해결 | ~~SunkBlock(프레임 번호 396/605/668/747 이 BACKST4 109프레임 밖 — 전역 프레임 테이블 미해독), 바닥 높이 차, 추락 데미지, SpecialKey 스프라이트~~ — v4.127에서 해소: 396/605/668/747은 프레임이 아니라 높이(hi)였고, 진짜 프레임은 MAP004=13, MAP007=109(PSP 스프라이트 인덱스). SpecialKey는 ITEM17 프레임 1491/1505/1519/1533/1547에 있음. 남은 미해결: 바닥 높이 차, 추락 데미지 |

## v4.80–v4.84 체크리스트
| 버전 | 확인할 것 |
|---|---|
| v4.80 Heights | "Heights" 스위치 ON: MAP002 에서 점프로 높은 곳 오르기, 가장자리에서 낙하, 높은 칸 위 착지, 구덩이 40틱 낙하 시 도약 지점 복귀. 점프/낙하 중 공격 불가. **OFF 일 때 4.79 와 동일해야 함** |
| v4.81 Elevator | Heights ON: MAP001 (448,1080), MAP002 (1008,1016)/(616,896) 발판이 40px 왕복, 올라타면 같이 이동. MAP001 발판은 KeyDisk(55/56) 줍기 전에는 정지, 줍고 나면 움직임 (v4.143; MAP002/003은 아직 항상 움직임) |
| v4.82 SunkBlock | Heights ON: MAP004 블록 위에 서면 틱당 1px 가라앉고(하한 lo), 내려오면 복귀. 시작방(54,2336)에서 블록을 이용해 이동 가능한지 |
| v4.83 달리기 점프 | 이동키 누른 채 JUMP = 약 160px(추측) / 서서 JUMP = 약 100px. MAP000 서쪽 136px 구덩이(맵 y≈1092, x 2536–2670)를 건널 수 있는지 |
| v4.84 대사 | 메뉴에서 스테이지를 다시 고르면 대사 재생 / 게이트·보스 이동 후에는 1회만 |
| 보류 | 스페셜 룸(MAPSPCL) 진입, Stage 6 열쇠 문, 발판/블록 스프라이트, 적·아이템의 높이 |

## v4.93 gems / level-up
- Kill enemies: about 2 of 3 kills leave coloured discs (cyan 1, green 2, yellow 3, magenta 4); walk over them after a moment to collect. HUD shows `GEM n/50` at Lv1.
- Picking gems also eases the heat gauge a little (-10 each).
- At 50 gems (Lv1) the level becomes 2 (picker follows), HP kept; 130 / 280 / 500 for the next ones. At Lv5 / Sp the GEM text disappears.
- Strong enemies (Chip, Mouse, Enter, Piano, Motor) leave a ring of small gems around a big one.
- Changing the Level picker by hand still resets the fight as before.

## v4.94 random item drops
- About 1 in 3 kills drops an item instead of gems: mostly Bomb/Mine/Drink, rarely Energy, sometimes Power/Speed Glove, Rocket, Roller.
- Pick up in the flat arena too (items now work outside stage mode). "Hot" drink raises the heat gauge by 80 (guess).

## v4.97 gem lifetime
- Uncollected gems flicker after ~2.7 s and vanish ~0.7 s later (102 ticks at 30 fps in total). Gems collected in time still count.

## v4.98 level-up animation
- At 50 gems (Lv1) you stop for ~5 s: "LEVEL UP!" floats above you, rings pop around you, then the level changes. Controls are ignored meanwhile; you are not hurt.
- If you are jumping/attacking when the gems reach the need, the animation starts as soon as you are idle on the ground.

## v4.100 special room
- Needs a SpecialKey (break the Stage 4 rock, v4.78 checklist). In Stage 6 walk to x~303, map y~1550 (the door wall at x 48-220 is the blocked 1999 line next to it): controls lock ~6 s, screen goes to the special room, fades in, the white flash pulses and "LEVEL UP!" plays, fade to black and you are back in Stage 6 one level higher.
- Stage menu -> MAPSPCL also plays the room and returns to Stage 6.
- Report: is (303,1550) reachable? Does the camera show the small room centred?

(v4.101) The key-door spot in Stage 6 is reachable with Heights OFF (default). With Heights ON the cliff stops you - if you test that, report where you get stuck.

## v4.106 체크리스트 (Megatron 워프 발판)
- [ ] Stage 6(MAP006) 지도 (584~632, 1144~1160) 계단식 단상 맨 위에 오르면 "WARP -> Boss 4" 표시, 조작 잠김, 약 1.5초 뒤 검게 페이드 후 Boss 4 방으로 이동한다.
- [ ] Boss 4 클리어 후 Stage 6 으로 돌아온다.
- [ ] 단상 아랫단(1292 이하)에서는 발동하지 않는다.

## v4.110 체크리스트 (레벨업 글자 이동)
- [ ] 레벨업 시 LEVEL UP! 글자가 화면 위쪽 왼쪽 밖에서 가속해 들어와 중앙 왼쪽쯤에 멈추고, 레벨업 후반에 오른쪽으로 날아가 사라진다.
- [ ] 글자는 플레이어를 따라다니지 않고 화면에 고정이다.

## v4.111 체크리스트
- [ ] 레벨업 글자가 노란 글꼴이 아니라 게임의 실제 "LEVEL UP!" 그림 글자로 보이고, 글자 간격이 고르다(LEVEL 과 UP! 사이는 조금 더 넓다).

## v4.112 체크리스트
- [ ] 레벨업 시 LEVEL UP! 그림 글자가 위에서 들어오는지(v4.111 에서 안 보였다면 이번 수정 확인).
- [ ] 플레이어 머리 위에서 보석(레벨별 모양) 회전 애니메이션이 약 7초 재생되고 레벨업이 끝난 뒤에도 잠시 이어진다.
- [ ] 보석 그림 위치/크기가 어색하면 알려 주세요(프레임 원점 처리 미검증).

## v4.113 체크리스트
- [ ] 레벨업 동안 플레이어가 서 있는 포즈가 아니라 회전/전기/빛이 도는 전용 애니메이션(약 2.5초)을 보여 주고, 끝나면 다음 레벨 캐릭터로 바뀐다.
- [ ] FAN 캐릭터에서도 이상한 프레임(찌그러짐/빈 화면)이 없는지.

## v4.114 체크리스트 (BGM)
- [ ] BGM.zip 의 Resources/Audio/BGM 폴더를 레포에 넣은 뒤 빌드: Stage 2~ 선택 시 해당 스테이지 음악이 반복 재생된다 (MAP000/001 = 같은 곡).
- [ ] 레벨업 때 스테이지 음악이 멈추고 짧은 레벨업 곡(CPU/FAN 다름)이 나온 뒤 스테이지 음악이 다시 시작한다.
- [ ] BGM 토글로 끄고 켤 수 있고, 다른 탭으로 가면 멈춘다. SFX 와 볼륨 균형이 어색하면 알려 주세요(BGM 볼륨 0.8).
- [ ] Boss 3 에서 나오는 곡이 맞는지(10번은 추정).

## v4.117 체크리스트 (구덩이 추락)
- [ ] Heights ON 에서 구덩이에 빠지면 잠시 떨어진 뒤 죽는 연출(쓰러짐 + 효과음)이 나오고 목숨이 1 줄며 마지막으로 서 있던 바닥에서 부활한다.
- [ ] 목숨이 없을 때는 판이 처음부터 다시 시작된다.

## v4.118 체크리스트
- [ ] 죽어서 부활할 때(목숨 있음) 죽은 자리가 아니라 그 판에 들어왔던 시작 위치에서 다시 서고, 구덩이 추락 사망도 시작 위치로 돌아온다.

## v4.119 체크리스트
- [ ] 부활하면 시작 위치 위쪽 화면 밖에서 캐릭터가 가속하며 떨어져 들어와 착지한 뒤에야 조작 가능하다.

## v4.125 run jumps
- Walk ~0.3 s then jump: short jump (low arc, ~78 px forward). Walk > ~0.3 s (17 ticks) then jump: long jump (high arc, ~132 px). Standing jump unchanged.
- Run jumps cannot be steered in the air and do not move up/down on screen (only facing direction).
- MAP001/MAP004 40-50 px pits (Heights ON): a short run is enough to clear them; check you land on the far side.
- Report if the jump frames look wrong for FAN (frame offset +5 is a guess from the exe table base).

## v4.127 체크리스트 (원작대로 레벨업 / SpecialKey·보석 그림 / 발판·블록 그리기)
- [ ] 첫 젬 레벨업: 새 게임 Lv1에서 젬 50개를 모으면 레벨업 연출 뒤 레벨이 **Sp**가 된다 (예전처럼 Lv2가 되면 안 됨). Sp가 된 뒤에는 젬을 아무리 먹어도 다시 레벨업하지 않는다.
- [ ] 스페셜 룸 안 레벨업: MAP004 바위에서 열쇠를 얻어 MAP006 문(303,1550)으로 들어가면, 방 안 레벨업 뒤에도 **Sp**가 된다. 방을 나온 뒤 Stage 6으로 돌아온다.
- [ ] 방 완료 뒤 젬 레벨업 (2P 전용, 도달이 까다로움): 방에 들어갈 때 죽어 있던 쪽은 방 종료 뒤 부활해서 젬 레벨업을 하면 **다음 레벨**이 된다. 1P만으로는 이 분기를 볼 수 없다.
- [ ] SpecialKey 그림: MAP001 (870,1010)과 MAP002 (1566,1300)에 열쇠 그림이 보이고, 먹으면 HUD KEY 수가 오른다. MAP004 바위(560,1168)를 부수면 열쇠가 바로 지급된다(필드 아이템이 따로 보이면 안 됨). 열쇠를 여러 개 가질수록 그림이 바뀐다(0~4개 단계).
- [ ] 보석 그림: 적을 잡으면 색 원이 아니라 보석 그림이 떨어지고, 10프레임 애니메이션이 보인다.
- [ ] SunkBlock 그림: MAP004 (1136,2216) 등 둥근 돌판이 보이고, 위에 서면 가라앉았다가 내려오면 올라온다. MAP007 (2120,912) 등도 마찬가지. 배경에 발판이 정적으로 그려져 있으면 돌판이 두 겹으로 보이는지 알려 주세요.
- [ ] Elevator 그림: MAP001 (448,1080), MAP002 (1008,1016), MAP007 (624,1152) 등에 기둥이 위아래로 자랐다 줄었다 하며 보이고, 올라타면 같이 이동한다. MAP007 (424,968) 엘리베이터만 그림이 다른지(72x66 두 장) 확인해 주세요.
- [ ] Sp 상태로 스페셜 룸에 다시 들어가면: 방이 정상 종료되는지, 아니면 레벨업 연출 뒤 멈추는지 알려 주세요 (원작 코드로는 멈출 것으로 예측됨).

## v4.131 체크리스트 (타이틀·인트로·엔딩)
- [ ] 앱을 처음 열면 로고(10장) → 인트로(36장) 슬라이드쇼가 나오고, 탭하면 스킵돼 타이틀이 나온다. 인트로 음악(트랙 2)이 나오고, 타이틀에서는 음악이 멈춘다.
- [ ] 타이틀 화면: 왼쪽에 "Electronic Popple" / "BYTE SHOCK!" 로고 띠, 오른쪽에 폭발 그림이 보이는지. 메뉴는 1P GAME / CONTINUE(비활성화) / 2P GAME(비활성화) / "인트로 다시 보기"만 나온다.
- [ ] 1P GAME → 캐릭터 선택: 분홍 초상(CPU) / 파랑 초상(FAN) + "I Player" 표시가 보이고, 고르면 Stage 0(MAP000) Lv1로 게임이 시작된다. 초상이 뒤바뀐 것 같으면 알려 주세요 (원작은 초상을 플레이어 번호로만 구분해서 어느 쪽이 CPU인지 추측입니다).
- [ ] CONTINUE은 세이브가 없어서 눌리지 않고, 2P GAME은 2인 입력이 없어서 눌리지 않는다 (v4.132에서 CONTINUE 연결 예정).
- [ ] 최종 보스 Ock(MAPOCK)을 잡으면: MAPOCK_END 대화 5줄을 넘긴 뒤(ATTACK으로 넘김) 엔딩 FLI(20장) → 스틸 12장이 나오고, 엔딩 음악(트랙 17)이 나온다. 탭하면 스킵된다. 엔딩이 끝나면 타이틀로 돌아온다.
- [ ] 엔딩 스틸 12장이 순서대로(ENF1 → ED1 → ED2 → ENF2 → ED3 → ED4 → ENF3 → ED5 → ED6 → ENF4 → ED7 → ED8) 페이드인/유지/페이드아웃되며 보이는지. ENF5는 원작에서도 안 나오는 장면이라 표시하지 않습니다.
- [ ] 이상이 있으면 평소대로 `launch.log`를 보내주세요. 로그에 INTRO / TITLE / ENDING 진입·종료가 남습니다.

## v4.132 체크리스트 (세이브·CONTINUE·게임 오버)
- [ ] 자동 저장: Stage 0에서 게이트로 Stage 1에 들어가면 저장이 생긴다 (타이틀로 돌아가면 CONTINUE이 눌리고 "CPU Lv1 · Stage 1 · 목숨 2" 같은 요약이 보인다). `launch.log`에 `SAVE auto stage=MAP001 ...` 줄이 남는지 확인해 주세요.
- [ ] CONTINUE: 타이틀에서 CONTINUE을 누르면 저장된 스테이지 입구에서 시작되고, 캐릭터·레벨·목숨·젬·열쇠·폭탄 등이 이어진다. 체력은 풀로 찬다 (원작도 스테이지 입구에서는 체력을 복원하지 않습니다).
- [ ] 레벨업 후 저장: 젬을 모아 레벨업(Sp)한 뒤 앱을 껐다 켜면 CONTINUE이 Sp 상태로 이어지는지 확인해 주세요. (레벨업 직후에도 저장됩니다.)
- [ ] 게임 오버: 목숨이 0인 상태에서 죽으면 ATTACK을 눌렀을 때 타이틀로 돌아간다 (예전처럼 아레나에서 다시 시작하면 안 됨). 타이틀에서 CONTINUE을 누르면 죽었던 스테이지 입구부터 다시 시작된다.
- [ ] 새 게임 덮어쓰기 (v4.133에서 바뀜 — 2슬롯): 이어하기 저장이 1개만 있는 상태에서 1P GAME을 눌러도 기존 이어하기는 그대로 남고 새 런이 빈 슬롯에 저장된다. 저장이 2개 다 있을 때만 타이틀에 "가장 오래된 저장을 지웁니다" 안내가 보인다.
- [ ] 세이브가 없을 때: 처음 실행 시(저장 없음) CONTINUE은 눌리지 않고 "세이브가 아직 없습니다"가 보인다.
- [ ] 이상이 있으면 평소대로 `launch.log`를 보내주세요. 로그에 `SAVE auto` / `SAVE continue` / `GAMEOVER -> TITLE` 줄이 남습니다. 세이브 파일 자체(`EPoppleSave1.json` / `EPoppleSave2.json`)는 파일 앱의 앱 폴더에서 볼 수 있습니다.

## v4.133 체크리스트 (세이브 2슬롯)
- [ ] 슬롯 2개 이어하기: 서로 다른 캐릭터·스테이지로 두 번 플레이하면(예: CPU로 Stage 2까지, FAN으로 Stage 4까지) 타이틀에 CONTINUE 1 / CONTINUE 2 버튼이 각각 요약과 함께 보인다. 각각을 누르면 해당 저장이 이어진다.
- [ ] 새 게임 시 빈 슬롯 사용: 저장이 1개만 있는 상태에서 1P GAME으로 새 게임을 시작하면 기존 이어하기가 그대로 남고, 새 런이 빈 슬롯에 저장된다 (타이틀에 CONTINUE 버튼이 2개로 늘어난다).
- [ ] 둘 다 찼을 때 오래된 것 덮어쓰기: 저장이 2개 다 있는 상태에서 1P GAME을 누르면 타이틀에 "저장이 2개 다 있으면 새 게임은 가장 오래된 저장을 지웁니다" 안내가 보이고, 새 게임을 시작하면 오래된 쪽 저장이 새 런으로 바뀐다. 최근 저장은 그대로 남는다.
- [ ] 기존 1슬롯 저장 마이그레이션: v4.132에서 만든 `EPoppleSave.json`이 있는 기기에서 v4.133을 처음 켜면 이어하기가 슬롯 1로 그대로 넘어간다 (CONTINUE 1 버튼으로 보인다). `EPoppleSave.json` 파일은 사라지고 `EPoppleSave1.json`이 생긴다. `launch.log`에 `SAVE migrate legacy -> slot 1` 줄이 남는지 확인해 주세요.
- [ ] 이어하기 뒤 자동 저장 슬롯: CONTINUE 2로 이어서 플레이하면 저장이 슬롯 2에 계속 쌓인다 (슬롯 1 저장이 바뀌면 안 됨). 스테이지 진입·레벨업 시 `launch.log`에 `SAVE auto slot=2 ...` 줄이 남는지 확인해 주세요.
- [ ] 이상이 있으면 평소대로 `launch.log`를 보내주세요.
