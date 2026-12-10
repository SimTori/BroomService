#pragma once

#include <atomic>
#include <cstdint>
#include <string>
#include <vector>

namespace broomservice {

// 개발 도구가 만들어 둔 캐시·빌드 산출물 하나
struct DevCacheItem {
    std::string tool;   // 예: "Xcode", "Homebrew"
    std::string label;  // 예: "DerivedData" (고정 문구)
    std::string child;  // 하위 항목 이름 (프로젝트, 버전 등), 없으면 ""
    std::string path;
    std::string note;   // 지우면 어떻게 되는지 짧게 (사실만)
    uint64_t size = 0;
    int64_t modified = 0;
    bool regenerates = true;  // 도구가 필요할 때 다시 만들거나 다시 내려받는지
};

// 홈 폴더에서 알려진 개발 도구 캐시 위치를 찾아 크기를 잰다. 1 MB 미만은 뺀다. 큰 것부터.
std::vector<DevCacheItem> scanDevCaches(const std::atomic<bool>* cancel = nullptr);

}  // namespace broomservice
