# Popple.exe 분석 결과

## 파일 구조
- `Popple.exe` = DOS/4GW 번들 LE 실행파일. LE 헤더는 파일 오프셋 10648. 데이터 페이지는 파일 0x36600부터.
- 오브젝트 1(코드, 베이스 0x10000, 1.1MB) = 파일 0x36600.. / 오브젝트 2(초기화 데이터, 28KB) = 파일 0x150600..
- 파일 끝 170KB(0x157600~)는 **Watcom C++ 디버그 심볼**이 그대로 남아 있음 (`W?이름$n타입` 형태의 맨글링 이름 3,865개).
  - 레코드: `u32 주소 | 5바이트 헤더 | u8 길이 | 이름`. (주소는 이름 앞에 있음)
  - 데이터 주소 = 오브젝트 2 오프셋(그대로 DS 상대), 함수 주소 = 오브젝트 1 오프셋(가상주소 = 0x10000 + 오프셋).
  - 소스 파일명(D:\POPPLE\WORK\a_*.cpp)과 클래스/함수 이름이 모두 있음 (Player, PlayerCPU, PlayerFAN, Stander1, Trans1, Chip1, Disc1, Boss1, Control*Stage* ...).
- `Byte.pop`/`Scene.pop`(320x200 FLI 계열 비주얼), `Ockxy.dat`, `Titlexy.dat`는 게임플레이와 무관한 연출 데이터.

## 복원된 것
1. **테이블**(`analysis/tables_by_class.json`): `Act*`(프레임 번호 시퀀스 또는 Z높이), `Atr*`(틱별 `+0x35` 값: **3=공격 판정 활성(scanAttack 호출), 1=피격 가능한 일반 상태, 2=무적(파워어택), 0=종료**), `Mov*`(틱별 이동량) 등 306개.
2. **플레이어 상태 → 프레임 범위**(`analysis/player_states.json`, `anim_ranges.json`): 함수 A_Walk, A_Run, A_Attack1 … 의 디스어셈블에서 `프레임 = 베이스 + (카운터 % 주기)` 패턴을 추출.
   - 검증: CPU 걷기 62~91(30프레임)·공격1 1558~1564를 직접 그려 확인(걷기/펀치 모션 맞음).
   - CPULV1~6X, FANLV1~6X 세트의 기본 구간으로 `Resources/Data/anim/<SET>.json`에 들어 있고, 앱 Frames 탭이 저장본이 없으면 이것을 불러옴.
3. 상태 번호/필드 오프셋: `[this+0x15]`=현재 프레임, `[this+0x35]`=공격판정값, `[this+0x42]`=상태, `[this+0x12e]`=공통 카운터, `[this+0x132]`=틱.

## 한계 (추측 표시)
- `note: "start"`는 첫 프레임만 알아낸 것(길이 미확정). `cycle`은 주기 확정, `table:*`은 Act 테이블의 최소~최대.
- fps는 30으로 가정한 값(프레임 틱 기준 확인 필요).
- 적(Stander1/Tracer1/Trans1/Chip/Disc/HighQuality)·보스·이벤트(Control*)는 같은 방법으로 추출 가능하나 아직 미수행.
- 히트박스 좌표(사각형)는 아직 못 찾음. 판정은 틱별 값(Atr) + 프레임 `extra` 4바이트가 후보.
- 적 배치/이벤트 스크립트는 `Control*Stage*`의 `createObjects*` 코드 안에 있음 (미분석).

## 재현
`tools/le.py`(LE 파서), `syms.py`(심볼 로드), `tables.py`(테이블), `stateinfo.py`(상태함수 분석, ndisasm 필요).

## 적 클래스 → 프레임 세트 (시각 검증 완료)
| 클래스 | 세트 | 근거 |
|---|---|---|
| Stander1, Tracer1 | REGISTX | 314~339 걷기 사이클 확인 (`analysis/enemy_check.png` 1~2행) |
| Trans1 | TRANSX | 539~ 사이클 확인 |
| Chip1, Chip2 | CHIPX | 470~473 |
| HighQuality | HQE1X | 30~ |
| Boss1 | HDDBOSS | 779~ |
| Condens | CONDENSX | 576~ |
| OldMan | OLDMAN2X | 140~ |
적 로직은 클래스당 `process` 한 함수 안에 상태 분기가 있어 상태 이름이 없습니다. 그래서 `Data/anim/<SET>.json`의 구간 이름은 `클래스_cycle|start_시작프레임` 형태이고, Frames 탭에서 직접 이름을 붙이면 됩니다.
DOS에만 있는 세트(DISCX, MOTORX, NUTX, BOLTX, ROACHX, PIANOX, MOUSEX, SNOWX, MONITORX ... 약 25개)는 안드로이드 PNG가 없어 `.PSP` 포맷 해독이 먼저 필요합니다.

## .PSP (Compiled SPR) 포맷 — 해독 완료 (117개 중 117개)
- 헤더: 12바이트 시그니처("Compiled SPR" 또는 0으로 채워짐, 무시) + u32 스프라이트 수 N + N×(u32 w, u32 h).
- 이어서 스프라이트마다 `u32 크기` + 행 데이터(h행). 행 하나 = `u8 L(왼쪽 투명)` + 반복{`u8 N` + N바이트 팔레트 인덱스 + `u8 G(투명 간격)`} (x가 w에 닿을 때까지) + `0xFF`(행 끝).
  - 픽셀 값에 0xFF가 들어갈 수 있으므로 행 끝은 폭 계산으로 판단. 완전 투명 행은 `L=w, FF`.
- 색: 인덱스 → 게임 팔레트(STAGE1.PAL, 6비트×4). 안드로이드 PNG와 대조해 120개 인덱스가 정확히 일치.
- MFM 프레임의 스프라이트 번호가 정확히 0..N-1 범위를 채움 → 해독 검증.
- 이 해독으로 DOS 전용 세트 26개(DISCX, MOTORX, NUTX, BOLTX, ROACHX, PIANOX, MOUSEX, SNOWX, WBOMBX, MONITORX, GCPUX, MEGABOSS, MOTORBS, OCKING, E3CHARX ...)를 PNG로 복원 (`EPopple-extra-sprites.zip`).
- 적 클래스→세트 추가 매핑(시각 검증): Disc1→DISCX, Motor→MOTORX, Nut1→NUTX, Roach→ROACHX, Piano→PIANOX, Mouse→MOUSEX, Snow→SNOWX, WalkBomb→WBOMBX, MegatronBoss→MEGABOSS.
