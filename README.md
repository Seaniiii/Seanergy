# Seanergy

리그 오브 레전드 무작위 총력전: 아수라장용 Windows 보조 도구입니다. Windows 한국어 OCR로 게임 화면의 증강 이름을 읽고, ARAMKit 통계와 연결합니다.

**[Windows용 최신 Seanergy 다운로드 (.zip)](https://github.com/Seaniiii/Seanergy/releases/latest/download/Seanergy-Windows.zip)**

압축을 모두 풀고 `Seanergy.exe`를 실행하세요.

## 실행

Windows 10 또는 11에서 Windows PowerShell 5.1과 한국어 OCR 언어 팩을 사용합니다. 저장소를 내려받은 폴더에서 실행합니다.

```powershell
powershell.exe -NoProfile -STA -File .\AugmentLens.ps1
```

아이콘이 있는 실행 파일이 필요하면 Windows PowerShell에서 `Build.ps1`을 실행해 `Seanergy.exe`를 빌드합니다. 빌드한 실행 파일과 소스 파일은 같은 폴더에 둡니다.

```powershell
powershell.exe -NoProfile -File .\Build.ps1
```

## 배포 ZIP으로 실행

[GitHub Releases](https://github.com/Seaniiii/Seanergy/releases) 또는 직접 받은 ZIP을 쓰는 경우, 쓰기 가능한 폴더에 압축을 모두 풀고 `Seanergy.exe`를 엽니다. 압축을 푼 같은 폴더에서 계속 실행하면 시작할 때마다 공개 최신 버전을 확인합니다. 새 버전의 다운로드와 검증이 끝난 후 해당 버전이 실행됩니다. 업데이트할 수 없으면 설치된 버전으로 실행합니다.

### 배포 ZIP 만들기

```powershell
powershell.exe -NoProfile -File .\Build-Release.ps1 -Version v0.1.0
```

빌드 결과는 `dist/Seanergy-Windows.zip`입니다. 최초 전달용 ZIP과 Release 첨부에 동일한 패키지 형식을 사용합니다. 이후에는 `v0.1.1`처럼 높은 버전의 태그를 푸시하면 GitHub Actions가 해당 태그의 소스로 ZIP을 만들어 Release에 등록합니다.

## 기능

- 챔피언 선택 중 내 챔피언, 후보, 대기석, 아군 및 남은 시간을 표시합니다. 후보 선택과 대기석 교체를 롤 클라이언트에 전달할 수 있습니다.
- 매칭 자동 수락은 기본으로 켜져 있으며 앱에서 끌 수 있습니다.
- 경기에서 증강 선택창을 감지하면 게임 카드의 위치에 맞춰 증강 이름, 등급, 내 챔피언 기준 등급 내 순위와 해당 챔피언의 표본 경기 수를 표시합니다. 챔피언 표본이 3,000경기 미만이면 순위 옆에 경고를 표시하며, 전체 챔피언의 픽률과 표본은 아래에 따로 표시합니다.
- 경기 중 내 능력치를 2초마다 갱신합니다. 라이엇 ID는 앱에서 확인하고 복사할 수 있습니다.
- 챔피언 선택과 경기 중에 내 챔피언의 **아이템 빌드**를 최대 3개 표시합니다. 유형별로 자주 쓰이는 첫 3코어 구매 순서와 해당 순서로 세 아이템을 완성한 경기의 승률·경기 수를 보여줍니다. 후속 아이템은 별도 후보로 표시합니다. Data Dragon 아이콘에 마우스를 올리면 한국어 이름을 확인할 수 있습니다. 빌드는 증강 연계를 제외한 ARAMKit 집계를 사용합니다.
- 통계 열기는 브라우저에서 해당 챔피언의 ARAMKit 한국어 페이지를 엽니다.

## 데이터와 개인정보

라이엇 ID와 경기 정보는 실행 중인 로컬 롤 클라이언트에서 읽습니다. 이 앱은 화면 캡처, OCR 원문, 라이엇 ID는 외부로 전송하지 않습니다. ARAMKit에는 패치와 챔피언 ID에 해당하는 공개 집계 데이터를 요청합니다. 다운로드한 집계는 사용자별 앱 데이터 폴더에 저장됩니다.

- 증강 기본 목록과 픽률 · [ARAM Mayhem 공개 데이터](https://arammayhem.com/data/), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). 앱의 `augments.json`에서 사용합니다.
- 증강 한글 이름, 아이콘 인식용 축소 패턴, 경기 집계 · [ARAMKit](https://aramkit.com/ko-KR). 집계 데이터는 앱에서 받아옵니다.
- 챔피언 이름, 선택 화면 일러스트와 초상화 · [Riot Data Dragon](https://developer.riotgames.com/docs/lol#data-dragon).
- 화면 배치 참고 · [AramHex](https://github.com/czgreat/aramhex/blob/17ef65cd3767867d924e196bc401582988c179df/lolhex/vision/champselect.py), [ARAM Mayhem Tracker](https://github.com/Sygnano/aram-mayhem-tracker/blob/ecfa004fe855a2a5dfbb2c37b818039f5bc72bf1/crates/mayhem-core/src/layout.rs).

Seanergy는 Riot Games의 공식 제품이 아닙니다. League of Legends 및 Riot Games 관련 상표는 Riot Games, Inc.의 소유입니다. 배포 시에는 [라이엇 개발자 정책](https://developer.riotgames.com/docs/lol#game-policy)의 등록 조건과 증강 승률 표시에 관한 규정을 확인해야 합니다.
