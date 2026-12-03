# 컨트롤/이벤트 클래스 카탈로그

`tools/events.py`가 각 `process$` 디스어셈블리에서 호출 대상 심볼을 뽑아 자동 생성. 의미 해석은 호출 이름 기반 추정.

## 1. 적 소환 컨트롤 (작은 process, 적 1종 생성 + EffectPang)

| 클래스 | 생성자 | 생성하는 오브젝트 | process 크기 |
|---|---|---|---|
| ControlJumpShoes | (iiia) | ItemJumpShoes(iiia)_ | 80 |
| Control6Stage1 | (i) | ControlDisc1(iiiiiiii)_ | 96 |
| Control1Stage1 | (i) | ItemEnergy1(iiipna)_, ControlTrans1(iiiiaaiiiia)_ | 160 |
| Control3Stage1 | (iii) | ControlStander1(iiiiiiiai)_ | 192 |
| Control3Stage4 | () | TelephoneCard(iiiiapna)_ | 208 |
| Control1Stage2 | (ii) | ItemJumpShoes(iiia)_, ControlCondens(iiaiiiiii)_ | 240 |
| Stage6Control5 | () | ItemBonus(iiiipna)_ | 240 |
| Control1Stage4 | () | Gcpu(pn$Player$$aiia)_ | 272 |
| ControlKey2Stage2 | () | ControlCondens(iiaiiiiii)_ | 320 |
| Control2Stage1 | (ii) | EffectItem(iii)_, Gem(iiii)_, ControlTracer1(iiiiiiii)_ | 336 |
| ControlKeyScreen | (a) | Elevator(iiiiiii)_ | 352 |
| ControlMonitor | (iiiii) | Monitor(iiii)_ | 400 |
| ControlKey2 | (iiiiai) | Key2(iiiia)_ | 400 |
| Control9Stage4 | (i) | ControlMotor(iiaiiiiiia)_, ControlStander1(iiiiiiiai)_, ControlTrans1(iiiiaaiiiia)_ | 400 |
| ControlStander1 | (iiiiiiiai) | Stander1(iiiiiiia)_ | 416 |
| ControlTracer1 | (iiiiiiii) | Tracer1(iiiiiii)_ | 416 |
| ControlDisc1 | (iiiiiiii) | Disc1(iiiiiii)_ | 416 |
| ControlCondens | (iiaiiiiii) | Condens(iiaiiiii)_ | 416 |
| ControlMotor | (iiaiiiiiia) | Motor(iiaiiiiia)_ | 416 |
| ControlNut1 | (iiiiiiii) | Nut1(iiiiiii)_ | 416 |
| ControlBolt1 | (iiiiiiii) | Bolt1(iiiiiii)_ | 416 |
| ControlSummonBolt | (iiiiiiii) | SummonBolt(iiiiiii)_ | 416 |
| ControlPiano | (iiiiiiii) | Piano(iiiiiii)_ | 416 |
| ControlEnter | (iiiiiiii) | Enter(iiiiiii)_ | 416 |
| ControlWalkBomb | (iiiiaai) | WalkBomb(iiiiaa)_ | 416 |
| ControlMouse | (iiaiiiiii) | Mouse(iiaiiiii)_ | 416 |
| ControlTrans1 | (iiiiaaiiiia) | Trans1(iiiiaaiiiaaa)_ | 432 |
| ControlSnow | (iiiiiiiaai) | Snow(iiiiiiiaa)_ | 432 |
| ConveyerController | (iiiiiiaiii) | MovingEYE(iiiii)_, Conveyer(iiiiia)_, ConveyArrow(iiiii)_ | 496 |
| Stage6Control4 | (ii) | ControlWalkBomb(iiiiaai)_, ItemEnergy1(iiipna)_, ItemDrink(iiiipna)_ | 496 |
| Control1Stage3 | () | ControlTrans1(iiiiaaiiiia)_ | 528 |
| Control7Stage4 | (ii) | ControlTrans1(iiiiaaiiiia)_, ControlStander1(iiiiiiiai)_, Banana(ii)_ | 528 |
| Control3Stage2 | (iii) | ControlTrans1(iiiiaaiiiia)_, ItemEnergy3(iiipna)_, ItemMine1(iiiipna)_ | 544 |
| ControlKey1Stage2 | (ii) | ControlCondens(iiaiiiiii)_, ControlTrans1(iiiiaaiiiia)_ | 560 |
| OckStageEndControl | () | TalkBox(iiiiiipnaa)_ | 640 |
| ControlDiod | (iiiiai) | Diod(iiiia)_ | 656 |
| Control6Stage4 | (ii) | ControlTrans1(iiiiaaiiiia)_, ControlMotor(iiaiiiiiia)_, ControlStander1(iiiiiiiai)_, Banana(ii)_ | 672 |

## 2. 이벤트/스테이지 스크립트 (큰 순)

| 클래스 | 생성자 | size | 생성 | 주요 호출 |
|---|---|---|---|---|
| Event3control1 | (iiiiiii) | 11392 | E3_BOLT, Control2EventStage3 | changeBlockZHeight$n(iiia)v, checkKey$n(a)a, setKey$n(aa)v, new, $ct:E3_BOLT$n(iii)_ |
| Control2Stage2 | (iiii) | 9520 | EffectElecWall, EffectPang, Disc1, Stander1, Trans1, ControlDiod | new, addActor$:EffectProcesslist$n(pn$Effectactor$$)v, $ct:EffectElecWall$n(iiiii)_, getZHeight$n(ii)us, $ct:EffectPang$n(iiiiii)_ |
| Control8Stage4 | (i) | 5776 | EffectPang, Statue | new, addActor$:EffectProcesslist$n(pn$Effectactor$$)v, checkKey$n(a)a, $ct:EffectPang$n(iiiiii)_, $ct:Statue$n(iiiiaaa)_ |
| ControlEvent3_2 | (iii) | 5680 |  | checkKey$n(a)a, setKey$n(aa)v |
| Ocking | (iii) | 5472 | Popple, Miss, EffectQuake | 0x1112ac, new, prepareFly$:Ocking$n()v, $ct:Miss$n(iiiiiia)_, addActor$:EffectProcesslist$n(pn$Effectactor$$)v |
| ControlBoss4Event2 | () | 5360 | SpecialKey | checkKey$n(a)a, setKey$n(aa)v, new, $ct:SpecialKey$n(iiiipna)_, addActor$:ItemProcesslist$n(pn$Itemactor$$)v |
| ControlSpecialRoomEvent | () | 5216 |  | checkKey$n(a)a, setKey$n(aa)v, setSpecialRoomPalette$n(i)v, getPalette$n()v, fadeInOutBlack$n(i)v |
| ControlSummonBoltCommander | (iiiiiii) | 5024 |  | SummonBolt$:ControlSummonBoltCommander$n(ii)v |
| ControlMotorBoss | (i) | 4864 | SpecialKey | checkKey$n(a)a, setKey$n(aa)v, fadeInOutBlack$n(i)v, getPalette$n()v, new |
| ControlEvent3_1 | (iii) | 4816 |  | checkKey$n(a)a, setKey$n(aa)v, new, addActor$:EffectProcesslist$n(pn$Effectactor$$)v |
| ControlEvent1_2 | () | 3424 | EffectQuake, Backobj | new, addActor$:EffectProcesslist$n(pn$Effectactor$$)v, $ct:Backobj$n(iiiia)_, checkKey$n(a)a, setKey$n(aa)v |
| Control5Stage4 | () | 2960 | Gcpu, EffectItem, SunkBlock | new, $ct:Gcpu$n(pn$Player$$aiia)_, addActor$:EffectProcesslist$n(pn$Effectactor$$)v, isInFirst$:Control5Stage4$n()a, playSound$n(i)v |
| ControlEvent6_SnowBomb2 | () | 2912 | EffectQuake, EffectPang | new, addActor$:EffectProcesslist$n(pn$Effectactor$$)v, changeBlockZHeight$n(iiia)v, $ct:EffectPang$n(iiiiii)_, playSound$n(i)v |
| ControlEvent4 | (i) | 2736 | E1_MOTOR | new, $ct:E1_MOTOR$n(iii)_, addActor$:ActorProcesslist$n(pn$Realactor$$)v, checkKey$n(a)a, setKey$n(aa)v |
| ControlEvent3_3 | (iii) | 2736 | EffectRainServer | checkKey$n(a)a, setKey$n(aa)v, new, $ct:EffectRainServer$n(a)_, addActor$:EffectProcesslist$n(pn$Effectactor$$)v |
| ControlStage2Event2 | () | 2688 |  | checkKey$n(a)a, setKey$n(aa)v |
| BossStage1Control | () | 2576 | TalkBox, ControlTrans1 | new, $ct:TalkBox$n(iiiiiipnaa)_, addActor$:EffectProcesslist$n(pn$Effectactor$$)v, $ct:ControlTrans1$n(iiiiaaiiiia)_, addControl$:ControlProcesslist$n(pn$Enemycontrol$$)v |
| ControlEndBoss3 | () | 2512 | EffectQuake, EffectPang | 0x1112ac, new, addActor$:EffectProcesslist$n(pn$Effectactor$$)v, $ct:EffectPang$n(iiiiii)_, playSound$n(i)v |
| ControlEvent2 | (ii) | 2416 |  | checkKey$n(a)a, setKey$n(aa)v |
| ControlStage2Event3 | () | 2352 | Control2Stage2 | changeBlockZHeight$n(iiia)v, new, $ct:Control2Stage2$n(iiii)_, addControl$:ControlProcesslist$n(pn$Enemycontrol$$)v, checkKey$n(a)a |
| ControlEvent3 | (ii) | 2304 | EffectPang, Condens, ControlCondens | new, getZHeight$n(ii)us, $ct:EffectPang$n(iiiiii)_, addActor$:EffectProcesslist$n(pn$Effectactor$$)v, $ct:Condens$n(iiaiiiii)_ |
| Control2Boss3 | () | 2128 | TalkBox | new, $ct:TalkBox$n(iiiiiipnaa)_, addActor$:EffectProcesslist$n(pn$Effectactor$$)v, playChSound$n(ii)v, SBCHISPLAYING$n(uc)s |
| ControlEvent1 | () | 2080 | Control5Stage1 | changeBlockZHeight$n(iiia)v, checkKey$n(a)a, setKey$n(aa)v, new, $ct:Control5Stage1$n(iiii)_ |
| ControlStage2Event1 | () | 1968 |  | checkKey$n(a)a, setKey$n(aa)v |
| ControlSpeaker_ST7 | (iiiiiiiiiiiapna) | 1936 |  | 0x1112ac, who_On$:PlayButton$n()a |
| ControlBoss4Event1 | () | 1760 |  | checkKey$n(a)a, setKey$n(aa)v |
| ControlKey2Stage1 | (ii) | 1424 | ItemEnergy2, Diod | new, $ct:Diod$n(iiiia)_, addActor$:ActorProcesslist$n(pn$Realactor$$)v, $ct:ItemEnergy2$n(iiipna)_, addActor$:ItemProcesslist$n(pn$Itemactor$$)v |
| OckStageControl | () | 1376 | TalkBox | new, $ct:TalkBox$n(iiiiiipnaa)_, addActor$:EffectProcesslist$n(pn$Effectactor$$)v, bltBuffer2Buffer$n(iiiiiipnucipnuci)v |
| Boss1Badak | () | 1264 | EffectQuake | new, $ct:EffectQuake$n(a)_, addActor$:EffectProcesslist$n(pn$Effectactor$$)v, playSound$n(i)v |
| Snow_StepPrints_Control | (pn$Realactor$$) | 1184 | Snow_StepPrints | new, $ct:Snow_StepPrints$n(iiai)_, addActor$:EffectProcesslist$n(pn$Effectactor$$)v |
| Control5Stage1 | (iiii) | 1024 | ControlTrans1, ItemEnergy2, ControlDisc1, ItemDrink, ControlTracer1, ControlStander1, ItemEnergy1, ControlEvent1_2 | new, addControl$:ControlProcesslist$n(pn$Enemycontrol$$)v, addActor$:ItemProcesslist$n(pn$Itemactor$$)v, $ct:ItemDrink$n(iiiipna)_, $ct:ControlTrans1$n(iiiiaaiiiia)_ |
| Control1Stage7 | () | 992 | TalkBox | new, $ct:TalkBox$n(iiiiiipnaa)_, addActor$:EffectProcesslist$n(pn$Effectactor$$)v |
| ControlPianoKeyboard | (a) | 976 | ControlPiano, Elevator | new, process$:PianoKeyboard$n()a, $ct:ControlPiano$n(iiiiiiii)_, addControl$:ControlProcesslist$n(pn$Enemycontrol$$)v, playSound$n(i)v |
| ControlMist | () | 912 | Mist | new, $ct:Mist$n(ii)_, addActor$:EffectProcesslist$n(pn$Effectactor$$)v |
| Control1Boss3 | () | 880 | Roach, Effect_GO_ARROW, Effect_GO | new, $ct:Roach$n(iiiaaia)_, addActor$:ActorProcesslist$n(pn$Realactor$$)v, addActor$:EffectProcesslist$n(pn$Effectactor$$)v, $ct:Effect_GO_ARROW$n(ii)_ |
| Snow_Control | (a) | 880 | Snow_St6 | 0x1112ac, new, $ct:Snow_St6$n(iia)_, addActor$:EffectProcesslist$n(pn$Effectactor$$)v |
| ControlCaveStage4 | () | 816 | EffectQuake, EffectPang | new, $ct:EffectPang$n(iiiiii)_, addActor$:EffectProcesslist$n(pn$Effectactor$$)v, $ct:EffectQuake$n(a)_, playSound$n(i)v |
| ControlWarp_Megatron | () | 816 |  |  |
| Control4Stage1 | (iiiiii) | 800 | ControlTrans1, ControlStander1, ItemDrink, ItemEnergy1 | new, addControl$:ControlProcesslist$n(pn$Enemycontrol$$)v, $ct:ControlTrans1$n(iiiiaaiiiia)_, addActor$:ItemProcesslist$n(pn$Itemactor$$)v, $ct:ControlStander1$n(iiiiiiiai)_ |
| BossEndControl | () | 768 | Gem | new, $ct:Gem$n(iiii)_, addActor$:ItemProcesslist$n(pn$Itemactor$$)v, getPalette$n()v, fadeInOutBlack$n(i)v |
| ControlStage2Event4 | () | 720 |  | getZHeight$n(ii)us, changeHeight2$:ControlStage2Event4$n()v, changeHeight1$:ControlStage2Event4$n(a)v, playSound$n(i)v |
| ControlEvent6_SnowBomb1 | () | 720 | EffectQuake | new, $ct:EffectQuake$n(a)_, addActor$:EffectProcesslist$n(pn$Effectactor$$)v, playSound$n(i)v, changeBlockZHeight$n(iiia)v |
| ControlStage2Event5 | () | 704 |  | playSound$n(i)v |
| ControlEvent3OpenDoor | () | 560 |  |  |
| BadakControl | () | 560 |  |  |
| ControlSpecialOpenDoor | () | 496 |  | playSound$n(i)v |
| Control2Stage7 | () | 400 | EffectQuake | getPalette$n()v, new, $ct:EffectQuake$n(a)_, addActor$:EffectProcesslist$n(pn$Effectactor$$)v, fadeInOutBlack$n(i)v |
| Stage6Control1 | () | 288 |  | processItemCreate$n(iii)v, playSoundStereo$n(iiii)v |
| Control2EventStage3 | () | 288 |  |  |
| Control2Stage4 | () | 256 |  |  |
| ControlDiodKiller | () | 80 |  |  |
| Control10Stage4 | (i) | 64 |  |  |
| ControlKey1Stage1 | () | 48 |  |  |
| Stage6Control6 | () | 48 |  |  |
| Stage6Control3 | () | 48 |  |  |

## 해석 메모
- ControlStander1/Tracer1/Trans1/Disc1/Condens… 는 맵에 배치된 "소환 지점"이며, 플레이어 접근 등 조건 후 EffectPang과 함께 실제 적 액터를 생성한다. 스폰 JSON의 좌표는 이 소환 지점에 해당할 가능성이 높다.
- 큰 process(수천 바이트)는 보스/컷신 상태머신. 다음 단계: 상위 클래스 몇 개를 상태 단위로 분해.
## 3. 소환 컨트롤 동작 (ControlStander1 등, process 0x4a780 해독)
- 인스턴스마다 카운터(`this+4`)가 있고, 생성자의 **마지막 정수 인자**가 카운터 초기값이다.
- 매 tick 카운터 +1 (플레이어가 Stand/WalkEvent 상태면 대기).
- 카운터 == 14975: `EffectPang`(등장 연출)을 소환 위치 지면 높이(getZHeight)에 생성.
- 카운터 > 15000: 실제 적 액터 생성 후 컨트롤 제거.
- 따라서 **소환 지연(tick) = 15000 − 마지막 인자**. 예: ControlCondens 14845 → 155틱, ControlDisc1 14975 → 25틱, ControlNut1 14965/14935 → 35/65틱. 추출 결과는 `spawns.json`의 `delay_ticks`.
- 정정: `Control3Stage2(1,2,3)` 같은 연속 정수 인자는 추출 오류가 아니라 실제 리터럴이다(소환 변종/이벤트 번호). 앱 JSON에 다시 포함.

## 4. 이벤트 코드 내부 소환
- `Control*Stage*` 류는 area trigger + 하드코딩 소환이다. 예) Control3Stage2.process는 `ds[0x5d72]>430 && ds[0x5d76]>1160` 진입 시 (704,1330),(734,1350),(722,1378)에 ControlTrans1 3기(대기 25틱) + ItemEnergy3/ItemMine1을 생성.
- 92개 클래스에서 소환 264건 추출(`docs/analysis/event_spawns.json`, 스테이지별 `event_spawns_by_stage.json`). 스테이지 2·3·4·6·7은 맵 바닥에 정합(`analysis/event_spawn_overlay.png`), 스테이지 1은 일부가 맵 밖(다른 맵용 이벤트 섞임 가능).
- 앱 Stages 탭: 맵 배치 = 빨강, 이벤트 소환 = 하늘색.

## 5. 트리거 변수 정정 (카메라)
- `ds[0x5d72]`, `ds[0x5d76]`은 **플레이어가 아니라 카메라(뷰) 원점 x,y**다. `initViewPlayerStage3`가 (0,710)로 초기화하고 이벤트들이 카메라 팬에 쓴다. 따라서 트리거는 "카메라 원점이 이 구역에 들어오면 발동".
- 즉시값 비교가 있는 15개 클래스의 구역을 `docs/analysis/event_triggers.json`에 추출(나머지는 레지스터 비교라 미추출). 앱에서는 노란 반투명 사각형(카메라 원점 구역)으로 표시. `==` 조건(보스 고정 위치 등)은 사각형이 안 돼서 제외.
- MAPBOSS3: Control1/2Boss3 소환 19건이 바닥에 정합(`analysis/boss3_ock_overlay.png`). Ock 계열 소환은 MAPOCK 안에 안 찍힘(좌표계 다름 추정) → 앱에서 제외.
