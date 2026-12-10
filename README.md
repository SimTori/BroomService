# BroomService — Mac 정리 도구

**한국어** | [English](README.en.md)

C++ 코어 엔진 + 네이티브 AppKit(Objective-C++) UI로 만든 macOS 정리 앱입니다.

## 기능

| 화면 | 기능 |
|---|---|
| **앱 정리 → 앱** | `/Applications`, `~/Applications`의 앱을 스캔해 크기와 마지막 사용일(Spotlight)을 보여줍니다. "90일 이상 미사용" 같은 필터로 오래된 앱을 골라 **관련 설정·캐시 파일까지 함께** 휴지통으로 옮깁니다. |
| **앱 정리 → 업데이트** | Homebrew cask, App Store(iTunes lookup), Sparkle 피드(`SUFeedURL`)로 최신 버전을 확인합니다. Homebrew는 터미널에서 `brew upgrade`, App Store는 스토어 페이지, Sparkle 앱은 앱을 실행해 업데이트합니다. |
| **앱 정리 → 찌꺼기 파일** | `~/Library`의 Caches, Preferences, Containers, Application Support 등에서 **더 이상 설치되어 있지 않은 앱**의 번들 ID로 된 항목을 찾습니다. 같은 개발사 앱이 남아 있으면 "같은 개발사 앱 있음"으로 표시합니다. |
| **정리함** | 데스크탑·문서·다운로드·사진·동영상·음악 폴더를 스캔해 ① 내용이 완전히 같은 **중복 파일**(크기 → 앞/뒤 64KB 해시 → 전체 SHA-256, 통째로 복사된 폴더는 한 항목으로 묶음) ② dHash로 찾은 **비슷한 이미지**(연사·보정본·크기만 다른 사본) ③ **크고 오래된 파일**(50 MB 이상, 마지막 사용일 필터) ④ 내려받은 앱별 **다운로드**(quarantine 정보) ⑤ **개발 도구** 캐시(Xcode DerivedData·기기 지원 파일·보관함, 시뮬레이터, Homebrew·npm·Yarn·pnpm·pip·uv·Gradle·Maven·CocoaPods·Cargo·Go, JetBrains·Unity·VS Code·Cursor)를 도구별로 보여 줍니다. 지우면 다시 만들어지는지도 표시합니다. |
| **디스크 용량** | 홈 폴더 / 시작 디스크 전체 / 임의 폴더를 멀티스레드(`getattrlistbulk`)로 스캔하고 squarified 트리맵으로 시각화합니다. 칸을 누르면 폴더 안으로 들어가고, 오른쪽 클릭으로 Finder에서 보기·휴지통 이동이 가능합니다. |
| **성능** | **유지보수 작업**: 정리 가능한 공간(로컬 스냅숏) 비우기, DNS 캐시, Mail 색인 압축, Spotlight 재색인, Launch Services 재구축, 글꼴 캐시, purge — 관리자 작업은 암호 한 번으로 함께 실행. **로그인 항목**: System Events로 읽고 제거. **백그라운드 항목**: LaunchAgents/Daemons를 `launchctl disable`로 끄기·다시 켜기 (앱 번들 내장 항목은 시스템 설정에서 관리). |
| **메모리** | 활동 모니터와 같은 기준(앱 메모리·와이어드·압축·캐시)의 실시간 사용량, 메모리 압박, 스왑, 2분 추이 그래프, 메모리 상위 프로세스를 보여줍니다. "메모리 최적화"는 관리자 인증 후 `purge`로 비활성 메모리·디스크 캐시를 비웁니다. |
| **정리 기록** | BroomService로 휴지통에 옮긴 항목을 날짜·출처(앱 정리 / 정리함 / 디스크 용량)별로 기록합니다. 휴지통에 아직 있는 항목은 골라서 **휴지통에서 보기**를 누르면 Finder 휴지통에서 선택되고, Finder의 **되돌려 놓기**(⌘⌫)로 원래 위치에 돌려놓을 수 있습니다. 휴지통에 남아 있는지, 원래 위치로 돌아왔는지, 비워졌는지도 표시합니다. 기록은 `~/Library/Application Support/BroomService/history.json`에 저장됩니다. |
| **무시 목록** | 스캔할 때마다 나오지만 남겨 두기로 한 항목(일부러 두는 큰 파일, 지우지 않을 앱 등)을 **무시하기**로 목록에서 숨깁니다. 앱 정리와 정리함의 모든 탭에서 쓸 수 있고, 무시한 탭에서만 숨겨집니다. 파일은 건드리지 않으며, 앱 메뉴 › **무시 목록…**에서 언제든 다시 보이게 할 수 있습니다. `~/Library/Application Support/BroomService/ignore.json`에 저장됩니다. |
| **업데이트 확인** | 앱 메뉴 › **업데이트 확인…**으로 GitHub Releases의 최신 버전과 비교합니다. 새 버전이 있으면 알려 주고 릴리스 페이지를 열 뿐, 내려받기·설치는 직접 합니다. **시작할 때 업데이트 확인**을 켜면 앱을 열 때 하루 한 번 확인합니다 (기본값: 꺼짐). 확인할 저장소는 `Info.plist`의 `BSUpdateRepository`입니다. |
| **언어** | 한국어와 영어를 지원합니다. 기본은 macOS 언어 설정을 따르고, 앱 메뉴 › **언어**에서 한국어 / English를 직접 고를 수 있습니다 (바꾸면 다시 열어야 적용). 영어 문구는 `resources/en.lproj/Localizable.strings`에 있고, 한국어 원문이 키입니다. |
| **메뉴 막대 아이콘** | 메뉴 막대 아이콘을 누르면 디스크 여유 공간과 메모리 사용량(메모리 압박 포함)을 보여 주고, 앱 정리 / 정리함 / 디스크 용량 / 성능 스캔을 바로 시작합니다 (창이 열리고 결과는 창에서 직접 고릅니다). 메뉴 막대에 아이콘만 둘지, 여유 공간이나 메모리 사용량을 함께 띄울지 고를 수 있습니다. 아이콘이 있으면 창을 닫아도 앱이 남아 있으며, 아이콘은 그 메뉴나 앱 메뉴 › **메뉴 막대 아이콘 보기**로 숨기거나 다시 켭니다. |

**모든 결정은 사용자가 합니다.** 어떤 항목도 미리 선택되지 않고, "추천"으로 대신 고르지 않습니다. 앱은 크기·날짜·출처 같은 사실만 보여 주며, 삭제·실행·끄기는 모두 직접 체크한 항목에 대해서만, 확인 대화상자를 거쳐 이루어집니다. 삭제는 **휴지통으로 이동**이라, 휴지통을 비우기 전까지는 **정리 기록**에서 되돌릴 수 있습니다.

모든 스캔은 진행 중에 **중지** 버튼으로 멈출 수 있습니다.

## 빌드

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

## 권한

- 전체 디스크 접근 권한은 쓰지 않습니다. 대신 아래 권한을 **하나씩** 정합니다 (앱 메뉴 › 권한 확인…):
  - 데스크탑 폴더 · 문서 폴더 · 다운로드 폴더 · iCloud Drive · 다른 앱의 데이터 · System Events 제어
  - 각각 **허용** 또는 **제외**를 고릅니다. 정하지 않은 권한은 그 권한이 필요한 스캔을 시작할 때 하나씩 묻습니다 (허용 / 제외 / 취소).
  - 제외한 위치는 모든 스캔(정리함, 앱 찌꺼기 크기, 디스크 용량)에서 빠집니다.
  - 허용했는데 macOS에서 꺼져 있으면 알려 주고, 시스템 설정의 해당 화면을 열 수 있습니다.
- **사진 보관함은 언제나 스캔하지 않습니다** (`*.photoslibrary`, `~/Library/Photos`).
- 메모리 최적화와 일부 유지보수 작업은 실행할 때마다 관리자 암호를 묻습니다.
- **자동화(System Events)**: 성능 › 로그인 항목을 읽으려면 처음 스캔할 때 뜨는 허용 창에서 허용하세요.

> 정리 기록이 휴지통에서 직접 꺼내지 않는 이유: macOS는 전체 디스크 접근 권한이 없는 앱이 휴지통(`~/.Trash`)에서 파일을 꺼내는 것을 막습니다 (Finder에 요청해도 마찬가지). 그래서 항목을 Finder 휴지통에서 보여 주고, 되돌려 놓기는 Finder에서 직접 합니다.

## 구조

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
src/app/             AppKit UI (Objective-C++), 정리 기록·무시 목록·업데이트 확인·메뉴 막대 아이콘 포함
resources/           Info.plist, 앱 아이콘, en.lproj / ko.lproj 문구
tools/               broomservice-cli, 아이콘 생성기
```

## 참고

- macOS는 남는 RAM을 파일 캐시로 쓰므로 "여유 메모리"가 적은 것은 정상입니다. 최적화는 메모리 압박이 높을 때만 체감 효과가 있습니다.
- 찌꺼기 판별은 번들 ID 기반 추정입니다. 특히 "앱 지원 파일", "컨테이너"는 데이터가 들어 있을 수 있으니 확인 후 정리하세요.
- **메모리 최적화 중 스피커에서 "지직" 소리가 나는 이유**: `purge`는 디스크 캐시 전체를 디스크와 동기화한 뒤 한꺼번에 내보냅니다. 그 몇 초 동안 커널이 메모리·디스크 작업으로 바빠지고, 재생 중인 앱과 `coreaudiod`의 코드·오디오 데이터까지 캐시에서 빠져 다시 읽어 와야 합니다. 오디오 스레드는 수 ms 안에 다음 버퍼를 채워야 하는데 이를 놓치면(버퍼 언더런) 끊김·지직 소리가 납니다. 하드웨어에는 해가 없고, BroomService는 재생 중일 때 먼저 경고합니다.
