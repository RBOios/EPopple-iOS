일렉트로닉 퍼블(Electronic Popple) iOS 리메이크 뼈대 (미검증)

원본 게임 파일은 제공하지 않습니다. 에셋은 안드로이드 APK에서 추출·재구성한 것입니다.

This is an unverified scaffold: the Swift code was written without Xcode and has never been compiled.
Expect small build errors on the first CI run.

## 빌드 (GitHub Actions, 서명 없는 IPA)
1. 이 폴더 내용을 GitHub 저장소에 올립니다 (`.github/workflows/build-ios.yml` 포함).
2. Actions -> "Build unsigned IPA" 실행 -> `EPopple-unsigned-ipa` 다운로드.
3. AltStore / SideStore / Sideloadly 등으로 사이드로딩합니다.

로컬: `cd EPopple_project/ios && xcodegen generate && open EPoppleiOS.xcodeproj`

## 현재 앱 기능
- Frames: 캐릭터 21세트 프레임 탐색, 걷기/공격 구간 지정 -> Save JSON (파일 앱의 앱 폴더에 저장)
- Stage: 배경 14개
- Effects: 이펙트 26개 + 효과음 38개 (BGM은 용량 문제로 미포함)

## 아직 모르는 것
애니메이션 구간, 프레임 시간, 히트박스, 적 배치, FLOOR*.DAT 의미 (Popple.exe 분석 필요)

## HD (픽셀아트 업스케일)
`EPopple_project/ios/Resources/HD/` 에 Scale2x(EPX)로 2배 키운 스프라이트·배경·이펙트가 들어 있습니다.
앱의 "HD (Scale2x)" 스위치로 원본/HD를 전환합니다. 좌표 데이터는 그대로이고 표시 크기만 원본 기준으로 유지합니다.
다시 만들기: `python3 scale2x.py Resources Resources/HD` (tools/scale2x.py)

## Popple.exe 분석
exe 안에 Watcom 디버그 심볼이 남아 있어 애니메이션 테이블과 플레이어 상태별 프레임 범위를 복원했습니다.
자세한 내용: `docs/ANALYSIS.md`. Frames 탭에 CPU/FAN 걷기·달리기·공격 등 기본 구간이 미리 채워집니다.

## 추가 스프라이트 (EPopple-extra-sprites.zip)
.PSP 포맷을 해독해 DOS 전용 세트 26개를 복원했습니다. 용량 때문에 별도 zip이며,
저장소 루트에 그대로 풀면(덮어쓰기) `Resources/Sprites`, `Resources/Data`(세트 목록 포함), `Resources/Data/anim`이 갱신됩니다.


## 분석 문서 요약
- docs/SPAWNS.md, EVENTS.md: 스테이지 배치/이벤트(카메라 트리거)
- docs/ENEMIES.md, HITBOX.md, BOSS_RULES.md, TTK.md: 적 HP, 판정, 피해량, 보스 규칙
- docs/ARENA.md: 위 규칙을 쓰는 Arena 프로토타입 (미컴파일)

## 압축 파일 구성 (용량 제한 때문에 분할)
`EPopple-iOS_1_core.zip`(코드·문서·데이터·무대·효과음)과 `EPopple-iOS_2_assets.zip`, `_3_assets.zip`, `_4_assets.zip`(스프라이트와 HD)을 **같은 폴더에 풀면** 하나의 저장소가 된다(`EPopple-iOS/` 아래로 합쳐진다).

> 빌드 참고: 앱 번들 루트에 `Resources`라는 이름의 폴더가 있으면 iOS가 번들 ID를 못 읽습니다. 그래서 CI(build-ios.yml)가 빌드 직전에 `ios/Resources` 를 `ios/GameData` 로 이름을 바꿉니다. 로컬 Xcode 빌드 시에도 같은 이름 변경이 필요합니다(`mv Resources GameData`).
