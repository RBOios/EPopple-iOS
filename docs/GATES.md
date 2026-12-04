# StageGate (door / portal objects)

ctor `StageGate(iiia p naaaa ii)` @0x28910: x,y,z, type(a: 0/1/6, stored +0x1d), ptr, a(+0x43), a(+0x44), a(+0x14), ints (+0x22, +0x15/+0x1e).
- Spawn lists contain each gate up to 3x at the same position with type 0, 1 and 6 (likely player-mode / difficulty variants; unverified).
- type 6 at construction: calls 0x390f0 (writes the gate's collision/height cells into the floor map through getZHeight tables — the door blocks the passage), then sets player1 +0x14 = 0 / player2 +0x14 = 1. Other types: call 0x390f0 with arg 1. Initial door state +0x42: type 0 -> 3, else 0.
- process 0x28a00: state machine on +0x42 (0 idle, 1 opening for 10 ticks, 2 closing/active up to 0x50 ticks, 3, 4 waits for both players to be in state 1). On the enter step it animates +0x36/+0x3a to 0x10/0x18/0x00, writes the door into the floor again, and drives the player: sets player auto-walk target ds[0x7a78/0x7a7c] = (gate.x+20, gate.y-5) (P2: 0x7a80/0x7a84 = gate.x+28), puts the player into state +0x42=2 (walking into the door) and installs two callbacks (0x537e0/0x537f0, 0x53ce0/0x53cf0).
- Positions per map (x, y, z): MAP000 (3014,928,692); MAP001 (30,1104,1038), (62,720,357); MAP002 (102,1344,1284), (726,904,193); MAP003 (70,1072,790), (1094,904,358), (2398,864,414); MAP004 (54,2336,2037); MAP006 (1606,1712,1649); MAP007 (998,1096,1009), (446,1160,1099).
The first gate of every map sits at the left edge near the start point (used as the player start in the Arena stage mode); later gates are room/stage transitions. Not reversed yet: what the callbacks do (stage change / camera lock), and the meaning of the numeric args (3,2,4,...).

## Callback check (0x537e0/0x537f0, 0x53ce0/0x53cf0)
These pointers land in the middle of large functions (decoding at 0x537e0 starts mid-instruction; real code starts at 0x537f1 / 0x53ce8). They are scripted-walk step callbacks of the player: they compare the player's x/depth against the gate box (±[+0x25]) and call vtable slots (+0x20, +0x0c with type 0x4e) on the gate/player — i.e. they drive the "walk into the door" motion, not a stage change. So the gate does NOT switch stages itself; stage ends are handled by other objects (stage-end/goal events), still to be found. The Arena stage mode therefore keeps gates unused.

## Correction: gates DO switch stage (found later)
Gate process state 5 (0x38d27, after the walk-in animation) writes NextStage ds[0x7ab8] = gate[+0x43] and StartPoint ds[0x7aac] = gate[+0x44]. ctor stack args (after x,y,z): a=type(+0x1d), p, a3 -> +0x43 (next code), a4 -> +0x44 (start point), a5 -> +0x14 (player side), i, i.
The play loop (e.g. playStage1 0x39f4d) then sets MainProcessPTR ds[0x6bdc] = table[ds 0x32b0 + code*4]:
1 loadWarp, 2 loadStage0, 3 loadStage1, 4 loadStage2, 5 loadBoss1Stage, 6 loadStage3, 7 loadStage4, 8 loadBoss3Stage, 9 loadBoss2Stage, 10 loadStage6, 11 loadStage3Event, 12 loadStage7, 13 loadBoss4Stage, 14 loadStageSpecial_Event, 15 loadBossOckStage, 18 loadSaveZone, 20 Screenshot.
The main loop (0x10ecc) just calls [0x6bdc] until it returns 0. Other writers of NextStage: CaveGate 8, playStage3 11, Boss2 12, Stage6 14, Boss4 10, Stage3Event 6, Control2Stage7 15, SpecialEvent 10, A_Warp (1/18/13 on cheat keys), ControlEndBoss3 / BossEndControl (boss end).
Gate -> stage per map (code lists are the type 0/1/6 variants): MAP000 {3}->Stage1; MAP001 (30,1104){2}->Stage0, (62,720){4}->Stage2; MAP002 (102,1344){3}->Stage1, (726,904){6,5}->Stage3 / Boss1; MAP003 (70,1072){4}->Stage2, (1094,904){12,9}->Stage7 / Boss2, (2398,864){7}->Stage4; MAP004 {6}->Stage3; MAP006 {12}->Stage7; MAP007 (998,1096){6}->Stage3, (446,1160){10}->Stage6.

## NextStage flow (v4.30)
Loader table at ds 0x32b0 (code → load function): 1 0x382e0, 2 loadStage0, 3 loadStage1, 4 loadStage2, 5 loadBoss1Stage (0x6F440), 6 loadStage3, 7 loadStage4, 8 loadBoss3Stage, 9 loadBoss2Stage (0xAC990), 10 loadStage6, 11 loadStage3Event, 12 loadStage7, 13 loadBoss4Stage (0xEA770), 14 loadStageSpecial_Event, 15 loadBossOckStage (0x102170), 18 0xD5DA0, 20 0x38EC0.
Writers of NextStage at boss ends: Boss1 BossEndControl → 6 (Stage3); Boss3 ControlEndBoss3 → 7 (Stage4, StartPoint 3); Boss2 → 12 (Stage7); Boss4 → 10 (Stage6); CaveGate 8; playStage3 11; Stage6 14; Stage3Event 6; Control2Stage7 15; SpecialEvent 10.
Arena: gate codes 5/8/9 now lead to MAPBOSS1/MAPBOSS3/MAPBOSS2; after a boss stage's STAGE CLEAR the game continues to MAP003 / MAP004 / MAP007 (HP etc. carry over).
