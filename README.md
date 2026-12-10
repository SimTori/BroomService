<p align="center">
  <img src="docs/icon.png" width="128" alt="BroomService 아이콘">
</p>

<h1 align="center">BroomService</h1>

<p align="center">
  가볍고 투명한 Mac 정리 도구 — 보여 주기만 하고, 고르는 건 언제나 당신이 합니다.
</p>

<p align="center">
  <a href="https://github.com/SimTori/BroomService/releases/latest"><img src="https://img.shields.io/github/v/release/SimTori/BroomService?label=%EB%B2%84%EC%A0%84" alt="최신 버전"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-lightgrey?logo=apple" alt="macOS 13+">
  <img src="https://img.shields.io/badge/C%2B%2B20%20%2B%20AppKit-blue" alt="C++20 + AppKit">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT"></a>
</p>

<p align="center">
  <b>한국어</b> · <a href="README.en.md">English</a>
</p>

---

> [!IMPORTANT]
> **모든 결정은 사용자가 합니다.** 어떤 항목도 미리 선택되지 않고, "추천"으로 대신 고르지 않습니다.
> 앱은 크기·날짜·출처 같은 사실만 보여 주며, 삭제·실행·끄기는 직접 체크한 항목에 대해서만 확인을 거쳐 이루어집니다.
> 삭제는 **휴지통으로 이동**이라 휴지통을 비우기 전까지 되돌릴 수 있고, 모든 스캔은 **중지** 버튼으로 멈출 수 있습니다.

## 설치

1. [Releases](https://github.com/SimTori/BroomService/releases/latest)에서 `BroomService-x.y.z.zip`을 받아 압축을 풀고, `BroomService.app`을 응용 프로그램 폴더로 옮깁니다.
2. 처음 열 때 "Apple에서 확인할 수 없습니다"라는 창이 뜨면 **완료**를 누릅니다.
3. **시스템 설정 › 개인정보 보호 및 보안**에서 "BroomService이(가) 차단되었습니다" 옆의 **그래도 열기**를 누릅니다. 처음 한 번만 하면 됩니다.

<details>
<summary>터미널로 하기</summary>

```bash
xattr -dr com.apple.quarantine /Applications/BroomService.app
```

이 앱은 Apple 공증을 받지 않은 오픈소스 앱입니다. 아래 [직접 빌드](#직접-빌드)로 소스에서 만들 수도 있습니다.
</details>

## 기능

### 🧹 앱 정리

- **앱** — `/Applications`, `~/Applications`의 앱을 크기와 마지막 사용일(Spotlight)로 보여 줍니다. "90일 이상 미사용" 같은 필터로 골라 **관련 설정·캐시 파일까지 함께** 휴지통으로 옮깁니다.
- **업데이트** — Homebrew cask, App Store, Sparkle 피드로 새 버전을 확인합니다. Homebrew는 터미널에서 `brew upgrade`, App Store는 스토어 페이지, Sparkle 앱은 앱을 열어 업데이트합니다.
- **찌꺼기 파일** — `~/Library`(Caches, Preferences, Containers, Application Support 등)에서 **더 이상 설치되어 있지 않은 앱**의 파일을 찾습니다. 같은 개발사 앱이 남아 있으면 따로 표시합니다.

### 🗂️ 정리함

데스크탑·문서·다운로드·사진·동영상·음악 폴더를 스캔해 탭별로 보여 줍니다.

| 탭 | 내용 |
|:--|:--|
| 중복 파일 | 내용이 완전히 같은 파일 (크기 → 앞/뒤 64KB 해시 → 전체 SHA-256). 통째로 복사된 폴더는 한 항목으로 묶습니다. |
| 비슷한 이미지 | dHash로 찾은 연사·보정본·크기만 다른 사본 |
| 크고 오래된 파일 | 50 MB 이상, 마지막 사용일로 거르기 |
| 다운로드 | 내려받은 앱별로 묶음 (quarantine 정보) |
| 개발 도구 | Xcode·시뮬레이터·Homebrew·npm·pip·Gradle·JetBrains·VS Code 등의 캐시를 도구별로, 지우면 다시 만들어지는지도 함께 |

### 💽 디스크 용량

홈 폴더 / 시작 디스크 전체 / 고른 폴더를 멀티스레드(`getattrlistbulk`)로 스캔해 **트리맵**으로 보여 줍니다. 칸을 누르면 폴더 안으로 들어가고, 오른쪽 클릭으로 Finder에서 보기·휴지통 이동을 할 수 있습니다.

### ⚙️ 성능

- **유지보수 작업** — 정리 가능한 공간(로컬 스냅숏) 비우기, DNS 캐시, Mail 색인 압축, Spotlight 재색인, Launch Services 재구축, 글꼴 캐시, purge. 관리자 작업은 암호 한 번으로 함께 실행합니다.
- **로그인 항목** — System Events로 읽고 제거합니다.
- **백그라운드 항목** — LaunchAgents/Daemons를 `launchctl disable`로 끄고 다시 켭니다.

### 🧠 메모리

활동 모니터와 같은 기준(앱 메모리·와이어드·압축·캐시)으로 실시간 사용량, 메모리 압박, 스왑, 2분 추이 그래프, 메모리를 많이 쓰는 프로세스를 보여 줍니다. **메모리 최적화**는 관리자 인증 후 `purge`를 실행합니다.

### 🕘 정리 기록

BroomService로 휴지통에 옮긴 항목을 날짜·출처별로 기록합니다. **휴지통에서 보기**를 누르면 Finder 휴지통에서 선택되고, Finder의 **되돌려 놓기**(⌘⌫)로 원래 위치에 돌려놓을 수 있습니다. 휴지통에 남아 있는지, 돌아왔는지, 비워졌는지도 표시합니다.

### ✨ 그 밖에

| | |
|:--|:--|
| **지난번과 비교** | 다음 스캔에서 달라진 만큼을 보여 줍니다. 앱 정리·정리함은 탭마다 "지난 스캔(12월 3일)보다 +1.2 GB · 항목 +3개", 디스크 용량은 폴더마다 늘어난 크기(주황)·줄어든 크기(초록). 중지한 스캔은 비교하지 않습니다. |
| **무시 목록** | 남겨 두기로 한 항목을 **무시하기**로 숨깁니다. 파일은 건드리지 않고, 앱 메뉴 › **무시 목록…**에서 다시 보이게 할 수 있습니다. |
| **메뉴 막대 아이콘** | 디스크 여유 공간과 메모리 사용량을 보고, 각 화면의 스캔을 바로 시작합니다. 아이콘 옆에 여유 공간이나 메모리 사용량을 띄울 수 있고, 아이콘이 있으면 창을 닫아도 앱이 남습니다. |
| **정기 점검 알림** | 매주 월요일 또는 매월 1일 오전 10시에 "점검해 볼 때" 알림 하나 (기본값: 끄기). 알림은 아무것도 스캔하거나 지우지 않습니다. |
| **업데이트 확인** | 앱 메뉴 › **업데이트 확인…**으로 GitHub Releases와 비교합니다. 새 버전이 있으면 릴리스 페이지를 열 뿐, 설치는 직접 합니다. 시작할 때 자동 확인은 켤 때만 합니다. |
| **한국어 / English** | 기본은 macOS 언어를 따르고, 앱 메뉴 › **언어**에서 바꿀 수 있습니다. |

## 권한

전체 디스크 접근 권한은 쓰지 않습니다. 대신 필요한 권한을 **하나씩** 정합니다 (앱 메뉴 › **권한 확인…**).

- 데스크탑 폴더 · 문서 폴더 · 다운로드 폴더 · iCloud Drive · 다른 앱의 데이터 · System Events 제어
- 각각 **허용** 또는 **제외**를 고릅니다. 정하지 않은 권한은 그 권한이 필요한 스캔을 시작할 때 묻습니다.
- 제외한 위치는 모든 스캔에서 빠집니다. 허용했는데 macOS에서 꺼져 있으면 알려 주고 시스템 설정을 열 수 있습니다.
- 📷 **사진 보관함은 언제나 스캔하지 않습니다** (`*.photoslibrary`, `~/Library/Photos`).
- 메모리 최적화와 일부 유지보수 작업은 실행할 때마다 관리자 암호를 묻습니다.

> [!NOTE]
> 정리 기록이 휴지통에서 직접 꺼내지 않는 이유: macOS는 전체 디스크 접근 권한이 없는 앱이 휴지통(`~/.Trash`)에서 파일을 꺼내는 것을 막습니다 (Finder에 요청해도 마찬가지). 그래서 Finder 휴지통에서 보여 주고, 되돌려 놓기는 Finder에서 직접 합니다.

## 직접 빌드

요구 사항: macOS 13+, Xcode Command Line Tools, CMake

```bash
./build.sh          # build/BroomService.app 생성
./build.sh run      # 빌드 후 실행
./build.sh install  # /Applications에 설치
```

터미널용 엔진 확인 도구도 함께 빌드됩니다:

```bash
build/broomservice-cli apps | leftovers | updates | memory | disk <경로> | clutter | devcaches | launch
```

<details>
<summary>코드 구조</summary>

```
src/core/            C++20 엔진 (UI 의존성 없음)
  AppScanner         .app 번들 분석, 크기·마지막 사용일·내부 번들 ID
  LeftoverScanner    설치된 번들 ID 색인 → ~/Library 찌꺼기 판별, 앱별 관련 파일
  UpdateChecker      Homebrew / App Store / Sparkle 업데이트 확인 (libcurl)
  DiskScanner        병렬 디렉터리 스캔 → DiskNode 트리 (작은 파일은 묶어서 메모리 절약)
  Treemap            squarified treemap 레이아웃
  MemoryMonitor      host_statistics64, proc_pid_rusage
  FileWalker         getattrlistbulk 병렬 파일 목록
  ClutterScanner     중복·유사 이미지·큰 파일·다운로드 분석
  DevCaches          개발 도구 캐시 위치와 크기
  SystemItems        launchd 항목, 정리 가능한 공간, 오디오 재생 감지
  Json, CFUtil, Util 보조 코드
src/app/             AppKit UI (Objective-C++), 정리 기록·무시 목록·업데이트 확인·메뉴 막대 아이콘·정기 점검 알림·지난번과 비교 포함
resources/           Info.plist, 앱 아이콘, en.lproj / ko.lproj 문구
tools/               broomservice-cli, 아이콘 생성기
docs/                README 이미지
```

- 앱 데이터는 `~/Library/Application Support/BroomService/`에 저장됩니다: `history.json`(정리 기록), `ignore.json`(무시 목록), `compare/`(지난번과 비교).
- 영어 문구는 `resources/en.lproj/Localizable.strings`에 있고, 한국어 원문이 키입니다.
- 업데이트를 확인할 저장소는 `Info.plist`의 `BSUpdateRepository`입니다.
</details>

## 참고

- macOS는 남는 RAM을 파일 캐시로 쓰므로 "여유 메모리"가 적은 것은 정상입니다. 최적화는 메모리 압박이 높을 때만 체감 효과가 있습니다.
- 찌꺼기 판별은 번들 ID 기반 추정입니다. 특히 "앱 지원 파일", "컨테이너"는 데이터가 들어 있을 수 있으니 확인 후 정리하세요.
- 새 버전으로 업데이트하면 macOS가 폴더 접근과 System Events 권한을 다시 물을 수 있습니다.

<details>
<summary>메모리 최적화 중 스피커에서 "지직" 소리가 나는 이유</summary>

`purge`는 디스크 캐시 전체를 디스크와 동기화한 뒤 한꺼번에 내보냅니다. 그 몇 초 동안 커널이 메모리·디스크 작업으로 바빠지고, 재생 중인 앱과 `coreaudiod`의 코드·오디오 데이터까지 캐시에서 빠져 다시 읽어 와야 합니다. 오디오 스레드는 수 ms 안에 다음 버퍼를 채워야 하는데 이를 놓치면(버퍼 언더런) 끊김·지직 소리가 납니다. 하드웨어에는 해가 없고, BroomService는 재생 중일 때 먼저 경고합니다.
</details>

## 라이선스

[MIT](LICENSE)
