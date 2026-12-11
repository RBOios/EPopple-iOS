일렉트로닉 퍼플(Electronic Popple) iOS 리메이크 (v4.148)

원본 게임 파일은 제공하지 않습니다. 에셋은 안드로이드 APK에서 추출·재구성한 것과 DOS 원작(.PSP 해독으로 복원한 세트 포함)입니다.

빌드 상태: v4.126이 GitHub Actions 빌드에서 오류 없이 빌드됐고, 기기에서 BGM 포함 동작이 확인됐습니다.
(The Swift code was written without Xcode. v4.126 built cleanly with no errors; BGM verified on device.)
v4.148은 아직 빌드·테스트 전입니다. 변경분: 스페셜 룸 배경 이벤트 프레임 애니메이션 연결 (원작 SPECIAL.MFM/BACKSP.PSP 기준 — 레벨업 전후로 두 기계에서 파티클이 터지고 오른쪽 기계가 사라지며 주황 점들이 도는 150..298프레임 애니메이션, game2.pack에 SPECIAL 세트 추가; 기존 흰색 전체 플래시는 원작 팔레트 어둡게 하기(setSpecialRoomPalette, 기계 회색만 50%까지 어둡게)를 잘못 읽은 것이라 검은 블렌드로 교체).
v4.147은 아직 빌드·테스트 전입니다. 변경분: 보스 스테이지 진입 낙하 연결 (원작 A_EntranceSpecial 기준 — MAPOCK/MAPBOSS1/MAPBOSS3에서 플레이어가 z 480/450/480에서 절반 속도로 낙하, 착지 시 무적 200틱; MAPBOSS2는 서서 시작, MAPBOSS4는 워프 도착; 보스는 원작대로 낙하 없음, 오킹은 +64 떠 있음).
v4.146은 아직 빌드·테스트 전입니다. 변경분: Motor 피격 반응 연결 (원작 setAttacked/process 기준 — 공격 종류·피해량별 경/중/강 반응: 경반응 프레임 372/960, 중반응 396~503, 강반응 1281~1373 + z 튕김, 강반응 중 무적·중반응 후반 무적, 피격음도 원작대로 HITS/HITM/HITB; 기존 일반 10틱 스턴 대체).
v4.145는 아직 빌드·테스트 전입니다. 변경분: 적 AI 미확인 3건 해결 — 피아노 이벤트 그룹 속도 연결 (MAP007 파도 피아노 3대 (60,40)/(80,30)/(70,30), 원작 ControlPianoKeyboard 기준; 기존에는 (64,40) 폴백으로 잘못 움직였음), HighQuality 도주(0x22) 연결 (MAP000에서 플레이어가 직사각형 x 2607..3200, y 1090..1200에 들어서면 원작 런 프레임 280..374로 도주 후 130틱에 사라짐; MAP004 HQ는 그대로 싸움), Motor 리스폰 연결 (죽어서가 아니라 생성 후 15001틱 뒤 같은 자리에 HP 147 Motor 재생성, 반복; +0xb7은 setAttacked 피해량 임계값 10/11).
v4.144는 아직 빌드·테스트 전입니다. 변경분: MAP002/MAP003 KeyDisk 퀘스트 연결 (디스크 59/60/61/62/63, 원작 createObjects/KeyProcess 기준; 디스크 61은 화살표·엘리베이터 없음, 디스크 62/63은 화살표만 있음; 디스크 64는 스테이지 시작 스폰이 없어 미포팅).
v4.143은 아직 빌드·테스트 전입니다. 변경분: ItemDrinkHot 프레임 수정 (원작 ctor 기준 78, ITEM17 프레임 78이 뜨거운 음료) + MAP001 KeyDisk 퀘스트 연결 (디스크 55/56 줍기 → 화살표 표시 → 해당 엘리베이터 움직이기 시작; 화살표는 원작 ITEM17 삼각형 4개, 엘리베이터는 디스크 줍기 전에는 정지).
v4.142는 아직 빌드·테스트 전입니다. 변경분: 스페셜 룸 대사 연결 (원작 TALKSPX/FNTSPX에서 대사 7쪽 추출·렌더링해 확인, 레벨업 전 5쪽 + 레벨업 후 2쪽, ATTACK으로 넘김; game2.pack에 TALKSPX 세트 추가).
v4.141은 아직 빌드·테스트 전입니다. 변경분: 나머지 보스 스테이지 스폰 위치 교정 (MAPBOSS1/2/3/4 플레이어 시작점 + MAPBOSS4 보스 위치, 원작 init 함수 기준; MAPOCK_END 대사 좌표는 원작과 일치 확인; BOSS4.md 주소 정정).
v4.140은 아직 빌드·테스트 전입니다. 변경분: 최종보스전 대화창 위치 수정 (원작 스폰 위치로 교정: 플레이어 (165,169)/보스 (323,169), 말풍선 좌표 480x270 뷰포트 스케일).
v4.139는 아직 빌드·테스트 전입니다. 변경분: 워프 선택 화면 연결 (CARD 버튼으로 전화카드를 워프 셀에서 사용하면 방문한 스테이지 선택 화면 표시, 조이스틱/탭으로 선택 후 ATTACK 확정 → 해당 스테이지로 워프; 메가트론 발판은 그대로 Boss 4 직행).
v4.138은 아직 빌드·테스트 전입니다. 변경분: 점프 공격 판정점에 점프 높이 반영 (원작대로, 낮게 뜬 적에 닿음).
v4.137은 아직 빌드·테스트 전입니다. 변경분: 공중에 뜬 최종보스를 지상 공격으로 때릴 수 없게 수정 (원작 판정대로 lift 반영).
v4.136은 아직 빌드·테스트 전입니다. 변경분: 최종보스 인트로 대화 중 보스 모습이 안 보이던 문제 수정 (스폰 시점에 노드 위치·프레임 표시).
v4.135는 아직 빌드·테스트 전입니다. 변경분: 빌드 오류 수정 (spawnHP 파라미터 타입 EnemyKind → ArenaConfig.EnemyKind, 2026-12-11 Actions 로그의 유일한 컴파일 오류).
v4.134는 아직 빌드·테스트 전입니다. 변경분: 남은 효과음 47개 WAV 추출 + 팩 포함 (da2에서 추출, FLAC 변환; Audio 48개 → 95개, byId 파일 전부 번들에 있음).
v4.133은 아직 빌드·테스트 전입니다. 변경분: 세이브 슬롯 1개 → 2개 (EPoppleSave1/2.json; 새 게임은 빈 슬롯 사용, 둘 다 차면 가장 오래된 저장 덮어쓰기; 기존 1슬롯 저장은 슬롯 1로 자동 이동; CONTINUE은 슬롯별 버튼).
v4.132는 아직 빌드·테스트 전입니다. 변경분: 세이브 기능 + 타이틀 CONTINUE 연결 + 게임 오버 시 타이틀로 복귀 (1개 자동 저장 슬롯, Documents/EPoppleSave.json; 스테이지 진입·레벨업 시 자동 저장; DOS SAVEDATA 434바이트 형식 분석 포함).
v4.131은 아직 빌드·테스트 전입니다. 변경분: 타이틀·인트로·엔딩 흐름 추가 (앱 첫 화면 = 로고+인트로 슬라이드쇼 → 타이틀 → 1P GAME 캐릭터 선택 → Stage 0, 최종 보스 Ock 클리어 후 엔딩 FLI+스틸 12장 → 타이틀로 복귀; CONTINUE은 세이브가 없어 v4.132에서 연결, 2P GAME은 iOS 2인 입력이 없어 미지원).
v4.130은 아직 빌드·테스트 전입니다. 변경분: FAN Attack2 소리를 THROW1로 교체 (원작은 미로드 id 9라 점프 소리가 났음).
v4.129는 아직 빌드·테스트 전입니다. 변경분: 워프 화면 에셋 export + 팩 포함, SFX exe ID 매핑 확정 + 호출 지점 수정(문·워프·FAN 사망·HQ·Piano 발소리) + 효과음 6개 추가, Piano/HighQuality/Motor 상태머신 포팅.

## 빌드 (GitHub Actions, 서명 없는 IPA)
1. 이 폴더 내용을 GitHub 저장소에 올립니다 (`.github/workflows/build-ios.yml` 포함).
2. Actions -> "Build unsigned IPA" 실행 -> `EPopple-unsigned-ipa` 다운로드. variant는 full 권장 (slim은 HD 제외, tiny는 스프라이트 제외).
3. AltStore / SideStore / Sideloadly 등으로 사이드로딩합니다.

로컬: `cd EPopple_project/ios && xcodegen generate && open EPoppleiOS.xcodeproj`

## 진단 로그 (v4.128)
- 플레이 기록은 기기의 파일 앱 → EPopple → `launch.log`에 남습니다. 일일이 체크리스트를 확인할 필요 없이 평소대로 플레이하세요.
- 뭔가 이상하면 `launch.log`를 보내주세요. 로그만으로 원인을 찾습니다. 로그는 1MB가 넘으면 오래된 앞부분을 잘라 최근 ~500KB만 유지합니다.

## 현재 앱 기능 (타이틀 + 5개 탭)
- 타이틀: 앱 첫 화면. 로고+인트로 슬라이드쇼(탭 스킵, 트랙 2) → 타이틀(POP?TB/TT 원작 합성) → 1P GAME 캐릭터 선택(CPU/FAN) → Arena Stage 0. 최종 보스 Ock 클리어 후 엔딩 FLI+스틸 12장(트랙 17) → 타이틀로 복귀. CONTINUE은 저장된 이어하기가 있으면 연결(스테이지 진입·레벨업 시 자동 저장, 2개 슬롯), 2P GAME은 iOS 2인 입력이 없어 미지원, OPTION/CREDIT/README/EXIT는 이번 버전에서 생략. 게임 오버 시 타이틀로 돌아간다.
- Frames: 캐릭터 60세트 프레임 탐색, 걷기/공격 구간 지정 -> Save JSON (파일 앱의 앱 폴더에 저장)
- Stage: 배경 14개 + 스폰/트리거 표시
- Arena: 본격 전투·스테이지 모드. 평지·스테이지 0~7·보스 5종(HDD/Motor/Roach/Megatron/Ock), 캐릭터 CPU/FAN, 레벨 1~5/Sp, 가상 스틱·JUMP·BOMB·ROCKET·MINE·ATTACK 버튼, 젬 레벨업, 스페셜 룸, 워프, 달리기 점프(장/단)
- Combat: 처치 타수 시뮬레이터 (exe에서 복원한 피해 규칙 기반)
- Effects: 이펙트 26개 + 효과음 95개 + BGM 16곡 (CD 트랙 2~17, `Audio/BGM/t02~t17.m4a`)

## 아직 모르는 것 / 미확정
- 레벨업 사운드(포트는 레벨업 연출 사운드 없음 — 원작도 WAV 효과음 없이 CD 트랙 8/9만 재생; SBSTOP/SBPLAY만 호출), 점프 이륙 시 걷기/달리기 구분(포트는 jumpRun으로 대체 — 진짜 걷기 점프는 원작에서 0/2 재생)
- 워프 화면 선택 UI 미연결(에셋만 팩에 있음), 스페셜 룸 대화 텍스트
- v4.127에서 새로 그린 SunkBlock·Elevator의 화면상 위치가 원작과 같은지 (배경에 발판이 정적으로 그려져 있을 수 있음), MAP001/002 엘리베이터 종류(+23/+27), Sp 상태로 스페셜 룸 재진입 시 멈추는지 — 기기 테스트 필요 (docs/PLAYTEST.md v4.127 항목)

v4.127에서 해소된 것: 젬 레벨업 Sp/다음 레벨 분기(`0x7bb1` — 원작 코드대로: 방 완료 전에는 Sp, 방 완료 뒤에는 다음 레벨), SunkBlock 프레임(396/605/668/747은 높이지 프레임이 아님; 진짜 프레임 MAP004=13, MAP007=109), SpecialKey·보석 스프라이트(ITEM17에 이미 있음)

v4.129에서 해소된 것: Piano 트리거(무작위 아님 — age%35 게이트 + 거리 밴드, 공격 후 추격 상태로 복귀), HighQuality 공격(scanAttack 없음 — 공격 상태 0x14의 t==5에만 4 피해; 맞으면 실드 0x19 + 플레이어 경직), Motor HP 변종(일반형 147/젬 6, MAP004 변종 100/젬 4), SFX exe ID 매핑(`playSound` 0x7ee70 / `playSoundStereo` 0x7f020 기준 87개 확정; v4.88의 "레벨업 사운드 0x19/0x13/0x7"은 오독 — 스프라이트 로드 인자였음), 워프 화면 에셋(WARPMAP1/WARP/WARPK/WARPSPR)

v4.134에서 해소된 것: 남은 효과음 47개 추출·팩 포함 (v4.129 미포함 목록 46개 전부 + 목록에 없던 PIANO_DO(id 75); da2에서 RIFF 확인 후 FLAC 변환; Audio 48개 → 95개, byId 파일 91개 전부 번들에 있어 playSound(id:) 무음 없음 — 미로드 id는 JUMPS1 폴백이 의도된 동작)

v4.133에서 해소된 것: 세이브 2슬롯 (새 게임은 빈 슬롯 사용, 둘 다 차면 가장 오래된 저장 덮어쓰기, 기존 1슬롯 저장은 슬롯 1로 자동 이동, CONTINUE은 슬롯별 버튼)

v4.132에서 해소된 것: 세이브·Continue (DOS SAVEDATA 434바이트 분석 — CPU/FAN 20바이트 기록, 열쇠 6종, 아이템, 스테이지 코드 1~7, 캐릭터 선택자 +0x04; iOS는 1개 자동 저장 슬롯 JSON으로 대체, 스테이지 진입·레벨업 시 저장, 이어하기는 스테이지 입구에서 새로 시작), 게임 오버 시 타이틀 복귀

자세한 분석 현황은 `docs/ARENA.md` (변경 이력 v4.1~v4.134) 참고. 기기 테스트 체크리스트는 `docs/PLAYTEST.md`.

## HD (픽셀아트 업스케일)
`hd1.pack` 안에 Scale2x(EPX)로 2배 키운 스프라이트·배경·이펙트가 들어 있습니다.
앱의 "HD (Scale2x)" 스위치로 원본/HD를 전환합니다. 좌표 데이터는 그대로이고 표시 크기만 원본 기준으로 유지합니다.
HD가 없는 12개 세트(대화 말풍선·배경 위주)는 원본으로 폴백됩니다.
다시 만들기: `python3 scale2x.py Resources Resources/HD` (tools/scale2x.py)

## Popple.exe 분석
exe 안에 Watcom 디버그 심볼이 남아 있어 애니메이션 테이블과 플레이어 상태별 프레임 범위를 복원했습니다.
플레이어 상태→프레임 범위, 공격 활성 창, 히트박스(마지막 파트 판정점), 적 배치·스폰, FLOOR*.DAT 높이 필드까지 문서화했습니다.
자세한 내용: `docs/ANALYSIS.md`. Frames 탭에 CPU/FAN 걷기·달리기·공격 등 기본 구간이 미리 채워집니다.

## 추가 스프라이트 (DOS 전용 세트)
.PSP 포맷을 해독해 DOS 전용 세트 26개를 복원했습니다. 복원된 세트는 팩(`game1.pack`/`game2.pack`) 안에 이미 들어 있습니다.

## 분석 문서 요약
- docs/SPAWNS.md, EVENTS.md: 스테이지 배치/이벤트(카메라 트리거)
- docs/ENEMIES.md, HITBOX.md, BOSS_RULES.md, TTK.md: 적 HP, 판정, 피해량, 보스 규칙
- docs/ARENA.md: 위 규칙을 쓰는 Arena 모드 (v4.131까지 개발, 미컴파일)
- docs/FLOOR.md, GATES.md, HEAT.md, DIALOGS.md: 높이 필드, 게이트→스테이지 코드표, 히트 게이지, 대화 호출 위치

## 압축 파일 구성 (용량 제한 때문에 분할)
리소스는 팩 형태로 들어 있습니다. v4.126부터 `game1.pack` + `game2.pack` + `hd1.pack` 3개로 합쳐졌습니다
(예전 game3/game4.pack의 내용은 game1/game2.pack에 합쳐졌습니다).
타이틀·인트로·엔딩 아트는 팩이 아닌 loose 파일(`Resources/Title/`, 84개, 3.2MB)로 들어 있습니다 — 번들에 폴더째 포함되고, `Library.data()`가 팩에 없으면 loose 파일을 읽습니다.

> 빌드 참고: 앱 번들 루트에 `Resources`라는 이름의 폴더가 있으면 iOS가 번들 ID를 못 읽습니다. 그래서 CI(build-ios.yml)가 빌드 직전에 `ios/Resources` 를 `ios/GameData` 로 이름을 바꿉니다. 로컬 Xcode 빌드 시에도 같은 이름 변경이 필요합니다(`mv Resources GameData`).

> Heights 옵션은 기본 OFF 권장입니다. Heights ON에서는 MAP000/006/007 도달이 15~40%밖에 안 되고, Stage 6 열쇠 문도 OFF에서만 도달 가능합니다.
