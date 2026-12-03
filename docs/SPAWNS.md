# 스테이지 배치 (spawns)

좌표 해석: x=edx, y=ebx(맵 픽셀), ecx=세 번째 인자(z/높이 추정). MAP001 오버레이로 StageGate/Condens 위치가 맞는 것을 확인.

## 스테이지 0 (MAP000)

Trash1 30, Backobj 21, ExpCondenser 3, Trans1 3, StageGate 3, Disc1 2, ConveyerController 2, ControlCondens 2, Effect_READY 1, ControlEvent4 1, ItemEnergy2 1, Control3Stage1 1, Control4Stage1 1, ControlEvent1 1, HighQuality 1, Stander1 1, ControlEvent3 1, ItemGod 1, ItemBonus 1

## 스테이지 1 (MAP001)

Backobj 39, Trash1 37, Stander1 5, StageGate 4, Tracer1 4, ItemPowerGlove1 3, Disc1 3, Condens 3, KeyDisk 2, EffectArrowSign 2, Elevator 2, Trans1 2, ConveyerController 2, Jail 2, Chip1 2, ItemBomb 2, Effect_READY 1, ItemTimeWatch1 1, ControlKey1Stage1 1, ControlDisc1 1, Control1Stage1 1, Control6Stage1 1, ItemDrink 1, HintMan 1, ItemBonus 1, KeyOldman 1, Control2Stage1 1, OldMan 1, SpecialKey 1, ControlKey2Stage1 1, ItemEnergy3 1, ItemMine1 1, ItemJumpShoes 1, ItemSpeedGlove1 1, ItemRocketPunch 1

## 스테이지 2 (MAP002)

Backobj 17, ItemBomb 8, ExpCondenser 7, DiskSaw 7, Trans1 6, Disc1 6, ItemMine1 6, Tracer1 5, StageGate 5, Diod 4, CreateRollingCondenser 3, KeyDisk 3, ItemEnergy1 2, ControlCondens 2, ItemRoller1 2, ConveyerController 2, EffectArrowSign 2, Elevator 2, Effect_READY 1, Control3Stage2 1, ItemSpeedGlove1 1, Control1Stage2 1, ItemBonus 1, LittleKid 1, ControlStage2Event1 1, SpecialKey 1, ControlStage2Event4 1, ControlStage2Event5 1, ItemRocketPunch 1, HintVideo 1, Stander1 1, Condens 1, ControlKey1Stage2 1, ItemEnergy2 1, ItemPowerGlove1 1, ControlKey2Stage2 1, ControlStage2Event3 1

## 스테이지 3 (MAP003)

Backobj 48, Nut1 10, BackCircle 10, StageGate 9, ConveyArrow3_St3 9, ControlSummonBoltCommander 7, ConveyArrow1_St3 5, ConveyArrow2_St3 3, Motor 3, Trans1 2, EffectPang 2, KeyDisk 2, EffectArrowSign 2, ConveyArrow4_St3 2, ConveyArrow5_St3 2, EffectRainServer 1, ExpIronPost 1, ItemBonus 1, ItemMine1 1, ItemBomb 1, ItemPowerGlove1 1, ControlEvent3_1 1, ControlEvent3_2 1, ControlEvent3_3 1, ControlEvent3OpenDoor 1

## 스테이지 4 (MAP004)

Backobj 51, Stander1 11, Trans1 10, SunkBlock 8, Banana 5, StageGate 2, CaveGate 2, ControlMist 1, Control1Stage4 1, TelephoneCard 1, HintDenser 1, Control10Stage4 1, ItemGod 1, ItemEnergy3 1, Control5Stage4 1, BigRock 1, SpecialKey 1, Rock 1, Control6Stage4 1, Control7Stage4 1, EffectPang 1, ControlCaveStage4 1, Control8Stage4 1, Control9Stage4 1, Motor 1

## 스테이지 6 (MAP006)

Backobj 22, WalkBomb 21, BigRock 11, Snow 9, Mouse 8, Nut1 7, Snow_Punch 4, Snow_StepPrints_Control 2, StageGate 2, ControlNut1 2, Snow_Control 1, ControlSpecialOpenDoor 1, ItemRocketPunch 1, ItemGod 1, ControlEvent6_SnowBomb1 1, Stage6Control3 1, Stage6Control4 1, ItemDrink 1, ItemBomb 1, ControlEvent6_SnowBomb2 1, ControlWarp_Megatron 1, ItemEnergy3 1

## 스테이지 7 (MAP007)

Backobj 42, Elevator 18, Key2 17, Enter 15, ItemMine1 15, Monitor 13, Piano 9, ControlSpeaker_ST7 7, StageGate 4, SunkBlock 3, EffectArrowSign 2, ControlPianoKeyboard 2, ItemRocketPunch 2, ItemSpeedGlove1 2, ItemPowerGlove1 2, ControlKeyScreen 2, Speaker_OPEN 1, Power_Switch 1, ItemEnergy3 1, ItemTimeWatch1 1, ItemBonus 1, ItemEnergy2 1, Speaker_PASSWD 1, Speaker_KEY 1, ItemEnergy1 1, Control1Stage7 1

## 앱 연동
`Resources/Data/_spawns.json` (맵 이름 → [{cls,x,y}], Backobj 제외)을 Stages 탭의 "Spawns" 토글이 빨간 원으로 그린다.
확인 이미지: `analysis/spawn_overlay_stage1.png`. 스테이지 2·3·4·6·7도 바닥/문/장치 위치와 일치함을 확인(0은 렌더 영역이 좁음).
미해결: ecx 의미, y<0 인 화면 밖 스폰(이벤트용 추정), 클래스별 파라미터.
