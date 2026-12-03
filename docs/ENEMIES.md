# 적 능력치 (생성자에서 복원)

`setAttacked`가 `[this+0x3a] -= 받은 피해`를 하므로 `+0x3a`는 **HP**. `+0x53`은 HP와 비례하는 소형 정수(1~8)로 의미 미확정(점수/아이템 드롭 등급 추정). Stander1은 `+0x89`(마지막 인자 a)가 1이면 강화형(HP 60, 피격 반응 6/10, `+0x53`=3), 0이면 일반형(HP 16, 반응 2/4, `+0x53`=1).

| 클래스 | 생성자 | HP | +0x53 |
|---|---|---|---|
| Disc1 | (iiiiiii) | 24 | 1 |
| Condens | (iiaiiiii) | 32 | 2 |
| Tracer1 | (iiiiiii) | 32 | 2 |
| Bolt1 | (iiiiiii) | 40 | 2 |
| HighQuality | (iiiiiii) | 40 |  |
| Monitor | (iiii) | 60 | 3 |
| Roach | (iiiaaia) | 60 | 3 |
| Stander1 | (iiiiiiia) | 60 / 16 | 3 / 1 |
| WalkBomb | (iiiiaa) | 60 | 2 |
| Snow | (iiiiiiiaa) | 86 | 3 |
| Trans1 | (iiiiaaiiiaaa) | 40 / 90 / 64 | 2 / 4 / 3 |
| Nut1 | (iiiiiii) | 94 | 4 |
| Key2 | (iiiia) | 115 | 4 |
| Boss1 | (iiii) | 120 |  |
| Piano | (iiiiiii) | 130 | 5 |
| Motor | (iiaiiiiia) | 147 / 100 | 6 / 4 |
| Mouse | (iiaiiiii) | 180 | 7 |
| Enter | (iiiiiii) | 200 | 8 |
| Ocking | (iii) | 300 |  |
| MotorBoss | (iiiiiii) | 360 |  |
| MegatronBoss | (iiiiiii) | 600 |  |

여러 값은 생성자 안의 분기(변종·모드)별 값이다. 분기 조건은 클래스마다 달라 순서만 기록. 보스 일부(Boss1=120, MotorBoss=360, MegatronBoss=600, Ocking=300)는 생성자 상수. 플레이어가 주는 피해량(`setAttacked`의 dl)과 Boss2/3/4, 스테이지6 적은 미추출.