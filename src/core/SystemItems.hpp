#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace broomservice {

// launchd에 등록된 백그라운드 항목 (LaunchAgents / LaunchDaemons plist)
struct LaunchItem {
    enum class Scope {
        UserAgent,    // ~/Library/LaunchAgents      (권한 불필요)
        GlobalAgent,  // /Library/LaunchAgents       (사용자 세션에서 실행)
        Daemon,       // /Library/LaunchDaemons      (root로 실행)
        Embedded,     // 앱 번들 안의 SMAppService 항목 (시스템 설정에서 관리)
    };

    std::string label;
    std::string plistPath;
    std::string program;   // 실행 파일 경로
    std::string appPath;   // 실행 파일이 들어 있는 .app (없으면 "")
    std::string displayName;
    Scope scope = Scope::UserAgent;
    bool disabled = false; // launchctl disable 상태
    bool running = false;
    int pid = 0;
};

std::vector<LaunchItem> scanLaunchItems();
const char* scopeName(LaunchItem::Scope s);

// launchctl 명령 (스크립트 한 줄). needsAdmin이 true면 관리자 권한으로 실행해야 한다.
std::string launchctlDisableCommand(const LaunchItem& item, bool& needsAdmin);
std::string launchctlEnableCommand(const LaunchItem& item, bool& needsAdmin);

// APFS "정리 가능한 공간" (시스템이 필요할 때 비울 수 있는 공간) 추정치
uint64_t purgeableBytes();
// 로컬 Time Machine 스냅숏 개수
int localSnapshotCount();

// 지금 어떤 오디오 출력 장치라도 재생 중이면 true (CoreAudio)
bool isAudioPlaying();

// Mail 앱의 Envelope Index 데이터베이스 경로들 (Mail을 쓰지 않거나 권한이 없으면 빈 목록)
std::vector<std::string> mailEnvelopeIndexes();

}  // namespace broomservice
