#pragma once

#include <atomic>
#include <string>
#include <vector>

#include "AppScanner.hpp"

namespace broomservice {

struct UpdateInfo {
    enum class Source { Sparkle, AppStore, Homebrew };

    std::string appName;
    std::string appPath;         // Homebrew 전용 패키지는 비어 있을 수 있다
    std::string currentVersion;
    std::string latestVersion;
    std::string link;            // App Store 페이지 / 다운로드 주소
    std::string caskToken;       // Homebrew cask 이름
    Source source = Source::Sparkle;
};

struct UpdateReport {
    std::vector<UpdateInfo> updates;
    size_t checkedCount = 0;
};

// 앱마다 가장 알맞은 경로(Homebrew → App Store → Sparkle 피드)로 최신 버전을 확인한다.
UpdateReport checkForUpdates(const std::vector<AppInfo>& apps, const std::atomic<bool>* cancel = nullptr);

// 1.10.2 > 1.9 처럼 구성 요소별로 비교. a > b 이면 양수.
int compareVersions(const std::string& a, const std::string& b);

const char* sourceName(UpdateInfo::Source s);
std::string findBrew();

}  // namespace broomservice
