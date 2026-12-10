#pragma once

#include <atomic>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace broomservice {

struct AppInfo {
    std::string name;          // Finder에 보이는 이름 (.app 제외)
    std::string path;          // /Applications/Foo.app
    std::string bundleId;
    std::string version;       // CFBundleShortVersionString
    std::string build;         // CFBundleVersion
    std::string sparkleFeed;   // SUFeedURL (Sparkle 업데이트 피드)
    std::vector<std::string> nestedBundleIds;  // 헬퍼, 익스텐션 등 내부 번들 ID
    uint64_t sizeBytes = 0;
    int64_t lastUsed = 0;      // Spotlight kMDItemLastUsedDate (unix time, 0 = 기록 없음)
    int64_t dateAdded = 0;     // Spotlight kMDItemDateAdded
    bool isApple = false;
    bool fromAppStore = false;
};

using ProgressFn = std::function<void(size_t done, size_t total)>;

// 사용자가 설치한 앱 위치: /Applications, ~/Applications
std::vector<std::string> userAppRoots();
// 시스템 앱 위치 (찌꺼기 판별용 인덱스에만 사용)
std::vector<std::string> systemAppRoots();

// roots 아래의 .app 번들을 찾는다. 하위 폴더는 2단계까지 탐색한다.
std::vector<AppInfo> scanApplications(const std::vector<std::string>& roots, bool deepScan,
                                      const ProgressFn& progress = {},
                                      const std::atomic<bool>* cancel = nullptr);

// Spotlight에 등록된 모든 앱 번들의 ID (다른 위치에 설치된 앱까지 포함).
std::vector<std::string> spotlightBundleIds();

}  // namespace broomservice
