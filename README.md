# 일렉트로닉 퍼플(Electronic Popple) iOS 리메이크 (1.0, 내부 v4.264)

DOS 원작을 기준으로 다시 만든 iOS 버전. 원본 게임 파일은 포함하지 않음.
에셋은 안드로이드 APK 추출본과 DOS 원작(.PSP 해독 복원 포함)에서 가져옴.

## 빌드

- GitHub Actions "Build unsigned IPA" 실행 → `EPopple-unsigned-ipa` 다운로드 (variant는 full 권장, slim은 HD 제외)
- AltStore / SideStore / Sideloadly 등으로 사이드로딩
- 로컬: `cd EPopple_project/ios && xcodegen generate && open EPoppleiOS.xcodeproj`

## 진단 로그

플레이 기록은 파일 앱 → EPopple → `launch.log`에 남음.
뭔가 이상하면 이 파일을 보내면 로그만으로 진단 가능. 1MB가 넘으면 자동 교체됨.

## 앱 구성

- 타이틀: 인트로 → 타이틀 → 캐릭터 선택 → 게임. OPTION/CREDIT/README 포함
- 게임: 풀스크린 플레이와 터치 컨트롤 오버레이. 스테이지 0~7 + 보스 5종, 세이브 2슬롯, CONTINUE, 효과음 102개·BGM 16곡

## 리소스 팩

- `game1.pack` + `game2.pack`: 스프라이트·데이터·효과음
- `hd1.pack`~`hd8.pack`: HD 업스케일 (캐릭터·이펙트 4배, 배경 2배). 전부 있어야 하며 하나라도 빠지면 해당 에셋은 SD로 나옴
- 타이틀·인트로·엔딩 아트는 `Resources/Title/` loose 파일

## 참고

- 버전별 변경 기록과 분석 근거는 `docs/ARENA.md` 참조
