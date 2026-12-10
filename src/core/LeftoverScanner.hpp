#pragma once

#include <atomic>
#include <cstdint>
#include <string>
#include <unordered_set>
#include <vector>

#include "AppScanner.hpp"

namespace broomservice {

// 설치되어 있는 번들 ID 색인. 찌꺼기 여부를 판별할 때 쓴다.
class InstalledIndex {
public:
    void add(const std::string& bundleId);
    void add(const AppInfo& app);

    // id 자체, 또는 id의 상위/하위 번들이 설치되어 있으면 true.
    bool isInstalled(const std::string& lowerId) const;
    // 같은 개발사(com.vendor)의 앱이 하나라도 설치되어 있으면 true.
    bool vendorInstalled(const std::string& lowerId) const;

private:
    std::unordered_set<std::string> ids_;
    std::unordered_set<std::string> prefixes_;
    std::unordered_set<std::string> vendors_;
};

struct Leftover {
    enum class Confidence { High, Medium };

    std::string path;
    std::string name;        // 파일/폴더 이름
    std::string category;    // 캐시, 환경설정 ...
    std::string ownerId;     // 추정되는 원래 앱의 번들 ID
    uint64_t sizeBytes = 0;
    Confidence confidence = Confidence::High;
    bool selectByDefault = false;
};

// ~/Library 아래에서 더 이상 설치되어 있지 않은 앱이 남긴 파일을 찾는다.
std::vector<Leftover> scanLeftovers(const InstalledIndex& index, const std::atomic<bool>* cancel = nullptr);

// 특정 앱을 삭제할 때 함께 지울 관련 파일을 찾는다.
std::vector<Leftover> findRelatedFiles(const AppInfo& app);

// "com.vendor.app" 형태인지
bool looksLikeBundleId(const std::string& lowerId);

}  // namespace broomservice
