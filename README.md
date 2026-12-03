# Seanergy

리그 오브 레전드 무작위 총력전: 아수라장용 Windows 보조 도구입니다. Windows 한국어 OCR로 게임 화면의 증강 이름을 읽고, ARAMKit 통계와 연결합니다.

## 실행

Windows 10 또는 11에서 Windows PowerShell 5.1과 한국어 OCR 언어 팩을 사용합니다. 저장소를 내려받은 폴더에서 실행합니다.

```powershell
powershell.exe -NoProfile -STA -File .\AugmentLens.ps1
```

아이콘이 있는 실행 파일이 필요하면 Windows PowerShell에서 `Build.ps1`을 실행해 `Seanergy.exe`를 빌드합니다. 빌드한 실행 파일과 소스 파일은 같은 폴더에 둡니다.

```powershell
powershell.exe -NoProfile -File .\Build.ps1
```

## 기능

- 챔피언 선택 중 내 챔피언, 후보, 대기석, 아군 및 남은 시간을 표시합니다. 후보 선택과 대기석 교체를 롤 클라이언트에 전달할 수 있습니다.
- 매칭 자동 수락은 기본으로 켜져 있으며 앱에서 끌 수 있습니다.
- 경기에서 증강 선택창을 감지하면 게임 카드의 위치에 맞춰 증강 이름, 등급, 내 챔피언 기준 등급 내 순위, 전체 픽률과 표본 경기 수를 표시합니다. 3,000경기 미만은 경고 아이콘으로 표시합니다.
- 경기 중 내 능력치를 2초마다 갱신합니다. 라이엇 ID는 앱에서 확인하고 복사할 수 있습니다.
- 챔피언 선택과 경기 중에 내 챔피언의 **아이템 빌드**를 최대 3개 표시합니다. 각 빌드에는 핵심 아이템 구매 순서, 후속 후보 및 표본 경기 수가 표시됩니다. Data Dragon 아이콘에 마우스를 올리면 한국어 이름을 확인할 수 있습니다. 빌드는 증강 연계를 제외한 ARAMKit 집계를 사용합니다.
- 통계 열기는 브라우저에서 해당 챔피언의 ARAMKit 한국어 페이지를 엽니다.

## 데이터와 개인정보

라이엇 ID와 경기 정보는 실행 중인 로컬 롤 클라이언트에서 읽습니다. 이 앱은 화면 캡처, OCR 원문, 라이엇 ID는 외부로 전송하지 않습니다. ARAMKit에는 패치와 챔피언 ID에 해당하는 공개 집계 데이터를 요청합니다. 다운로드한 집계는 사용자별 앱 데이터 폴더에 저장됩니다.

- 증강 기본 목록과 픽률 · [ARAM Mayhem 공개 데이터](https://arammayhem.com/data/), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). 앱의 `augments.json`에서 사용합니다.
- 증강 한글 이름, 아이콘 인식용 축소 패턴, 경기 집계 · [ARAMKit](https://aramkit.com/ko-KR). 집계 데이터는 앱에서 받아옵니다.
- 챔피언 이름, 선택 화면 일러스트와 초상화 · [Riot Data Dragon](https://developer.riotgames.com/docs/lol#data-dragon).
- 화면 배치 참고 · [AramHex](https://github.com/czgreat/aramhex/blob/17ef65cd3767867d924e196bc401582988c179df/lolhex/vision/champselect.py), [ARAM Mayhem Tracker](https://github.com/Sygnano/aram-mayhem-tracker/blob/ecfa004fe855a2a5dfbb2c37b818039f5bc72bf1/crates/mayhem-core/src/layout.rs).

Seanergy는 Riot Games의 공식 제품이 아닙니다. League of Legends 및 Riot Games 관련 상표는 Riot Games, Inc.의 소유입니다. 배포 시에는 [라이엇 개발자 정책](https://developer.riotgames.com/docs/lol#game-policy)의 등록 조건과 증강 승률 표시에 관한 규정을 확인해야 합니다.
