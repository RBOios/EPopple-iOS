# Dialog call sites (TalkBox ctor 0x5A5B0)
Args per call: x, y (ctor edx / ecx), then start, end, speed (last three pushes). Set is chosen by the stage loader, NOT by frame range (v4.155 correction): loadBoss1Stage (file 0xB5A40) loads TALKHDX (da3[66], 414 frames) + FNTHDX (da4[70]) for Korean, so BossStage1Control 0-352 and Boss1 353-380 are TALKHDX; TALK1X (702 frames, loadStage0) covers HintMan 480-699 and the MAP000 HQ cutscene 260-333.
| Caller | Lines (x,y,start,end,speed) |
|---|---|
| Boss1.process | (130?,..) 353-363 sp7; 365-380 sp4 (at 0x8013E / 0x81B18) |
| BossStage1Control | wired in v4.60, set corrected to TALKHDX in v4.155 (ArenaScene.dialogs["MAPBOSS1"]) |
| Control2Boss3 | 0-13, 15-27, 29-30, 31-32, 33-34, 35-41, 43-57, 59-60, 61-62, 63-70 (x 104..144, y 106..144; speed 5/50/10) |
| Control1Stage7 | 770-781, 783-790 (speed 5) |
| OckStageControl | 0-24, 26-34, 36-53, 55-66, 68-84, 86-107, 109-130, 132-141, 143-151, 153-177 |
| OckStageEndControl | 192-203, 205-224, 226-248, 250-261, 263-283 |
| HintMan | 480-488, 490-498, 500-521, 523-542, 544-559, 561-576, 578-587, 589-611, 613-622, 624-645, 647-663, 665-675, 677-699 (TALK1X) | (wired v4.64)
| HintVideo | 200-212, 214-221, 223-241, 243-262, 264-275, 277-300 |
| HintDenser | 800-815 ... 1068 (set with > 1068 frames: TALK4MX or TALKHQX) |
